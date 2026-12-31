import Foundation

/// Suggestions only. Amounts remain integer cents from Vision to the draft.
public struct FieldReading: Equatable, Sendable {
    public let prices: [Int]
    public let tracking: [String]
    public let monthly: Bool
    public init(_ input: String) {
        let s = String(input.prefix(12_000)).folding(options: .widthInsensitive, locale: nil)
        monthly = ["/月", "每月", "月费", "包月"].contains(where: s.contains)
        var candidates = [(Int, Int)]()
        var ids = [String]()
        let price = try! NSRegularExpression(
            pattern: #"(?<![a-zA-Z0-9.,])([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{1,8})(?:\.[0-9]{1,2})?(?![a-zA-Z0-9.,])"#)
        let tracking = try! NSRegularExpression(
            pattern: #"(?i)(?<![a-z0-9])(?:[a-z]{1,5}[- ]?)?[0-9]{9,20}(?:[a-z]{2})?(?![a-z0-9])"#)
        var previousPayment = false
        for row in s.split(whereSeparator: \.isNewline).prefix(200) {
            let line = String(row).trimmingCharacters(in: .whitespacesAndNewlines)
            let range = NSRange(line.startIndex..., in: line)
            let paid = ["实付", "实收", "支付金额", "支付成功", "已支付", "付款金额", "合计", "交易金额"].contains(where: line.contains)
            for result in price.matches(in: line, range: range).prefix(12) {
                guard let r = Range(result.range, in: line),
                    let cents = Money.parse(String(line[r]).replacingOccurrences(of: ",", with: ""))
                else { continue }
                let prefix = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                let suffix = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
                let money =
                    prefix.hasSuffix("¥") || prefix.hasSuffix("RMB") || suffix.hasPrefix("元")
                    || suffix.hasPrefix("块")
                let plain = (prefix.isEmpty || prefix == "-") && (suffix.isEmpty || suffix.hasPrefix("/月"))
                let payable = ["实付", "实收", "支付金额", "合计", "付款金额"].contains { prefix.suffix(6).contains($0) }
                guard money || plain || payable || (paid && line[r].contains(".")) else { continue }
                let rank = payable ? 0 : ((paid || previousPayment) ? 1 : (money ? 2 : 3))
                candidates.append((rank, cents))
            }
            previousPayment = paid
            for result in tracking.matches(in: line, range: range).prefix(3) {
                guard let r = Range(result.range, in: line) else { continue }
                let id = String(line[r]).uppercased()
                let labeled = ["单号", "运单", "快递", "物流", "包裹"].contains(where: line.contains)
                if (labeled || id.first?.isLetter == true) && !ids.contains(id) { ids.append(id) }
            }
        }
        var unique = [Int]()
        for (_, v) in candidates.sorted(by: { $0.0 < $1.0 }) where !unique.contains(v) {
            unique.append(v)
            if unique.count >= 10 { break }
        }
        prices = unique
        self.tracking = Array(ids.prefix(6))
    }
}

public struct TimeTag: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let cents: Int
    public let monthly: Bool
    public var due: Date?
    public init(_ name: String, cents: Int, monthly: Bool, due: Date? = nil) {
        self.id = UUID()
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = text.isEmpty ? "这件东西" : String(text.prefix(40))
        self.cents = cents
        self.monthly = monthly
        self.due = due
    }
    public var valid: Bool { !name.isEmpty && name.count <= 40 && (1...9_999_999_999).contains(cents) }
    public var total: Int { valid ? cents * (monthly ? 12 : 1) : 0 }
    public func minutes(_ plan: PayPlan, on day: Date = Date()) -> Int? {
        guard valid else { return nil }
        return plan.timeToEarn(total, on: day)
    }
}

public struct PictureNote: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public var rect: CGRect
    public var text: String
    public var done = false
    /// Fractions in top-left coordinates avoid using screen or Retina scale at export.
    public init(from a: CGPoint, to b: CGPoint, in size: CGSize, text: String = "") {
        func clamp(_ p: CGFloat, _ side: CGFloat) -> CGFloat {
            guard p.isFinite, side > 0 else { return 0 }
            return min(1, max(0, p / side))
        }
        let ax = clamp(a.x, size.width)
        let ay = clamp(a.y, size.height)
        let bx = clamp(b.x, size.width)
        let by = clamp(b.y, size.height)
        self.rect = CGRect(x: min(ax, bx), y: min(ay, by), width: abs(ax - bx), height: abs(ay - by))
        self.text = text
    }
    public var ready: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
public enum BriefCopy {
    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    public static func plain(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
    public static func markdown(_ text: String) -> String {
        plain(text).reduce(into: "") { result, c in
            if #"`*_[\]{}<>|#!~"#.contains(c) { result.append("\\") }
            result.append(c)
        }
    }
    public static func line(_ i: Int, _ n: PictureNote, tutorial: Bool) -> String {
        if tutorial { return "第 \(i+1) 步　" + plain(n.text) }
        return (n.done ? "[x] " : "[ ] ") + "\(i+1). " + plain(n.text)
    }
}
