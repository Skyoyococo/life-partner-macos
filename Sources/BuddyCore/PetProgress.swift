import Foundation

public enum PetLook: String, Sendable, CaseIterable, Codable, Identifiable {
    case automatic = "随日常换装"
    case plain = "原来的小青"
    case flower = "一朵小花"
    case hat = "晴天帽"
    case book = "口袋书"
    case star = "心愿星"
    case satchel = "下班包"
    case blanket = "晚安毯"
    public var id: String { rawValue }
    public var hint: String {
        switch self {
        case .automatic: "按今天的活动和作息换装"
        case .plain: "暂停换装，保留成长记录"
        case .flower: "记下今天的第一杯水"
        case .hat: "连续 7 天记录生活"
        case .book: "在单词本复习一次"
        case .star: "攒满一个心愿"
        case .satchel: "到下班时间背上包"
        case .blanket: "夜间换上小毯子"
        }
    }
}

/// A tiny state independent of the entries. Only milestone flags and the last
/// day of an event persist. No titles, words, amounts or smoking history.
public struct PetProgress: Codable, Equatable, Sendable {
    public var choice: PetLook = .automatic
    public var celebrate = true
    public var followClock = true
    public var afterWork = 18
    public var bedtime = 22
    public private(set) var streak = 0
    public private(set) var hat = false
    public private(set) var water: String?
    public private(set) var reviews: String?
    public private(set) var wish: String?
    public init() {}
    public var valid: Bool {
        (0...7).contains(streak) && (0...23).contains(afterWork) && (0...23).contains(bedtime)
            && afterWork < bedtime && [water, reviews, wish].compactMap { $0 }.allSatisfy { $0.utf8.count <= 16 }
    }
    public func unlocked(_ item: PetLook) -> Bool {
        switch item {
        case .flower: water != nil
        case .hat: hat
        case .book: reviews != nil
        case .star: wish != nil
        default: true
        }
    }
    /// Input days are calendar days, oldest first. Missing today doesn't
    /// invalidate a run through yesterday, and unlocked looks never relock.
    public mutating func log(_ days: [Day], now: Date = Date(), calendar: Calendar = .current) {
        let today = ActivityLog.dayKey(now, calendar)
        let eligible = days.suffix(8)
        if eligible.contains(where: { calendar.isDate($0.date, inSameDayAs: now) && $0[.water] > 0 }) {
            water = today
        }
        var count = 0
        var expected = calendar.startOfDay(for: now)
        for day in eligible.reversed() {
            guard calendar.isDate(day.date, inSameDayAs: expected) else { break }
            if Kind.allCases.contains(where: { $0 != .smoking && day[$0] > 0 }) {
                count += 1
            } else if !calendar.isDate(day.date, inSameDayAs: now) {
                break
            }
            if count == 7 { break }
            guard let before = calendar.date(byAdding: .day, value: -1, to: expected) else { break }
            expected = before
        }
        streak = count
        hat = hat || count >= 7
    }
    public mutating func review(at date: Date = Date(), calendar: Calendar = .current) {
        reviews = ActivityLog.dayKey(date, calendar)
    }
    public mutating func achieve(at date: Date = Date(), calendar: Calendar = .current) {
        if wish == nil { wish = ActivityLog.dayKey(date, calendar) }
    }
    public func look(at now: Date = Date(), calendar: Calendar = .current) -> PetLook {
        if choice != .automatic && unlocked(choice) { return choice }
        let h = calendar.component(.hour, from: now)
        if followClock {
            if h >= bedtime || h < 6 { return .blanket }
            if h >= afterWork { return .satchel }
        }
        let today = ActivityLog.dayKey(now, calendar)
        if wish == today { return .star }
        if reviews == today { return .book }
        if water == today { return .flower }
        return hat ? .hat : .plain
    }
    public func nextChange(after now: Date, calendar: Calendar = .current) -> Date? {
        guard choice == .automatic, followClock else { return nil }
        return [6, afterWork, bedtime].compactMap {
            calendar.nextDate(after: now, matching: DateComponents(hour: $0, minute: 0), matchingPolicy: .nextTime)
        }.min()
    }
}
