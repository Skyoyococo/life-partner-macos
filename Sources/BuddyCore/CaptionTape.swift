import Foundation

public struct TapeLine: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let time: Date
    public let stream: String
    public let source: String
    public let chineseTarget: Bool
    public var translation: String
    public let window: UInt32?
    public let player: Int32?
    public var english: String { chineseTarget ? source : translation }
    public var chinese: String { chineseTarget ? translation : source }
    public var pair: String { [source, translation].filter { !$0.isEmpty }.joined(separator: "\n") }
}
public struct CaptionTape: Sendable {
    public static let limit = 30
    public private(set) var rows = [TapeLine]()
    public init() {}
    private func trimmed(_ text: String) -> String {
        String(text.prefix(1200)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    @discardableResult public mutating func append(
        _ source: String, _ meaning: String, stream: String, chineseTarget: Bool, window: UInt32? = nil,
        player: Int32? = nil, now: Date = Date()
    ) -> UUID? {
        let text = trimmed(source)
        let value = trimmed(meaning)
        guard !text.isEmpty else { return nil }
        if let i = rows.firstIndex(where: { $0.stream == stream }),
            rows[i].source == text, rows[i].chineseTarget == chineseTarget,
            now.timeIntervalSince(rows[i].time) < 8
        {
            if !value.isEmpty { rows[i].translation = value }
            return rows[i].id
        }
        let entry = TapeLine(
            id: UUID(), time: now, stream: stream, source: text, chineseTarget: chineseTarget, translation: value,
            window: window, player: player)
        rows.insert(entry, at: 0)
        if rows.count > Self.limit { rows.removeLast() }
        return entry.id
    }
    public mutating func complete(_ id: UUID, _ meaning: String) {
        if let i = rows.firstIndex(where: { $0.id == id }) { rows[i].translation = trimmed(meaning) }
    }
}
