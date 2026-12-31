import Foundation

/// The status-line helper discards unrelated fields (session, prompt, paths and cost) before writing the FIFO.
public struct ClaudeLimits: PartnerFrame, Equatable {
    public static let pipeName = "quota-claude-v1.fifo"
    public struct Window: Codable, Equatable, Sendable {
        public let used: Double
        public let reset: Int64?
        enum CodingKeys: String, CodingKey {
            case used = "used_percentage"
            case reset = "resets_at"
        }
        var valid: Bool {
            used.isFinite && (0...100).contains(used)
                && (reset == nil || (0...32_503_680_000).contains(reset ?? 0))
        }
    }
    public let fiveHour: Window?
    public let sevenDay: Window?
    enum CodingKeys: String, CodingKey {
        case fiveHour = "five_hour"
        case sevenDay = "seven_day"
    }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fiveHour = try? c.decode(Window.self, forKey: .fiveHour)
        sevenDay = try? c.decode(Window.self, forKey: .sevenDay)
    }
    public var valid: Bool {
        (fiveHour != nil || sevenDay != nil) && fiveHour?.valid != false && sevenDay?.valid != false
    }
    public static func status(_ data: Data) -> Self? {
        struct Payload: Decodable {
            let limits: ClaudeLimits
            enum CodingKeys: String, CodingKey { case limits = "rate_limits" }
        }
        guard data.count <= 2_097_152, let report = try? JSONDecoder().decode(Payload.self, from: data),
            report.limits.valid
        else { return nil }
        return report.limits
    }
    public var display: String {
        let five = fiveHour.map { "5h \(Int((100-$0.used).rounded(.down)))%" }
        let week = sevenDay.map { "7d \(Int((100-$0.used).rounded(.down)))%" }
        return "Claude · 剩余 " + [five, week].compactMap { $0 }.joined(separator: " · ")
    }
    public static func merge(existing: Data?, helper: String, pipe: String, install: Bool) throws -> Data {
        let marker = " # life-partner-quota-v1"
        guard !helper.contains("\n"), !pipe.contains("\n") else { throw DutyHooks.Issue.unexpected }
        var root = [String: Any]()
        if let existing {
            guard existing.count < 2_097_152,
                let map = try JSONSerialization.jsonObject(with: existing) as? [String: Any]
            else { throw DutyHooks.Issue.unexpected }
            root = map
        }
        if let previous = root["statusLine"] {
            guard let item = previous as? [String: Any], item["type"] as? String == "command",
                let command = item["command"] as? String, command.hasPrefix("if test -p "),
                command.contains("PartnerSignal"),
                command.hasSuffix(marker)
            else { throw Conflict() }
        }
        if install {
            let command =
                "if test -p " + DutyHooks.shellQuote(pipe) + "; then " + DutyHooks.shellQuote(helper)
                + " quota || true; fi" + marker
            var fields = root["statusLine"] as? [String: Any] ?? [:]
            fields["type"] = "command"
            fields["command"] = command
            root["statusLine"] = fields
        } else {
            root.removeValue(forKey: "statusLine")
        }
        return try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
    public struct Conflict: LocalizedError {
        public var errorDescription: String? { "Claude Code 已有自己的状态栏。未覆盖，请将配置片段交给现有状态栏处理。" }
    }
}

public enum QuotaService: String, Sendable, Codable, CaseIterable {
    case codex = "Codex"
    case claude = "Claude Code"
}

public struct QuotaReading: Identifiable, Equatable, Sendable {
    public let service: QuotaService
    public let bucket: String
    public let key: String
    public let minutes: Int?
    public let used: Double
    public let reset: Date?
    public let sampled: Date
    public var id: String { service.rawValue + "." + bucket + "." + key }
    public var left: Double { max(0, min(100, 100 - used)) }
    public var period: String {
        guard let minutes else { return key == "primary" ? "主额度" : "附加额度" }
        if minutes % 1440 == 0 { return "\(minutes/1440) 天" }
        if minutes % 60 == 0 { return "\(minutes/60) 小时" }
        return "\(minutes) 分钟"
    }
    public var title: String {
        let tag = bucket.isEmpty || bucket == "codex" ? "" : " · " + bucket
        return service.rawValue + tag + " · " + period
    }
    public func expired(at now: Date) -> Bool { reset.map { $0 <= now } ?? false }

    public static func claude(_ data: ClaudeLimits, now: Date = Date()) -> [Self] {
        guard data.valid else { return [] }
        return [data.fiveHour, data.sevenDay].enumerated().compactMap { i, slot in
            guard let slot else { return nil }
            return Self(
                service: .claude, bucket: "", key: i == 0 ? "primary" : "secondary", minutes: i == 0 ? 300 : 10080,
                used: slot.used, reset: slot.reset.map { Date(timeIntervalSince1970: Double($0)) }, sampled: now)
        }
    }

    /// Decode only the quota fields of a successful app-server result. A missing window is unknown.
    public static func codex(_ data: Data, now: Date = Date()) -> [Self] {
        struct Window: Decodable {
            let usedPercent: Double?
            let windowDurationMins: Int?
            let resetsAt: Int64?
        }
        struct Limits: Decodable {
            let primary: Window?
            let secondary: Window?
            let limitId: String?
            enum CodingKeys: String, CodingKey { case primary, secondary, limitId }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                primary = try? c.decode(Window.self, forKey: .primary)
                secondary = try? c.decode(Window.self, forKey: .secondary)
                limitId = try? c.decode(String.self, forKey: .limitId)
            }
        }
        struct Result: Decodable {
            let rateLimits: Limits?
            let rateLimitsByLimitId: [String: Limits?]?
            enum CodingKeys: String, CodingKey { case rateLimits, rateLimitsByLimitId }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                rateLimits = try? c.decode(Limits.self, forKey: .rateLimits)
                rateLimitsByLimitId = try? c.decode([String: Limits?].self, forKey: .rateLimitsByLimitId)
            }
        }
        guard data.count <= 524288, let result = try? JSONDecoder().decode(Result.self, from: data) else {
            return []
        }
        func parse(_ name: String, _ limits: Limits) -> [Self] {
            guard !name.isEmpty, name.utf8.count <= 64,
                name.utf8.allSatisfy({
                    (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                        || [45, 46, 95].contains($0)
                })
            else { return [] }
            return [limits.primary, limits.secondary].enumerated().compactMap { i, value in
                guard let value, let used = value.usedPercent, used.isFinite, used >= 0 else { return nil }
                let mins = value.windowDurationMins.flatMap { (1...5_256_000).contains($0) ? $0 : nil }
                let reset = value.resetsAt.flatMap {
                    (1...32_503_680_000).contains($0) ? Date(timeIntervalSince1970: Double($0)) : nil
                }
                return Self(
                    service: .codex, bucket: name, key: i == 0 ? "primary" : "secondary", minutes: mins,
                    used: min(100, max(0, used)), reset: reset, sampled: now)
            }
        }
        var buckets = (result.rateLimitsByLimitId ?? [:]).compactMapValues { $0 }
        if let fallback = result.rateLimits {
            let name = fallback.limitId ?? "codex"
            if buckets[name].map({ parse(name, $0).isEmpty }) != false { buckets[name] = fallback }
        }
        let names = buckets.keys.sorted { a, b in a == "codex" ? b != "codex" : b != "codex" && a < b }
        return names.prefix(12).flatMap { name in parse(name, buckets[name]!) }
    }
}

public enum QuotaChange: Equatable, Sendable { case low, restored }

public struct QuotaWatch: Sendable {
    private var low = Set<String>()
    public init() {}
    public mutating func update(_ sample: QuotaReading, threshold: Int) -> QuotaChange? {
        guard !sample.expired(at: sample.sampled), (0...100).contains(threshold) else { return nil }
        if sample.left <= Double(threshold) {
            if low.count >= 64 && !low.contains(sample.id) { low.removeFirst() }
            return low.insert(sample.id).inserted ? .low : nil
        }
        return low.remove(sample.id) == nil ? nil : .restored
    }
    public static func nextCheck(now: Date, minutes: Int, readings: [QuotaReading]) -> Date {
        let fallback = now.addingTimeInterval(Double(max(1, min(1440, minutes))) * 60)
        let reset = readings.filter { $0.service == .codex }.compactMap(\.reset).filter { $0 > now }.min()
        return min(fallback, reset.map { $0.addingTimeInterval(8) } ?? fallback)
    }
}

/// A bounded daily aggregate. Never infer token counts, daily quotas or recovery from elapsed time.
public struct QuotaDay: Codable, Sendable, Equatable, Identifiable {
    public let date: Date
    public let source: String
    public let label: String
    public var low: Double
    public var last: Double
    public var sampled: Date
    public var reset: Date?
    public var observed: Double
    public var updates: Int
    public var id: String { String(date.timeIntervalSince1970) + "." + source }
    public static func include(
        _ readings: [QuotaReading], in previous: [Self], now: Date, calendar: Calendar = .current
    ) -> [Self] {
        let start = calendar.startOfDay(for: now)
        let oldest = calendar.date(byAdding: .day, value: -29, to: start) ?? start
        var days = previous.filter {
            $0.date >= oldest && $0.date <= now && $0.label.utf8.count <= 200 && $0.source.utf8.count <= 100
        }
        for item in readings where !item.expired(at: now) && calendar.isDate(item.sampled, inSameDayAs: now) {
            if let index = days.firstIndex(where: { $0.source == item.id && $0.date == start }) {
                var row = days[index]
                guard item.sampled >= row.sampled else { continue }
                if row.reset == item.reset, row.label == item.title {
                    row.observed += max(0, row.last - item.left)
                }
                row.low = min(row.low, item.left)
                row.last = item.left
                row.sampled = item.sampled
                row.reset = item.reset
                row.updates = min(max(row.updates, 0), 10_000_000) + 1
                days[index] = row
            } else {
                days.append(
                    QuotaDay(
                        date: start, source: item.id, label: item.title, low: item.left, last: item.left,
                        sampled: item.sampled, reset: item.reset, observed: 0, updates: 1))
            }
        }
        return Array(days.sorted { $0.date == $1.date ? $0.source < $1.source : $0.date > $1.date }.prefix(800))
    }
}
