import Foundation
import Testing

@testable import BuddyCore

@Test func splitActivity() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59, second: 59))!
    let end = start.addingTimeInterval(65)
    var log = ActivityLog(since: start)
    log.duration(.waiting, from: start, to: end, calendar: cal)
    #expect(log.total(.waiting, days: [start], calendar: cal) == 1)
    #expect(log.total(.waiting, days: [end], calendar: cal) == 64)
    #expect(ReportRange.week.interval(start, calendar: cal).contains(end))
    #expect(!ReportRange.month.interval(start, calendar: cal).contains(end))
    for duration in [8.0, 2] { log.completed("image", seconds: duration) }
    #expect(log.estimate("image") == nil)
    log.completed("image", seconds: 4)
    let saved = try JSONDecoder().decode(ActivityLog.self, from: JSONEncoder().encode(log))
    #expect(saved.estimate("image") == 4)
    #expect(saved.total(.waiting, days: [start, end], calendar: cal) == 65)
}

@Test func findOriginalReadingLine() {
    #expect(ReadingLine.index("Apple  Ｖision!", in: ["Blank", "I can use Apple Vision."]) == 1)
    #expect(ReadingLine.index("人工智 能", in: ["人工智能", "机器学习"]) == 0)
    #expect(ReadingLine.index("重复文字", in: ["重复文字", "重复文字"]) == nil)
    #expect(ReadingLine.index("a", in: ["a"]) == nil)
}
