import Foundation

public enum PayUnit: String, Codable, Sendable, CaseIterable {
    case month = "月薪"
    case day = "日薪"
    case hour = "时薪"
}
/// Local wall-clock schedule. Full scheduled months reconcile exactly to the entered
/// cents by differencing cumulative entitlements, even if cents don't divide evenly.
public struct PayPlan: Codable, Equatable, Sendable {
    public var unit: PayUnit = .month
    public var amount = 0
    public var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    public var start = 540
    public var end = 1080
    public var hasBreak = true
    public var rest = 720
    public var back = 780
    public var subtractSmoke = false
    public init() {}
    public var paidMinutes: Int { end - start - (hasBreak ? back - rest : 0) }
    public var invalid: String? {
        guard (1...9_999_999_999).contains(amount) else { return "填写大于零的收入金额，最多保留两位小数。" }
        guard !weekdays.isEmpty, weekdays.isSubset(of: Set(1...7)) else { return "请至少选择一个工作日。" }
        guard (0...1439).contains(start), (1...1440).contains(end), start < end else {
            return "请把下班时间设在同一天的上班时间之后。"
        }
        guard !hasBreak || (rest >= start && back > rest && back <= end && back - rest < end - start) else {
            return "休息时间须落在班次内，保留至少 1 分钟工作时间。"
        }
        return nil
    }
    public func isWorkday(_ day: Date, calendar: Calendar = .current) -> Bool {
        weekdays.contains(calendar.component(.weekday, from: day))
    }
    public func elapsed(on day: Date, at now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard invalid == nil, isWorkday(day, calendar: calendar) else { return 0 }
        let comparison = calendar.compare(day, to: now, toGranularity: .day)
        if comparison == .orderedDescending { return 0 }
        if comparison == .orderedAscending { return paidMinutes }
        let t = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let until = min(end, max(start, t))
        return until - start - (hasBreak ? max(0, min(until, back) - rest) : 0)
    }
    private func month(_ date: Date, calendar: Calendar) -> (prior: Int, total: Int) {
        guard let start = calendar.dateInterval(of: .month, for: date)?.start,
            let days = calendar.range(of: .day, in: .month, for: date)
        else { return (0, 0) }
        let current = calendar.component(.day, from: date)
        let first = calendar.component(.weekday, from: start)
        var count = 0
        var prior = 0
        for d in days where weekdays.contains(((first - 1 + d - 1) % 7) + 1) {
            count += 1
            if d < current { prior += 1 }
        }
        return (prior, count)
    }
    public func nominalDay(_ date: Date, calendar: Calendar = .current) -> Int {
        guard invalid == nil else { return 0 }
        switch unit {
        case .month:
            let n = month(date, calendar: calendar).total
            return n > 0 ? (amount + n / 2) / n : 0
        case .day: return amount
        case .hour: return (amount * paidMinutes + 30) / 60
        }
    }
    public func earned(_ date: Date, at now: Date = Date(), calendar: Calendar = .current) -> Int {
        let t = elapsed(on: date, at: now, calendar: calendar)
        guard t > 0 else { return 0 }
        switch unit {
        case .day: return (amount * t + paidMinutes / 2) / paidMinutes
        case .hour: return (amount * t + 30) / 60
        case .month:
            let (prior, n) = month(date, calendar: calendar)
            guard n > 0 else { return 0 }
            let total = n * paidMinutes
            let old = prior * paidMinutes
            return (amount * (old + t) + total / 2) / total - (amount * old + total / 2) / total
        }
    }
    public func timeToEarn(_ cents: Int, on day: Date, calendar: Calendar = .current) -> Int? {
        let rate = nominalDay(day, calendar: calendar)
        guard rate > 0, cents >= 0, cents <= Int.max / max(1, paidMinutes) - 1 else { return nil }
        let n = cents * paidMinutes
        return n / rate + (n % rate > 0 ? 1 : 0)
    }
}
public struct PaySummary: Sendable, Equatable {
    public let minutes: Int
    public let gross: Int
    public let spent: Int
    public let tobacco: Int
    public let unpriced: Int
    public let countTobacco: Bool
    public var costs: Int { spent + (countTobacco ? tobacco : 0) }
    public var left: Int { gross - costs }
    public init(_ days: [Day], plan: PayPlan, now: Date = Date(), calendar: Calendar = .current) {
        let input = days.filter { calendar.startOfDay(for: $0.date) <= now }
        minutes = input.reduce(0) { $0 + plan.elapsed(on: $1.date, at: now, calendar: calendar) }
        gross = input.reduce(0) { $0 + plan.earned($1.date, at: now, calendar: calendar) }
        spent = input.reduce(0) { $0 + $1[.expense] }
        let smokes = input.reduce(SmokingCost()) { $0 + $1.smokeCost }
        tobacco = smokes.roundedCents
        unpriced = input.reduce(0) { $0 + $1[.smoking] } - smokes.priced
        countTobacco = plan.subtractSmoke
    }
    public static func money(_ value: Int) -> String { (value < 0 ? "−" : "") + "¥" + Money.format(abs(value)) }
    public static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        return "\(minutes/60) 小时" + (minutes % 60 == 0 ? "" : " \(minutes%60) 分钟")
    }
}
public struct WishGoal: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var price: Int
    public var saved: Int
    public var remaining: Int { max(0, price - saved) }
    public var fraction: Double { price > 0 ? min(1, Double(saved) / Double(price)) : 0 }
    public init(title: String, price: Int, saved: Int = 0, id: UUID = UUID()) {
        self.id = id
        self.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        self.price = price
        self.saved = saved
    }
    public var valid: Bool {
        !title.isEmpty && (1...9_999_999_999).contains(price) && saved >= 0 && saved <= price
    }
}
public struct PaySettings: Codable, Equatable, Sendable {
    public var plan = PayPlan()
    public var goals = [WishGoal]()
    public private(set) var allocationDay: String?
    public private(set) var allocated = 0
    public init() {}
    public func available(_ net: Int, day: String) -> Int {
        max(0, net - (allocationDay == day ? allocated : 0))
    }
    @discardableResult public mutating func deposit(_ id: UUID, from net: Int, day: String) -> Int {
        guard let i = goals.firstIndex(where: { $0.id == id }), goals[i].valid else { return 0 }
        let credit = min(goals[i].remaining, available(net, day: day))
        guard credit > 0 else { return 0 }
        if allocationDay != day {
            allocationDay = day
            allocated = 0
        }
        allocated += credit
        goals[i].saved += credit
        return credit
    }
}
