import Foundation

/// All interpretation is local. A parser result has no persistence semantics and can be incomplete.
public struct LogDraft: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let source: String
    public var day: Date
    public var clock: String
    public var kind: Kind
    public var count = 1
    public var amount = ""
    public var category = "未分类"
    public var note = ""
    public var pack: SmokePack?
    public var retime: Entry?
    public static let categories = ["未分类", "餐饮", "交通", "购物", "娱乐", "居家", "学习", "其他"]
    public init(source: String, day: Date, clock: String = "", kind: Kind) {
        self.source = source
        self.day = day
        self.clock = clock
        self.kind = kind
    }
    public func entries(now: Date = Date(), calendar: Calendar = .current) throws -> [Entry] {
        guard !clock.isEmpty else { throw LedgerError("请为「\(source)」补上时间") }
        let date = try RecordTime.resolve(clock, on: day, original: retime?.date, now: now, calendar: calendar)
        if let retime {
            guard retime.kind == kind, calendar.isDate(retime.date, inSameDayAs: day) else {
                throw LedgerError("请重新选择要调整的记录")
            }
            return [retime.retimed(to: date)]
        }
        guard note.count <= 120, !note.contains("\0") else { throw LedgerError("请检查备注，最多 120 个字") }
        if kind == .expense {
            guard let cents = Money.parse(amount) else { throw LedgerError("支出请输入正数金额，最多两位小数") }
            return [Entry(kind: .expense, date: date, cents: cents, category: category, note: note)]
        }
        guard (1...20).contains(count) else { throw LedgerError("一次补记的数量限 1 至 20") }
        return (0..<count).map { _ in Entry(kind: kind, date: date, note: note, pack: pack) }
    }
    public func candidates(in entries: [Entry], calendar: Calendar = .current) -> [Entry] {
        entries.filter {
            $0.kind == kind && calendar.isDate($0.date, inSameDayAs: day)
                && (kind != .expense || $0.cents == Money.parse(amount))
        }
    }
}

public struct LogSentence: Equatable, Sendable {
    public private(set) var drafts: [LogDraft] = []
    public private(set) var skipped: [String] = []
    public static let limit = 500
    public init(_ raw: String, on day: Date = Date(), now: Date = Date(), calendar: Calendar = .current) {
        guard raw.count <= Self.limit, raw.utf8.count <= 4096 else {
            skipped = ["请分成 500 字内的短句"]
            return
        }
        var input = raw.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        // A thousands separator belongs to a price, never start a second clause at that comma.
        input = input.replacingOccurrences(
            of: #"(?<=[0-9])[,，](?=[0-9]{3}(?:,[0-9]{3})*(?:\.[0-9]+)?(?:\s*[元块]|$))"#, with: "",
            options: .regularExpression)
        for joiner in ["然后", "接着", "另外", "还有", "以及", "并且"] {
            input = input.replacingOccurrences(of: joiner, with: ",")
        }
        input = input.replacingOccurrences(
            of: #"(?<=[水烟支根杯次元块钱])\s*(?=今天|昨天|前天|早上|上午|中午|下午|晚上|凌晨|午饭|晚饭|早餐|\d{1,2}[:点])"#, with: ",",
            options: .regularExpression)
        var base = day
        for part in input.components(separatedBy: CharacterSet(charactersIn: ",，;；、。\n!！?？")) {
            let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            guard drafts.count < 12 else {
                skipped.append("每批最多 12 段")
                break
            }
            let today = calendar.startOfDay(for: now)
            if text.contains("前天") {
                base = calendar.date(byAdding: .day, value: -2, to: today) ?? today
            } else if text.contains("昨天") || text.contains("昨晚") || text.contains("昨早") {
                base = calendar.date(byAdding: .day, value: -1, to: today) ?? today
            } else if text.contains("今天") || text.contains("今晚") || text.contains("今早") {
                base = today
            }
            if let draft = Self.interpret(text, base: base, now: now, calendar: calendar) {
                drafts.append(draft)
            } else {
                skipped.append(text)
            }
        }
    }

    private static func digits(_ input: String) -> String {
        let table: [Character: Int] = [
            "〇": 0, "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
        ]
        let units: [Character: Int] = ["十": 10, "百": 100, "千": 1000, "万": 10000]
        var sequence = ""
        var output = ""
        func flush() {
            defer { sequence = "" }
            guard !sequence.isEmpty else { return }
            guard sequence.count <= 12 else {
                output += sequence
                return
            }
            if !sequence.contains(where: { units[$0] != nil }) {
                output += sequence.compactMap { table[$0].map(String.init) }.joined()
                return
            }
            var sum = 0
            var last = 0
            var unit = 100_000
            for ch in sequence {
                if let value = table[ch] {
                    last = value
                } else if let magnitude = units[ch] {
                    guard magnitude < unit else {
                        output += sequence
                        return
                    }
                    unit = magnitude
                    sum += max(1, last) * magnitude
                    last = 0
                }
            }
            output += String(sum + last)
        }
        for ch in input {
            if table[ch] != nil || units[ch] != nil {
                sequence.append(ch)
            } else {
                flush()
                output.append(ch)
            }
        }
        flush()
        return output
    }

    private static func interpret(_ raw: String, base: Date, now: Date, calendar: Calendar) -> LogDraft? {
        var s = digits(raw).filter { !$0.isWhitespace }
        func has(_ words: String...) -> Bool { words.contains { s.contains($0) } }
        guard
            !has(
                "明天", "后天", "没有", "没喝", "没抽", "没花", "未喝", "未抽", "未花", "不抽", "不要", "计划", "打算", "准备", "提醒", "想要",
                "没去", "上周", "上个月", "还没", "别记", "不喝", "没买", "取消", "下周", "明早", "明晚")
        else { return nil }
        func first(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))
            else { return nil }
            return (0..<m.numberOfRanges).map { i in
                guard let range = Range(m.range(at: i), in: s) else { return "" }
                return String(s[range])
            }
        }
        var clock = ""
        let time =
            #"(?<![0-9])([0-9]{1,2})(?::([0-9]{1,2})(?![0-9])|[点时](?:(半|1刻|3刻)|([0-9]{1,2})分|([0-9]{2})(?![0-9支根次杯瓶元块]))?)"#
        if let hit = first(time), let h = Int(hit[1]) {
            var hour = h
            if has("下午", "傍晚", "晚上", "今晚", "昨晚", "夜里", "晚间") && hour < 12 { hour += 12 }
            if has("中午") && (1...5).contains(hour) { hour += 12 }
            if has("凌晨", "午夜", "半夜") && hour == 12 { hour = 0 }
            let minute =
                hit[3] == "半" ? 30 : hit[3] == "1刻" ? 15 : hit[3] == "3刻" ? 45 : Int(hit[2] + hit[4] + hit[5]) ?? 0
            clock = String(format: "%02d:%02d", hour, minute)
            if let range = s.range(of: hit[0]) { s.removeSubrange(range) }
            if first(time) != nil { return nil }
        } else if has("刚刚", "刚才", "现在") && calendar.isDate(now, inSameDayAs: base) {
            clock = String(
                format: "%02d:%02d", calendar.component(.hour, from: now), calendar.component(.minute, from: now))
        }
        if has("点", "时", ":") && clock.isEmpty && !has("点餐", "点外卖") { return nil }
        let food = has("午饭", "午餐", "晚饭", "晚餐", "早饭", "早餐", "夜宵", "吃饭", "外卖", "咖啡", "奶茶", "餐饮", "伙食")
        let transit = has("打车", "地铁", "公交", "交通", "油费", "停车", "出租车", "车费")
        let price = has("¥", "￥", "元", "块", "花了", "花钱", "支付", "消费", "支出", "买了", "付款")
        let cost = price || ((food || transit || has("购物", "娱乐", "学习")) && first("[0-9]") != nil)
        let water = has("喝水", "喝了水", "补水", "喝完水", "饮水") || first(#"(喝|饮).*?[杯瓶口]水|[0-9]+[杯瓶]水"#) != nil
        let smoking = has("吸烟", "抽烟", "抽了", "吸了", "根烟", "支烟") || first(#"[0-9]+支"#) != nil
        let pee = has("尿尿", "小便", "上小号", "撒尿", "小号", "尿了")
        let poop = has("拉屎", "大便", "上大号", "大号", "排便", "拉了")
        let matches: [(Kind, Bool)] = [
            (.water, water), (.smoking, smoking), (.pee, pee), (.poop, poop), (.expense, cost),
        ]
        let kinds = matches.filter(\.1).map(\.0)
        guard kinds.count == 1, let kind = kinds.first else { return nil }
        var draft = LogDraft(source: raw, day: base, clock: clock, kind: kind)
        if kind == .expense {
            guard !has("-", "负", "退款", "返现", "收入", "报销", "减免", "退回") else { return nil }
            let token: String
            if let m = first(
                #"(?:¥|人民币)?([0-9]+(?:\.[0-9]+)?)(?:元|块)钱?(?:([0-9]{1,2})分|([0-9])(?:角|毛)?([0-9])?分?)?"#)
            {
                let fraction = m[2].isEmpty ? m[3] + m[4] : (m[2].count == 1 ? "0" : "") + m[2]
                draft.amount = m[1] + (fraction.isEmpty ? "" : "." + fraction)
                token = m[0]
            } else if let m = first(#"(?:¥|花了|消费|支出|付款|支付)([0-9]+(?:\.[0-9]+)?)"#)
                ?? first(#"([0-9]+(?:\.[0-9]+)?)$"#)
            {
                draft.amount = m[1]
                token = m[0]
            } else {
                return nil
            }
            // Do not silently pick one of two prices or truncate an unrecognized fractional part.
            guard let amount = Money.parse(draft.amount), let range = s.range(of: token) else { return nil }
            var rest = s
            rest.removeSubrange(range)
            guard !rest.contains(where: { $0.isNumber || $0 == "." || $0 == "¥" }) else { return nil }
            draft.amount = Money.format(amount)
            draft.category =
                food
                ? "餐饮"
                : transit
                    ? "交通"
                    : has("购物", "买了")
                        ? "购物"
                        : has("学习", "娱乐", "居家") ? (["学习", "娱乐", "居家"].first { s.contains($0) } ?? "未分类") : "未分类"
            draft.note =
                ["午饭", "午餐", "早餐", "早饭", "晚饭", "晚餐", "夜宵", "奶茶", "咖啡", "外卖", "打车", "公交", "地铁", "停车"].first {
                    s.contains($0)
                } ?? ""
        } else if let hit = first(#"([0-9]+)(?:杯|次|根|支|瓶|回|趟)"#) {
            guard !has(".", "-"), let count = Int(hit[1]), (1...20).contains(count),
                let range = s.range(of: hit[0])
            else { return nil }
            s.removeSubrange(range)
            guard first(#"[0-9]+(?:杯|次|根|支|瓶|回|趟)"#) == nil else { return nil }
            draft.count = count
        }
        return draft
    }
}
