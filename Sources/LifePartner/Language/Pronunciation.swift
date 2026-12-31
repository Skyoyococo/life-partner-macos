import AVFoundation
import SwiftUI

@MainActor final class Pronunciation: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var current: UUID?
    private var utterance: ObjectIdentifier?
    private var synth: AVSpeechSynthesizer?

    static func english(_ source: String, _ meaning: String) -> String {
        ShotTranslation.prefersChinese(source) ? source : meaning
    }

    static func makeUtterance(_ text: String) -> AVSpeechUtterance {
        let line = AVSpeechUtterance(string: text)
        line.voice = AVSpeechSynthesisVoice(language: "en-US")
        line.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        return line
    }
    func toggle(_ text: String, id: UUID) {
        let wasPlaying = current == id
        stop()
        guard !wasPlaying else { return }
        let speaker = AVSpeechSynthesizer()
        speaker.delegate = self
        synth = speaker
        let line = Self.makeUtterance(text)
        current = id
        utterance = ObjectIdentifier(line)
        speaker.speak(line)
    }
    func stop() {
        current = nil
        utterance = nil
        synth?.stopSpeaking(at: .immediate)
        synth = nil
    }
    private nonisolated func ended(_ id: ObjectIdentifier) {
        Task { @MainActor [weak self] in
            if self?.utterance == id { self?.stop() }
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance)
    {
        ended(ObjectIdentifier(utterance))
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance)
    {
        ended(ObjectIdentifier(utterance))
    }
}

struct SpeakButton: View {
    @ObservedObject var player: Pronunciation
    let english: String
    @ShotState private var id = UUID()

    var body: some View {
        let playing = player.current == id
        Button {
            player.toggle(english, id: id)
        } label: {
            Image(systemName: playing ? "stop.circle.fill" : "speaker.wave.2.fill")
                .font(.system(size: 13)).foregroundStyle(Color(nsColor: .accent))
                .frame(width: 26, height: 22).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(playing ? "停止朗读" : "朗读英文")
            .help(playing ? "停止朗读" : "朗读英文")
            .onDisappear { if player.current == id { player.stop() } }
            .onChange(of: english) { if player.current == id { player.stop() } }
    }
}
