import BuddyCore
import Foundation
import Testing

@Test func checkpointsProtectActiveReminders() {
    let now = Date()
    let entry = BreakPoint(
        "sample", label: "Sample", date: now, position: CGPoint(x: -1, y: 3),
        selection: String(repeating: "文", count: 700), minutes: 5)
    #expect(entry.position == nil && entry.selection.count == 500)
    #expect(BreakPoint.upcoming([entry]) == now.addingTimeInterval(300))
    let full = Array(repeating: entry, count: 40)
    #expect(BreakPoint.adding(entry, to: full) == nil)
    var test = full
    test[3].finished = now
    #expect(BreakPoint.adding(entry, to: test)?.count == 40)
    #expect(BreakPoint.upcoming([test[3]]) == nil)
}
