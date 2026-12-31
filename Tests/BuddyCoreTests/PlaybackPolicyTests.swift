import BuddyCore
import Foundation
import Testing

private func movie(_ t: Double, _ id: String = "A", _ playing: Bool = true) -> FilmPosition {
    FilmPosition(id: id, playing: playing, position: t, length: 60)!
}
@Test func playerCounterAtTailAndRollover() {
    var two = EpisodeCounter(2)
    #expect(two.consume(movie(0)) == .watching)
    #expect(two.consume(movie(45)) == .watching)
    #expect(two.consume(movie(59.1)) == .between)
    #expect(two.consume(movie(60, "A", false)) == .between)
    #expect(two.consume(movie(60, "A", false)) == .between)
    #expect(two.remaining == 1)
    #expect(two.consume(movie(1, "B")) == .watching)
    #expect(two.consume(movie(57.8, "B")) == .watching)
    #expect(two.consume(movie(0.4, "C")) == .stop)
    #expect(two.consume(movie(0.9, "C")) == .stop)
    #expect(two.remaining == 0)
    var one = EpisodeCounter(1)
    #expect(one.consume(movie(11)) == .watching)
    #expect(one.consume(movie(3, "B")) == .changed)
    #expect(one.consume(movie(59.4, "B")) == .changed)
    #expect(FilmPosition(id: "", playing: true, position: 1, length: 30) == nil)
    #expect(FilmPosition(id: "a", playing: true, position: 10, length: .nan) == nil)
}
@Test func webMarkerRearmsOnce() {
    var latch = EpisodeMarker()
    let sequence = [
        true, true, false, true, false, false, true, true, true, false, true, true, false, false, true, true,
    ]
    let hits = sequence.indices.filter { latch.update(sequence[$0]) }
    #expect(hits == [7, 15])
}
@Test func musicResumeOnlyForSamePause() {
    let original = MusicHandoff.Song(id: "A", playing: true)
    let paused = MusicHandoff.Song(id: "A", playing: false)
    #expect(MusicHandoff(pausedByUs: false, original: original, route: "wired") == nil)
    #expect(MusicHandoff(pausedByUs: true, original: paused, route: "wired") == nil)
    let m = MusicHandoff(pausedByUs: true, original: original, route: "wired")!
    #expect(m.permits(paused, route: "wired"))
    #expect(!m.permits(original, route: "wired"))
    #expect(!m.permits(paused, route: "speakers"))
    let permitsChange = m.permits(MusicHandoff.Song(id: "B", playing: false), route: "wired")
    #expect(permitsChange == false)
}
@Test func chosenPlayerButtonsOnly() {
    #expect(MediaButton(label: " 下一集 ", web: true) == .next)
    #expect(MediaButton(label: "SKIP INTRO", web: true) == .intro)
    for name in ["Next", "确定", "下一集 确认", "send", "Delete", "授权", "OK", "下一步"] {
        #expect(MediaButton(label: name, web: true) == nil)
    }
    let id = UUID()
    #expect(PhoneInstruction(.button, value: id.uuidString).pinnedID == id)
    #expect(PhoneInstruction(.button, value: id.uuidString, x: 10).pinnedID == nil)
    #expect(PhoneInstruction(.button, value: "下一集").pinnedID == nil)
    #expect(PhoneInstruction.Command.button.permission == .buttons)
    #expect(PhoneInstruction(.media, value: id.uuidString).pinnedID == nil)
}
