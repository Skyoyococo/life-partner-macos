import Foundation
import Testing

@testable import BuddyCore

@Test func amounts() {
    #expect(Money.parse(" １２．３ ") == 1230)
    #expect(Money.parse("0.01") == 1)
    #expect(Money.parse("10") == 1000)
    #expect(Money.format(102) == "1.02")
    for invalid in ["", "0", "-3", "1e3", "1.234", "1..2", "123456789", "3,00", "12元"] {
        #expect(Money.parse(invalid) == nil)
    }
}

@Test func rangeAndDST() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    let start = cal.date(from: DateComponents(year: 2026, month: 3, day: 8))!
    let next = cal.date(byAdding: .day, value: 1, to: start)!
    let store = try Ledger(path: ":memory:")
    for (time, type) in [
        (start.addingTimeInterval(-1), Kind.pee), (start, .water),
        (next.addingTimeInterval(-1), .water), (next, .poop),
    ] {
        try store.save(Entry(kind: type, date: time))
    }
    try store.save(Entry(kind: .expense, date: start, cents: 101))
    try store.save(Entry(kind: .expense, date: start, cents: 9))
    let days = try store.days(ending: next, count: 30, calendar: cal)
    #expect(days.count == 30)
    #expect(days[27][.pee] == 1)
    #expect(days[28][.water] == 2)
    #expect(days[28][.expense] == 110)
    #expect(days[28].latest[.water] == next.addingTimeInterval(-1))
    #expect(days[28].latest[.pee] == nil)
    #expect(days[29][.poop] == 1)
    #expect(try store.entries(on: start, calendar: cal).count == 4)
    #expect(try store.days(ending: start, count: 1, calendar: cal) == [days[28]])
}

@Test func editDeleteAndUndo() throws {
    let store = try Ledger(path: ":memory:")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let first = Entry(kind: .water, date: now)
    try store.save(first)
    try store.undo()
    #expect(try store.entries(on: now).isEmpty)
    #expect(!store.canUndo)
    try store.save(first)
    let edited = Entry(id: first.id, kind: .expense, date: now, cents: 130, note: "零食")
    try store.save(edited)
    #expect(try store.entries(on: now) == [edited])
    try store.undo()
    #expect(try store.entries(on: now) == [first])
    try store.delete(first.id)
    #expect(try store.entries(on: now).isEmpty)
    try store.undo()
    #expect(try store.entries(on: now) == [first])
    #expect(throws: LedgerError.self) { try store.save(Entry(kind: .expense)) }
    #expect(try store.entries(on: now) == [first])
}

@Test func persistAndExport() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("test.db").path
    let entry = Entry(
        kind: .expense, date: Date(timeIntervalSince1970: 1_800_000_000),
        cents: 1299, category: "餐饮", note: "=拿铁, \"热\"")
    try Ledger(path: path).save(entry)
    let store = try Ledger(path: path)
    #expect(try store.entries(on: entry.date) == [entry])
    let url = folder.appendingPathComponent("data.csv")
    try store.exportCSV(to: url)
    try store.exportCSV(to: url)
    let output = try String(contentsOf: url, encoding: .utf8)
    #expect(output.contains("\"12.99\",\"餐饮\",\"'=拿铁, \"\"热\"\"\""))
}

@Test func decrementOnlyLatestMatchingCount() throws {
    let store = try Ledger(path: ":memory:")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let start = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
    let priorDay = Entry(kind: .water, date: start.addingTimeInterval(-1))
    let first = Entry(kind: .water, date: start)
    let time = start.addingTimeInterval(10)
    let second = Entry(kind: .water, date: time, note: "早上")
    let latest = Entry(kind: .water, date: time, note: "多点了一次")
    let other = Entry(kind: .pee, date: start.addingTimeInterval(20))
    let expense = Entry(kind: .expense, date: start.addingTimeInterval(30), cents: 1280)
    let nextDay = Entry(kind: .water, date: start.addingTimeInterval(86400))
    for entry in [priorDay, first, second, latest, other, expense, nextDay] { try store.save(entry) }

    #expect(try store.decrement(.water, on: start, calendar: calendar) == latest)
    #expect(try store.entries(on: start, calendar: calendar) == [expense, other, second, first])
    #expect(try store.decrement(.expense, on: start, calendar: calendar) == nil)
    #expect(try store.decrement(.poop, on: start, calendar: calendar) == nil)
    try store.undo()
    #expect(try store.entries(on: start, calendar: calendar) == [expense, other, latest, second, first])
    for entry in [latest, second, first] {
        #expect(try store.decrement(.water, on: start, calendar: calendar) == entry)
    }
    #expect(try store.decrement(.water, on: start, calendar: calendar) == nil)
    let days = try store.days(ending: nextDay.date, count: 3, calendar: calendar)
    #expect(days.map { $0[.water] } == [1, 0, 1])
    #expect(days[1].latest[.water] == nil)
    #expect(days[1][.pee] == 1)
    #expect(days[1][.expense] == 1280)
}
