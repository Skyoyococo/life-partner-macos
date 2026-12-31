import Foundation

public enum LogMetric: String, CaseIterable, Sendable {
    case translation, favorite, review, screenshot, watch, waiting, company
    public var title: String {
        switch self {
        case .translation: "翻译"
        case .favorite: "收藏"
        case .review: "复习"
        case .screenshot: "截图"
        case .watch: "完成监测"
        case .waiting: "代为等待"
        case .company: "桌宠陪伴"
        }
    }
    public func display(_ value: Double) -> String {
        if self == .company || self == .waiting {
            let s = Int(value)
            return s < 60 ? "\(s) 秒" : (s < 3600 ? "\(s/60) 分钟" : "\(s/3600) 时 \(s/60%60) 分")
        }
        return "\(Int(value)) 次"
    }
}
public enum ReportRange: String, CaseIterable, Sendable {
    case day = "日"
    case week = "周"
    case month = "月"
    public var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
    public func interval(_ day: Date, calendar: Calendar = .current) -> DateInterval {
        var cal = calendar
        cal.firstWeekday = 2
        return cal.dateInterval(of: component, for: day) ?? DateInterval(start: day, duration: 86400)
    }
}
public struct ActivityLog: Codable, Sendable {
    public let since: Date
    private var values = [String: [String: Double]]()
    private var durations = [String: [Double]]()
    public init(since: Date = Date()) { self.since = since }
    public static func dayKey(_ day: Date, _ calendar: Calendar = .current) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
    public mutating func add(
        _ metric: LogMetric, _ value: Double = 1, at date: Date = Date(), calendar: Calendar = .current
    ) {
        guard value > 0, value.isFinite else { return }
        values[Self.dayKey(date, calendar), default: [:]][metric.rawValue, default: 0] += value
    }
    public mutating func duration(_ metric: LogMetric, from: Date, to: Date, calendar: Calendar = .current) {
        guard from < to, to.timeIntervalSince(from) < 86400 * 400 else { return }
        var cursor = from
        while cursor < to {
            guard let next = calendar.dateInterval(of: .day, for: cursor)?.end, next > cursor else { break }
            let limit = min(to, next)
            add(metric, limit.timeIntervalSince(cursor), at: cursor, calendar: calendar)
            cursor = limit
        }
    }
    public func total(_ m: LogMetric, days: [Date], calendar: Calendar = .current) -> Double {
        days.reduce(0) { $0 + (values[Self.dayKey($1, calendar)]?[m.rawValue] ?? 0) }
    }
    public mutating func completed(_ family: String, seconds: Double, at now: Date = Date()) {
        add(.watch, at: now)
        guard seconds > 0 && seconds.isFinite else { return }
        durations[family] = Array(((durations[family] ?? []) + [seconds]).suffix(12))
    }
    public func estimate(_ family: String) -> Double? {
        guard let attempts = durations[family], attempts.count >= 3 else { return nil }
        return attempts.sorted()[attempts.count / 2]
    }
}
