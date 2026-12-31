import Foundation

/// The interval is elapsed time. The optional quiet period follows the local clock.
public struct WaterSchedule: Codable, Equatable, Sendable {
    public static let intervalRange = 1...1440
    public var enabled = true
    public var minutes = 90
    public var start = 8 * 60
    public var end = 22 * 60

    public init() {}

    public var isValid: Bool {
        Self.intervalRange.contains(minutes) && (0..<1440).contains(start) && (0..<1440).contains(end)
    }

    public func allows(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled && isValid else { return false }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let minute = time.hour! * 60 + time.minute!
        if start < end { return minute >= start && minute < end }
        return minute >= start || minute < end  // Overnight, or all day if equal.
    }

    public func next(after date: Date, delay: Int? = nil, calendar: Calendar = .current) -> Date? {
        guard enabled && isValid else { return nil }
        let candidate = date.addingTimeInterval(Double(delay ?? minutes) * 60)
        if allows(candidate, calendar: calendar) { return candidate }
        return calendar.nextDate(
            after: candidate, matching: DateComponents(hour: start / 60, minute: start % 60),
            matchingPolicy: .nextTime)
    }
}
