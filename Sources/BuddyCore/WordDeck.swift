import Foundation

public struct WordCard: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public fileprivate(set) var term: String
    public fileprivate(set) var meaning: String
    public let createdAt: Date
    public fileprivate(set) var favorite: Bool
    public fileprivate(set) var due: Date
    public fileprivate(set) var level: Int
    public fileprivate(set) var reviews: Int

    public enum Grade: CaseIterable, Sendable {
        case forgot, unsure, remembered
    }

    public func scheduled(_ grade: Grade, at now: Date, calendar: Calendar = .current) -> Date {
        switch grade {
        case .forgot: return now.addingTimeInterval(600)
        case .unsure: return calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        case .remembered:
            let days = [1, 3, 7, 14, 30, 60][max(0, min(5, level))]
            return calendar.startOfDay(for: calendar.date(byAdding: .day, value: days, to: now) ?? now)
        }
    }
}

/// Successful lookups enter the review queue once. Stars are a filter, independent of scheduling.
public struct WordDeck: Codable, Equatable, Sendable {
    public private(set) var cards: [WordCard] = []
    public init() {}

    public enum Problem: LocalizedError {
        case empty, duplicate, missing, invalid
        public var errorDescription: String? {
            switch self {
            case .empty: "请填写原文和释义。"
            case .duplicate: "单词本里已有相同的原文。"
            case .missing: "这张卡片已移除。"
            case .invalid: "单词本文件无效，已保留原文件。"
            }
        }
    }

    private func key(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    public func find(_ term: String) -> WordCard? {
        let target = key(term)
        return cards.first { key($0.term) == target }
    }

    public func due(at now: Date) -> [WordCard] {
        cards.filter { $0.due <= now }.sorted { $0.due < $1.due }
    }

    public mutating func save(
        term: String, meaning: String, favorite: Bool = true, replacing id: UUID? = nil, now: Date = Date()
    ) throws {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let meaning = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, !meaning.isEmpty else { throw Problem.empty }
        if let existing = find(term), existing.id != id { throw Problem.duplicate }
        if let id {
            guard let index = cards.firstIndex(where: { $0.id == id }) else { throw Problem.missing }
            cards[index].term = term
            cards[index].meaning = meaning
        } else {
            cards.insert(
                WordCard(
                    id: UUID(), term: term, meaning: meaning, createdAt: now,
                    favorite: favorite, due: now, level: 0, reviews: 0), at: 0)
        }
    }

    public mutating func record(_ term: String, meaning: String, now: Date = Date()) throws {
        guard find(term) == nil else { return }
        try save(term: term, meaning: meaning, favorite: false, now: now)
    }

    public mutating func toggleStar(_ id: UUID) {
        if let index = cards.firstIndex(where: { $0.id == id }) { cards[index].favorite.toggle() }
    }

    public mutating func remove(_ id: UUID) { cards.removeAll { $0.id == id } }

    public mutating func grade(
        _ id: UUID, _ grade: WordCard.Grade, at now: Date = Date(),
        calendar: Calendar = .current
    ) throws {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { throw Problem.missing }
        cards[i].due = cards[i].scheduled(grade, at: now, calendar: calendar)
        switch grade {
        case .forgot: cards[i].level = 0
        case .unsure: cards[i].level = max(0, cards[i].level - 1)
        case .remembered: cards[i].level = min(cards[i].level + 1, 5)
        }
        cards[i].reviews += 1
    }

    public static func load(_ file: URL) throws -> Self {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return Self() }
        let deck = try JSONDecoder().decode(Self.self, from: data)
        guard Set(deck.cards.map(\.id)).count == deck.cards.count,
            deck.cards.allSatisfy({ (0...5).contains($0.level) && (0..<Int.max).contains($0.reviews) })
        else { throw Problem.invalid }
        return deck
    }

    public func write(_ file: URL) throws {
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}
