import Foundation

/// Minimal read-only data for the separate WidgetKit process. No history or free text.
public struct TodaySnapshot: Equatable, Codable, Sendable {
    public static let widgetKind = "LifePartnerToday"
    public static let filename = "Today.json"
    public let day: Date
    public let water: Int
    public let pee: Int
    public let poop: Int
    public let smoking: Int
    public let expense: Int

    public init(
        date: Date, water: Int = 0, pee: Int = 0, poop: Int = 0, smoking: Int = 0, expense: Int = 0,
        calendar: Calendar = .current
    ) {
        day = calendar.startOfDay(for: date)
        self.water = water
        self.pee = pee
        self.poop = poop
        self.smoking = smoking
        self.expense = expense
    }

    public func forDate(_ date: Date, calendar: Calendar = .current) -> TodaySnapshot {
        calendar.startOfDay(for: date) == day ? self : TodaySnapshot(date: date, calendar: calendar)
    }
}
