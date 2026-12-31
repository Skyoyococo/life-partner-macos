import BuddyCore
import Foundation
import Testing

@Test func boundedSubtitleTimeline() {
    var tape = CaptionTape()
    let first = tape.append("  My project\n", "", stream: "A", chineseTarget: true)!
    let duplicate = tape.append("My project", "我的项目", stream: "A", chineseTarget: true)
    #expect(duplicate == first)
    let second = tape.append("翻译", "Translate", stream: "B", chineseTarget: false)!
    #expect(second != first)
    tape.complete(first, "我的工程")
    #expect(tape.rows[0].english == "Translate" && tape.rows[1].translation == "我的工程")
    for i in 0...70 { tape.append(String(i), "", stream: "A", chineseTarget: true) }
    tape.complete(first, "late")
    #expect(tape.rows.count == 30 && tape.rows.first?.source == "70" && tape.rows.last?.source == "41")
    #expect(tape.rows.allSatisfy { $0.translation.isEmpty })
}
