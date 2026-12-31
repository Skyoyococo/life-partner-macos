import Foundation

public enum Kind: Int, CaseIterable, Sendable {
    // Values are persisted and also determine the keyboard shortcuts.
    case water = 0
    case pee = 1
    case poop = 2
    case expense = 3
    case smoking = 4

    public var name: String {
        switch self {
        case .water: "喝水"
        case .pee: "尿尿"
        case .poop: "拉屎"
        case .expense: "花钱"
        case .smoking: "吸烟"
        }
    }

    public var unit: String { self == .smoking ? "支" : "次" }
}

/// A value snapshot. Changing or removing a preset never rewrites earlier entries.
public struct SmokePack: Hashable, Sendable {
    public let brand: String
    public let price: Int  // cents per pack
    public let sticks: Int

    public init(brand: String, price: Int, sticks: Int) throws {
        let name = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 40, name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw LedgerError("请填写品牌，最多 40 个字")
        }
        guard (1...9_999_999_999).contains(price) else { throw LedgerError("请输入有效的每包价格") }
        guard (1...999).contains(sticks) else { throw LedgerError("每包支数应为 1 至 999 的整数") }
        self.brand = name
        self.price = price
        self.sticks = sticks
    }

    public var label: String { "\(brand) · ¥\(Money.format(price))/包 · \(sticks) 支" }
}

public struct PackList {
    public let items: [SmokePack]
    public let selected: SmokePack?
    public init(items: [SmokePack] = [], selected: SmokePack? = nil) {
        self.items = items
        self.selected = selected
    }
}

public struct SmokingCost: Equatable, Sendable {
    private var cents = Decimal.zero
    public init() {}
    public private(set) var priced = 0

    mutating func add(price: Int, sticks: Int) {
        guard sticks > 0 else { return }
        cents += Decimal(price) / Decimal(sticks)
        priced += 1
    }

    public static func + (lhs: Self, rhs: Self) -> Self {
        var total = lhs
        total.cents += rhs.cents
        total.priced += rhs.priced
        return total
    }

    /// Keep fractional cents until the requested day or interval has been summed.
    public var roundedCents: Int {
        var raw = cents
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &raw, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

public enum Money {
    // Parse the decimal digits directly. Never round user input or store a floating-point price.
    public static func parse(_ input: String) -> Int? {
        let text =
            input.trimmingCharacters(in: .whitespacesAndNewlines)
            .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? ""
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let first = parts.first, !first.isEmpty, first.count <= 8,
            parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
            let yuan = Int(first)
        else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard fraction.count <= 2 else { return nil }
        let cents = yuan * 100 + (Int((fraction + "00").prefix(2)) ?? 0)
        return cents > 0 ? cents : nil
    }

    public static func format(_ cents: Int) -> String {
        "\(cents / 100)." + String(format: "%02d", cents % 100)
    }
}

public struct Entry: Equatable, Sendable {
    public let id: UUID
    public let kind: Kind
    public let date: Date
    public let cents: Int
    public let category: String
    public let note: String
    public let pack: SmokePack?

    public init(
        id: UUID = UUID(), kind: Kind, date: Date = Date(), cents: Int = 0,
        category: String = "", note: String = "", pack: SmokePack? = nil
    ) {
        self.id = id
        self.kind = kind
        self.date = date
        self.cents = cents
        self.category = category
        self.note = note
        self.pack = kind == .smoking ? pack : nil
    }
}

public struct Day: Equatable, Sendable {
    public let date: Date
    private var values = Array(repeating: 0, count: Kind.allCases.count)
    public private(set) var smokeCost = SmokingCost()
    public private(set) var latest: [Kind: Date] = [:]
    public init(_ date: Date) { self.date = date }
    public subscript(_ kind: Kind) -> Int { values[kind.rawValue] }

    mutating func add(_ kind: Kind, at date: Date, cents: Int, packPrice: Int, sticks: Int) {
        values[kind.rawValue] += kind == .expense ? cents : 1
        if kind == .smoking { smokeCost.add(price: packPrice, sticks: sticks) }
        latest[kind] = date
    }
    public func display(_ kind: Kind) -> String {
        kind == .expense ? "¥" + Money.format(self[kind]) : "\(self[kind]) \(kind.unit)"
    }
}

public enum Export {
    public static func csvRow(_ entry: Entry, formatter: DateFormatter) -> String {
        func escape(_ field: String) -> String {
            let first = field.trimmingCharacters(in: .whitespacesAndNewlines).first
            let prefix = first.map { "=+-@".contains($0) } == true ? "'" : ""
            return "\"" + prefix + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let money = entry.kind == .expense ? Money.format(entry.cents) : ""
        let details = [
            entry.pack?.brand ?? "", entry.pack.map { Money.format($0.price) } ?? "",
            entry.pack.map { String($0.sticks) } ?? "",
        ]
        return
            ([formatter.string(from: entry.date), entry.kind.name, money, entry.category, entry.note] + details)
            .map(escape).joined(separator: ",") + "\r\n"
    }
}
