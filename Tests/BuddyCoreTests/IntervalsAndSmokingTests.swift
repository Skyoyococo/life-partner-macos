import Foundation
import SQLite3
import Testing

@testable import BuddyCore

private var local: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar
}

private func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
    local.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

@Test func scheduledIntervalsAndQuietHours() throws {
    var plan = WaterSchedule()
    #expect(plan.next(after: at(15, 10, 15), calendar: local) == at(15, 11, 45))
    #expect(plan.next(after: at(15, 20, 30), calendar: local) == at(16, 8, 0))
    #expect(plan.next(after: at(15, 23, 30), calendar: local) == at(16, 8, 0))
    #expect(plan.next(after: at(15, 21, 51), delay: 10, calendar: local) == at(16, 8, 0))
    #expect(plan.allows(at(15, 8, 0), calendar: local))
    #expect(!plan.allows(at(15, 22, 0), calendar: local))
    plan.minutes = 47
    plan.start = 21 * 60 + 45
    plan.end = 7 * 60
    #expect(plan.next(after: at(15, 20, 0), calendar: local) == at(15, 21, 45))
    #expect(plan.next(after: at(15, 23, 45), calendar: local) == at(16, 0, 32))
    #expect(plan.next(after: at(16, 6, 50), calendar: local) == at(16, 21, 45))
    plan.end = plan.start
    #expect(plan.next(after: at(16, 6, 50), calendar: local) == at(16, 7, 37))
    let encoded = try JSONEncoder().encode(plan)
    #expect(try JSONDecoder().decode(WaterSchedule.self, from: encoded) == plan)
    plan.enabled = false
    #expect(plan.next(after: Date()) == nil)
    plan.enabled = true
    for n in [0, -1, 1441] {
        plan.minutes = n
        #expect(plan.next(after: Date()) == nil)
    }
}

@Test func actualMidnightSeparatesHistoryAndTotals() throws {
    let store = try Ledger(path: ":memory:")
    let pack = try SmokePack(brand: "示例", price: 2500, sticks: 20)
    try store.selectPack(pack)
    let yesterday = at(15, 23, 59)
    let midnight = at(16, 0, 0)
    for kind in Kind.allCases {
        try store.save(Entry(kind: kind, date: yesterday, cents: kind == .expense ? 1234 : 0, pack: pack))
    }
    let days = try store.days(ending: midnight, count: 2, calendar: local)
    #expect(Kind.allCases.map { days[0][$0] } == [1, 1, 1, 1234, 1])
    #expect(days[0].smokeCost.roundedCents == 125)
    #expect(days[1] == Day(midnight))
    #expect(try store.latestSmokingDate() == yesterday)
    #expect(try store.decrement(.smoking, on: midnight, calendar: local) == nil)
    try store.save(Entry(kind: .smoking, date: midnight))
    #expect(try store.latestSmokingDate() == midnight)
    #expect(try store.entries(on: midnight, calendar: local).count == 1)
    #expect(try store.entries(on: yesterday, calendar: local).count == 5)
    try store.undo()
    #expect(try store.latestSmokingDate() == yesterday)
    #expect(try store.packs().selected == pack)
}

@Test func smokingSnapshotsAndCosts() throws {
    let store = try Ledger(path: ":memory:")
    let date = at(16, 9, 2)
    let first = try SmokePack(brand: " A ", price: 1000, sticks: 3)
    let other = try SmokePack(brand: "A", price: 1600, sticks: 20)
    try store.selectPack(first)
    for _ in 0..<3 { try store.save(Entry(kind: .smoking, date: date, pack: first)) }
    let unpriced = Entry(kind: .smoking, date: date)
    try store.save(unpriced)
    try store.selectPack(other)
    try store.selectPack(first)
    #expect(try store.packs().items.count == 2)
    try store.selectPack(other, replacing: first)
    #expect(try store.packs().items == [other])
    let latest = Entry(kind: .smoking, date: date, pack: other)
    try store.save(latest)
    try store.selectPack(nil, replacing: other)
    #expect(try store.packs().items.isEmpty)
    let day = try store.days(ending: date, count: 1)[0]
    #expect(day.display(.smoking) == "5 支")
    #expect(day.smokeCost.roundedCents == 1080 && day.smokeCost.priced == 4)
    #expect(day[.expense] == 0)
    #expect(try store.decrement(.smoking, on: date) == latest)
    #expect(try store.days(ending: date, count: 1)[0].smokeCost.roundedCents == 1000)
    try store.undo()
    let rows = try store.entries(on: date)
    #expect(rows.first == latest && rows[1] == unpriced && rows.last?.pack == first)
    for (brand, price, count) in [("", 1, 20), ("a", 0, 20), ("a", 1, 0), ("a", 1, 1000)] {
        #expect(throws: LedgerError.self) { try SmokePack(brand: brand, price: price, sticks: count) }
    }
}

@Test func legacyDatabaseAndPricePersistence() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("old.db").path
    var db: OpaquePointer?
    try #require(sqlite3_open(path, &db) == SQLITE_OK)
    let id = UUID()
    let old = """
        CREATE TABLE entries(id TEXT PRIMARY KEY, kind INTEGER NOT NULL CHECK(kind BETWEEN 0 AND 3),
            stamp REAL NOT NULL, cents INTEGER NOT NULL, category TEXT NOT NULL, note TEXT NOT NULL);
        CREATE INDEX entries_stamp ON entries(stamp);
        INSERT INTO entries VALUES ('\(id.uuidString)',3,1800000000,1234,'餐饮','原备注');
        """
    try #require(sqlite3_exec(db, old, nil, nil, nil) == SQLITE_OK)
    sqlite3_close(db)
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let expense = Entry(id: id, kind: .expense, date: date, cents: 1234, category: "餐饮", note: "原备注")
    let pack = try SmokePack(brand: "=A,\"B\"", price: 1599, sticks: 20)
    let newEntry = Entry(kind: .smoking, date: date, pack: pack)
    do {
        let store = try Ledger(path: path)
        #expect(try store.entries(on: date) == [expense])
        try store.selectPack(pack)
        try store.save(newEntry)
    }
    let store = try Ledger(path: path)
    #expect(try store.entries(on: date) == [newEntry, expense])
    #expect(try store.packs().selected == pack)
    let url = folder.appendingPathComponent("out.csv")
    try store.exportCSV(to: url)
    let csv = try String(contentsOf: url, encoding: .utf8)
    #expect(csv.contains("\"吸烟\",\"\",\"\",\"\",\"'=A,\"\"B\"\"\",\"15.99\",\"20\""))
}

@Test func widgetResetsAtLocalMidnight() throws {
    let yesterday = at(15, 23, 58)
    let midnight = at(16, 0, 0)
    let summary = TodaySnapshot(
        date: yesterday, water: 4, pee: 3, poop: 1, smoking: 2, expense: 1999, calendar: local)
    let data = try JSONEncoder().encode(summary)
    let decoded = try JSONDecoder().decode(TodaySnapshot.self, from: data)
    #expect(decoded.forDate(at(15, 23, 59), calendar: local) == summary)
    #expect(decoded.forDate(midnight, calendar: local) == TodaySnapshot(date: midnight, calendar: local))
    let values = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(values.keys) == ["day", "water", "pee", "poop", "smoking", "expense"])
}

@Test func recordTimeValidation() throws {
    let now = at(16, 10, 52).addingTimeInterval(37)
    for value in ["09:00", "9:00", "0900", "900", " ０９：００ "] {
        #expect(try RecordTime.resolve(value, on: now, now: now, calendar: local) == at(16, 9, 0))
    }
    #expect(try RecordTime.resolve("10:52", on: now, original: now, now: now, calendar: local) == now)
    #expect(try RecordTime.resolve("00:00", on: now, now: now, calendar: local) == at(16, 0, 0))
    #expect(try RecordTime.resolve("2359", on: at(15, 0, 0), now: now, calendar: local) == at(15, 23, 59))
    for bad in ["", "1", "1:2", "09:0", "09:000", "00:0:", "-010", "0960", "24:00", "10:53"] {
        #expect(throws: LedgerError.self) { try RecordTime.resolve(bad, on: now, now: now, calendar: local) }
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let springForward = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
    #expect(throws: LedgerError.self) {
        try RecordTime.resolve("02:30", on: springForward, now: now, calendar: calendar)
    }
}

@Test func editSmokingTimeKeepsPriceIdentityAndOrdering() throws {
    let store = try Ledger(path: ":memory:")
    let pack = try SmokePack(brand: "测试", price: 2500, sticks: 20)
    let first = Entry(kind: .smoking, date: at(16, 10, 0))
    let second = Entry(kind: .smoking, date: at(16, 10, 52), note: "上午", pack: pack)
    try store.save(first)
    try store.save(second)
    let corrected = second.retimed(to: at(16, 9, 0))
    try store.save(corrected)
    #expect(try store.latestSmokingDate() == first.date)
    #expect(try store.entries(on: second.date, calendar: local) == [first, corrected])
    #expect(corrected.id == second.id && corrected.note == second.note && corrected.pack == pack)
    let summary = try store.days(ending: second.date, count: 1, calendar: local)[0]
    #expect(summary[.smoking] == 2 && summary.smokeCost.roundedCents == 125)
    try store.undo()
    #expect(try store.latestSmokingDate() == second.date)
    #expect(try store.entries(on: second.date, calendar: local) == [second, first])
    try store.save(second.retimed(to: at(15, 23, 59)))
    let days = try store.days(ending: second.date, count: 2, calendar: local)
    #expect(days[0][.smoking] == 1 && days[1][.smoking] == 1)
    #expect(days[0].smokeCost.roundedCents == 125 && days[1].smokeCost.roundedCents == 0)
}
