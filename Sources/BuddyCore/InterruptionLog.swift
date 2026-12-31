import Foundation

public struct BreakPoint: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let date: Date
    public let bundle: String
    public let label: String
    public let window: UInt32?
    public let launch: Date?
    public let position: CGPoint?
    public let selection: String
    public var note: String
    public var until: Date?
    public var finished: Date?
    public init(
        _ app: String, label: String, date: Date = Date(), window: UInt32? = nil, launch: Date? = nil,
        position: CGPoint? = nil, selection: String = "", note: String = "", minutes: Int = 0
    ) {
        id = UUID()
        self.date = date
        bundle = app
        self.label = String(label.prefix(64))
        self.window = window
        self.launch = launch
        self.position = position.flatMap { (0...1).contains($0.x) && (0...1).contains($0.y) ? $0 : nil }
        self.selection = String(selection.prefix(500))
        self.note = String(note.prefix(320))
        until = minutes > 0 ? date.addingTimeInterval(Double(min(1440, minutes)) * 60) : nil
    }
    public func elapsed(_ now: Date = Date()) -> Int {
        max(0, Int((finished ?? now).timeIntervalSince(date) / 60))
    }
    public static let limit = 40
    public static func upcoming(_ points: [BreakPoint]) -> Date? {
        points.lazy.filter { $0.finished == nil }.compactMap(\.until).min()
    }
    /// Never evict an unresolved reminder in favor of a new bookmark.
    public static func adding(_ value: BreakPoint, to current: [BreakPoint]) -> [BreakPoint]? {
        var list = current
        if list.count >= limit {
            guard let j = list.lastIndex(where: { $0.finished != nil || $0.until == nil }) else { return nil }
            list.remove(at: j)
        }
        list.insert(value, at: 0)
        return list
    }
}
