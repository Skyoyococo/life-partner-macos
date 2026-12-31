import AppKit
import BuddyCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct MotionClip: Sendable {
    struct Frame: Sendable {
        let time: Double
        let bytes: Data
    }
    var frames = [Frame]()
    var bytes = 0
    mutating func append(_ image: CGImage, at time: Double) throws {
        try Task.checkCancellation()
        guard let data = ImageOps.data(image, jpeg: 0.93), data.count + bytes <= 32 * 1024 * 1024,
            frames.count < 160
        else { throw CocoaError(.fileReadTooLarge) }
        bytes += data.count
        frames.append(Frame(time: time, bytes: data))
    }
    func finish(end: Double) throws -> Data {
        let data = NSMutableData()
        guard !frames.isEmpty,
            let out = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames.count, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationSetProperties(
            out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (i, frame) in frames.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let next = i + 1 < frames.count ? frames[i + 1].time : end
                let delay = max(0.05, next - frame.time)
                guard let src = CGImageSourceCreateWithData(frame.bytes as CFData, nil),
                    let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
                else { throw CocoaError(.fileReadCorruptFile) }
                CGImageDestinationAddImage(
                    out, image,
                    [
                        kCGImagePropertyGIFDictionary: [
                            kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay,
                        ]
                    ] as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
        return Data(referencing: data)
    }
}

@MainActor final class GifRecorder: ObservableObject, ScreenJob {
    let key = "gif." + UUID().uuidString
    unowned let work: Workbench
    let source: RegionSource
    @Published var preview: CGImage?
    @Published var gif: Data?
    @Published var fps = 6
    @Published var duration = 5
    @Published var longest = 720
    @Published private(set) var elapsed = 0.0
    @Published private(set) var count = 0
    @Published private(set) var paused = true
    @Published private(set) var busy = false
    @Published var message = "点开始后才会录制 · 无音频"
    private var recording: Task<Void, Never>?
    private var encoding: Task<Void, Never>?
    private var clip = MotionClip()
    private var closed = false
    var label: String { "录制 GIF · " + source.name }
    var maxSide: Int {
        let ratio = min(source.size.width, source.size.height) / max(source.size.width, source.size.height)
        return min(longest, Int(sqrt(28_000_000 / (Double(fps * duration) * max(0.01, ratio)))))
    }
    init(_ work: Workbench, source: RegionSource) {
        self.work = work
        self.source = source
    }
    func open() {
        let panel = work.windows.present(
            key, label, 424, 433, peek: true,
            onClose: { [weak self] in
                guard let self else { return }
                closed = true
                recording?.cancel()
                encoding?.cancel()
                work.capture.live.removeJob(self)
            }
        ) { MotionPanel(recorder: self) }
        if let area = panel.screen?.visibleFrame {
            panel.setFrameOrigin(
                CGPoint(x: area.maxX - panel.frame.width - 14, y: area.maxY - panel.frame.height - 18))
        }
        work.capture.live.addJob(self)
    }
    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(
            CommandItem("显示录制面板") { [weak self] in
                guard let self else { return }
                work.windows[key]?.orderFrontRegardless()
            })
        if !paused { menu.addItem(CommandItem("完成录制") { [weak self] in self?.pause() }) }
        menu.addItem(CommandItem("关闭并丢弃录制") { [weak self] in self?.stop() })
        return menu
    }
    func start() {
        guard !closed, paused, !busy, !work.app.deskGuard.active else { return }
        clip = MotionClip()
        preview = nil
        gif = nil
        elapsed = 0
        count = 0
        paused = false
        message = "正在录制 · 随时可以结束"
        let side = maxSide
        let speed = fps
        let limit = duration
        recording = Task { [weak self, source] in
            let start = ProcessInfo.processInfo.systemUptime
            do {
                for _ in 0..<(speed * limit) {
                    let time = ProcessInfo.processInfo.systemUptime - start
                    if time >= Double(limit) { break }
                    let frame = try await source.snapshot()
                    try Task.checkCancellation()
                    guard let self else { return }
                    let task = Task.detached(priority: .userInitiated) { [clip] in
                        var copy = clip
                        guard let scaled = ImageOps.limited(frame, longest: side) else {
                            throw CocoaError(.fileReadTooLarge)
                        }
                        try copy.append(scaled, at: time)
                        return (copy, scaled)
                    }
                    let update = try await task.value
                    try Task.checkCancellation()
                    clip = update.0
                    preview = update.1
                    count = clip.frames.count
                    elapsed = ProcessInfo.processInfo.systemUptime - start
                    let remaining = 1.0 / Double(speed) - (elapsed - time)
                    if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
                }
                try Task.checkCancellation()
                self?.elapsed = ProcessInfo.processInfo.systemUptime - start
                self?.pause()
            } catch {
                if !Task.isCancelled {
                    self?.pause(interrupted: true)
                }
            }
        }
    }
    func stop() { work.windows.close(key) }
    func pause() { pause(interrupted: false) }
    private func pause(interrupted: Bool) {
        guard !paused else { return }
        recording?.cancel()
        recording = nil
        paused = true
        guard !clip.frames.isEmpty else {
            message = "没有捕获到画面，检查录屏权限后重试。"
            return
        }
        let end = max(elapsed, (clip.frames.last?.time ?? 0) + 1.0 / Double(fps))
        busy = true
        message = "正在把 \(clip.frames.count) 帧合成 GIF…"
        let task = Task.detached(priority: .userInitiated) { [clip] in try clip.finish(end: end) }
        clip = MotionClip()
        encoding = Task { [weak self] in
            do {
                let data = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: {
                    task.cancel()
                }
                guard let self, !closed else { return }
                gif = data
                preview = nil
                message =
                    (interrupted ? "提前结束 · " : "") + String(format: "%.1f 秒 · %d 帧 · ", end, count)
                    + ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                work.capture.captured()
            } catch { self?.message = "合成失败，请缩短时间或缩小范围。" }
            self?.busy = false
        }
    }
}

private struct AnimatedPreview: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.image = NSImage(data: data)
        view.animates = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }
    func updateNSView(_ view: NSImageView, context: Context) {}
    static func dismantleNSView(_ view: NSImageView, coordinator: ()) {
        view.animates = false
        view.image = nil
    }
}
struct MotionPanel: View {
    @ObservedObject var recorder: GifRecorder
    var body: some View {
        VStack(spacing: 13) {
            HStack {
                DeskTitle(recorder.paused ? "区域 GIF" : "正在录制", "record.circle", recorder.message)
                if !recorder.paused {
                    Text(String(format: "● %.1fs", recorder.elapsed)).foregroundStyle(.red).font(.headline)
                        .monospacedDigit()
                }
            }
            Group {
                if let data = recorder.gif {
                    AnimatedPreview(data: data)
                } else if let image = recorder.preview {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else {
                    Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(Color.lpMuted)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).sheetCard(9)
            if recorder.busy {
                ProgressView().controlSize(.small)
            } else if !recorder.paused {
                ProgressView(value: min(1, recorder.elapsed / Double(recorder.duration)))
            } else {
                HStack {
                    Picker("时长", selection: $recorder.duration) {
                        ForEach([3, 5, 8, 10, 15], id: \.self) { n in Text("\(n) 秒") }
                    }
                    Picker("帧率", selection: $recorder.fps) {
                        ForEach([2, 4, 6, 8, 10], id: \.self) { n in Text("≤\(n)") }
                    }
                    Picker("长边", selection: $recorder.longest) {
                        ForEach([360, 540, 720, 960], id: \.self) { n in Text("\(n)") }
                    }
                }
                Text("长边最多 \(recorder.maxSide) 像素 · 按总帧数限制内存").font(.caption).foregroundStyle(Color.lpMuted)
            }
            HStack {
                if let gif = recorder.gif {
                    Button("保存 GIF") { ImageIOKit.save(gif, name: "Life Partner.gif", type: .gif) }
                    Button("复制 GIF") {
                        let board = recorder.work.board
                        board.clearContents()
                        board.setData(gif, forType: NSPasteboard.PasteboardType(UTType.gif.identifier))
                        recorder.message = "已复制 GIF"
                    }
                }
                Spacer()
                Button(recorder.paused ? recorder.gif == nil ? "开始录制" : "重新录制" : "结束录制") {
                    if recorder.paused { recorder.start() } else { recorder.pause() }
                }.disabled(recorder.busy).buttonStyle(.borderedProminent).controlSize(.large)
            }
        }.padding(16)
    }
}
