@preconcurrency import AVFoundation
import AppKit
@preconcurrency import Speech
import SwiftUI

/// The audio tap runs on a realtime worker, never on the main actor.
private final class AudioSink: @unchecked Sendable {
    let request = SFSpeechAudioBufferRecognitionRequest()
    private let lock = NSLock()
    private var open = true
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        if open { request.append(buffer) }
    }
    func finish() {
        lock.lock()
        defer { lock.unlock() }
        if open {
            request.endAudio()
            open = false
        }
    }
}

@MainActor final class LocalDictation: ObservableObject {
    @Published private(set) var message = ""
    @Published private(set) var listening = false
    @Published private(set) var finishing = false
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var sink: AudioSink?
    private var timeout: Task<Void, Never>?
    private var token = UUID()
    var idle: Bool { engine == nil && sink == nil && timeout == nil && recognition == nil && recognizer == nil }
    var authorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            && SFSpeechRecognizer.authorizationStatus() == .authorized
    }
    func authorize() {
        guard !listening else { return }
        let id = token
        Task { [weak self] in
            let mic = await AVCaptureDevice.requestAccess(for: .audio)
            guard let self, token == id else { return }
            guard mic else {
                message = "未允许麦克风。可以继续输入文字。"
                return
            }
            let ok = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { state in
                    continuation.resume(returning: state == .authorized)
                }
            }
            guard token == id else { return }
            message = ok ? "已授权。按住说话，松手停止。" : "未允许语音识别。可以继续输入文字。"
        }
    }
    func start(result: @escaping @MainActor @Sendable (String) -> Void) {
        guard authorized, !listening, !finishing else { return }
        cancel()
        guard let local = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
            local.supportsOnDeviceRecognition, local.isAvailable
        else {
            message = "本机暂不支持离线中文识别，请输入文字。"
            return
        }
        let id = token
        let audio = AVAudioEngine()
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 && format.channelCount > 0 else {
            message = "未检测到可用麦克风。"
            return
        }
        let stream = AudioSink()
        stream.request.requiresOnDeviceRecognition = true
        stream.request.shouldReportPartialResults = true
        stream.request.addsPunctuation = true
        sink = stream
        engine = audio
        recognizer = local
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in stream.append(buffer)
        }
        recognition = local.recognitionTask(with: stream.request) { @Sendable [weak self] response, error in
            let text = response?.bestTranscription.formattedString
            let done = response?.isFinal == true
            let failed = error != nil
            Task { @MainActor [weak self] in
                guard let self, token == id else { return }
                if let text, !text.isEmpty { result(String(text.prefix(500))) }
                if done || failed {
                    cancel()
                    if failed { message = "离线听写未完成，请检查本机中文语音支持或直接输入。" }
                }
            }
        }
        do {
            try audio.start()
            listening = true
            message = "正在本机听写 · 松开停止，最长 30 秒"
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, self?.token == id else { return }
                self?.finish()
            }
        } catch {
            cancel()
            message = "麦克风启动失败，请用文字补记。"
        }
    }
    private func stopMic() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        sink?.finish()
        sink = nil
        listening = false
        timeout?.cancel()
        timeout = nil
    }
    func finish() {
        guard listening else { return }
        stopMic()
        finishing = true
        message = "正在整理最后一句…"
        let id = token
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, self?.token == id else { return }
            self?.cancel()
        }
    }
    func cancel() {
        token = UUID()
        if engine != nil || timeout != nil { stopMic() }
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        finishing = false
        message = ""
    }
}

struct DictationControl: View {
    let model: QuickLog
    @ObservedObject var voice: LocalDictation
    var body: some View {
        VoiceHold(app: model.app, voice: voice) {
            let prefix = model.sentence.isEmpty ? "" : model.sentence + "，"
            voice.start { [weak owner = model] value in owner?.sentence = prefix + value }
        }
    }
}

struct VoiceHold: View {
    let app: AppDelegate
    let voice: LocalDictation
    let start: () -> Void
    var body: some View { VoiceButton(app: app, voice: voice, start: start) }
}

private struct VoiceButton: View {
    let app: AppDelegate
    @ObservedObject var voice: LocalDictation
    let start: () -> Void
    @ShotState private var pressed = false
    var body: some View {
        if voice.authorized {
            Label(voice.listening ? "松开结束" : "按住说话", systemImage: voice.listening ? "waveform" : "mic")
                .foregroundStyle(voice.listening ? .white : Color.lpGreen)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(voice.listening ? Color.lpGreen : Color.lpMint, in: Capsule())
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { _ in
                        guard !pressed, !voice.finishing, app.workbench.defaults != nil,
                            !app.deskGuard.active,
                            !app.pet.capturing, app.modules.allows(.dictation)
                        else { return }
                        pressed = true
                        start()
                    }.onEnded { _ in
                        pressed = false
                        voice.finish()
                    }
                )
                .onDisappear {
                    pressed = false
                    voice.cancel()
                }
        } else {
            Button("启用离线语音…") {
                if app.workbench.defaults != nil { voice.authorize() }
            }.help("需要麦克风和语音识别许可。授权后仍需按住才开始。")
        }
    }
}
