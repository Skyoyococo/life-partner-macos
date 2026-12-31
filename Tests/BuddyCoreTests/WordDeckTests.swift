import Foundation
import Testing

@testable import BuddyCore

@Test func wordDeckPersistenceAndEditing() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var book = try WordDeck.load(file)
    try book.save(term: " Take  care ", meaning: " 保重 ")
    let first = try #require(book.find("TAKE\ncare"))
    #expect(first.meaning == "保重")
    #expect(throws: WordDeck.Problem.duplicate) { try book.save(term: "take care", meaning: "小心") }
    #expect(throws: WordDeck.Problem.empty) { try book.save(term: "  ", meaning: "你好") }
    try book.save(term: "伙伴", meaning: "companion")
    try book.grade(first.id, .remembered)
    try book.save(term: "take care", meaning: "多保重", replacing: first.id)
    #expect(book.find("Take care")?.level == 1)
    #expect(throws: WordDeck.Problem.duplicate) {
        try book.save(term: "伙伴", meaning: "friend", replacing: first.id)
    }
    try book.write(file)
    let restored = try WordDeck.load(file)
    #expect(restored == book)
    book.remove(first.id)
    #expect(book.cards.count == 1)
    #expect(throws: WordDeck.Problem.missing) { try book.grade(first.id, .forgot) }
    try Data("broken".utf8).write(to: file)
    #expect(throws: (any Error).self) { _ = try WordDeck.load(file) }
}

@Test func wordReviewDates() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    let start = try #require(
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23, minute: 58)))
    var deck = WordDeck()
    try deck.save(term: "today", meaning: "今天", now: start)
    let id = try #require(deck.due(at: start).first?.id)
    try deck.grade(id, .forgot, at: start, calendar: calendar)
    #expect(deck.due(at: start.addingTimeInterval(599)).isEmpty)
    var now = start.addingTimeInterval(600)
    #expect(deck.due(at: now).count == 1)
    for days in [1, 3, 7, 14, 30, 60, 60] {
        try deck.grade(id, .remembered, at: now, calendar: calendar)
        let due = deck.cards[0].due
        #expect(calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: due).day == days)
        #expect(deck.due(at: due.addingTimeInterval(-1)).isEmpty)
        #expect(deck.due(at: due).count == 1)
        now = due
    }
    try deck.grade(id, .unsure, at: now, calendar: calendar)
    #expect(deck.cards[0].level == 4)
    try deck.grade(id, .forgot, at: now, calendar: calendar)
    #expect(deck.cards[0].level == 0)
}

@Test func allLookupsAreReviewable() throws {
    var deck = WordDeck()
    let now = Date()
    try deck.record("Hello", meaning: "你好", now: now)
    let first = try #require(deck.due(at: now).first)
    #expect(!first.favorite)
    try deck.grade(first.id, .remembered, at: now)
    deck.toggleStar(first.id)
    let saved = try #require(deck.find("Hello"))
    #expect(saved.favorite)
    try deck.record("hello", meaning: "您好")
    #expect(deck.cards == [saved])
    deck.toggleStar(first.id)
    #expect(deck.cards[0].due == saved.due && deck.cards[0].reviews == 1 && !deck.cards[0].favorite)
}
