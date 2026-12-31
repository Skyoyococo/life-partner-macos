import Foundation

/// The exchange format intentionally has no code, paths, credentials, routine
/// bodies, media or arbitrary labels. IDs are checked against the app's static
/// tool catalog on *both* export and import.
public enum SetupPart: String, CaseIterable, Sendable {
    case modules = "模块开关"
    case ring = "快捷轮盘"
    case actions = "桌宠动作"
    case tiles = "快记卡片"
    case keys = "快捷键"
    case overrides = "按应用轮盘"
}
public enum SetupIssue: String, LocalizedError, Sendable {
    case size = "请选取 64 KiB 以内的配置文件。"
    case format = "文件格式、字段或版本不受支持。"
    case missing = "请选择至少一项可用的配置。"
    case item = "包含未识别的工具、模块或个人组合，不能应用。"
    case layout = "轮盘、快记布局或应用标识不符合要求。"
    case binding = "包含重复、保留或无效的快捷键。离席守护的按键须在本机设置。"
    public var errorDescription: String? { rawValue }
}

public struct SetupKey: Hashable, Codable, Sendable {
    public let letter: String
    public let modifiers: UInt32
    public init(_ letter: String, _ modifiers: UInt32) {
        self.letter = letter
        self.modifiers = modifiers
    }
    /// ANSI letter/number positions only, same combination flags as ToolKey.
    public static let positions: [String: Int] = [
        "A": 0, "B": 11, "C": 8, "D": 2, "E": 14, "F": 3, "G": 5, "H": 4, "I": 34, "J": 38, "K": 40, "L": 37,
        "M": 46,
        "N": 45, "O": 31, "P": 35, "Q": 12, "R": 15, "S": 1, "T": 17, "U": 32, "V": 9, "W": 13, "X": 7, "Y": 16,
        "Z": 6,
        "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,
    ]
    public var code: Int? {
        let command: UInt32 = 256
        let shift: UInt32 = 512
        let option: UInt32 = 2048
        let control: UInt32 = 4096
        guard modifiers & ~(command | shift | option | control) == 0,
            modifiers & (command | option | control) != 0,
            let value = Self.positions[letter]
        else { return nil }
        if modifiers == command,
            ["Q", "W", "V", "X", "Z", "C", "A", "S", "H", "M", "N", "F", "O", "P", "T"].contains(letter)
        {
            return nil
        }
        if modifiers == command | shift, ["3", "4", "5", "6", "Q", "Z", "V"].contains(letter) { return nil }
        if modifiers == command | control && letter == "Q" { return nil }
        return value
    }
}
public struct SetupActions: Codable, Equatable, Sendable {
    public let single: String
    public let double: String
    public init(_ single: String, _ double: String) {
        self.single = single
        self.double = double
    }
}

public struct SetupFile: Codable, Equatable, Sendable {
    public static let limit = 64 * 1024
    public var version = 1
    public var modules: [String: Bool]?
    public var ring: RingLayout?
    public var actions: SetupActions?
    public var tiles: [String]?
    public var keys: [String: SetupKey]?
    public var overrides: [String: [Int: String]]?
    public init() {}
    public var parts: Set<SetupPart> {
        var values = Set<SetupPart>()
        if modules != nil { values.insert(.modules) }
        if ring != nil { values.insert(.ring) }
        if actions != nil { values.insert(.actions) }
        if tiles != nil { values.insert(.tiles) }
        if keys?.isEmpty == false { values.insert(.keys) }
        if overrides?.isEmpty == false { values.insert(.overrides) }
        return values
    }
    public func keeping(_ parts: Set<SetupPart>) -> Self {
        var value = self
        if !parts.contains(.modules) { value.modules = nil }
        if !parts.contains(.tiles) { value.tiles = nil }
        if !parts.contains(.actions) { value.actions = nil }
        if !parts.contains(.keys) { value.keys = nil }
        if !parts.contains(.ring) { value.ring = nil }
        if !parts.contains(.overrides) { value.overrides = nil }
        return value
    }
    public func policy(on original: ModulePolicy) -> ModulePolicy {
        var policy = original
        for m in PartnerModule.allCases where m != .shareSetup {
            if let on = modules?[m.id] { policy.set(m, enabled: on) }
        }
        return policy
    }
    public static func validBundle(_ id: String) -> Bool {
        let pieces = id.split(separator: ".", omittingEmptySubsequences: false)
        return id.utf8.count <= 255 && pieces.count >= 2 && !pieces.contains(where: \.isEmpty)
            && id.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46
            }
    }
    public func validate(tools: Set<String>) throws {
        guard version == 1 else { throw SetupIssue.format }
        guard !parts.isEmpty else { throw SetupIssue.missing }
        let allowed = tools.filter { !$0.hasPrefix("routine.") }
        let special: Set<String> = ["quick", "stats", "tools", "none"]
        let slots = special.union(allowed).union(["mediaMute", "mediaPlay"]).subtracting(["wheel"])
        if let modules {
            guard !modules.isEmpty,
                modules.keys.allSatisfy({ PartnerModule(rawValue: $0) != nil && $0 != PartnerModule.shareSetup.id }
                )
            else { throw SetupIssue.item }
        }
        if let ring {
            guard ring.valid, ring.slots.allSatisfy(slots.contains) else { throw SetupIssue.layout }
        }
        if let overrides {
            guard !overrides.isEmpty, overrides.count <= 64,
                overrides.allSatisfy({ key, rule in
                    Self.validBundle(key) && !rule.isEmpty && rule.count <= 6
                        && rule.allSatisfy { (0..<6).contains($0.key) && slots.contains($0.value) }
                })
            else { throw SetupIssue.layout }
        }
        if let actions {
            let actionsOK = allowed.union(special).union(["hello"])
            guard actionsOK.contains(actions.single), actionsOK.contains(actions.double) else {
                throw SetupIssue.item
            }
        }
        if let tiles {
            guard tiles.count <= 160, QuickLayout(toolIDs: Array(allowed), stored: tiles).stored == tiles else {
                throw SetupIssue.layout
            }
        }
        if let keys {
            guard !keys.isEmpty, keys.count <= 160, Set(keys.values).count == keys.count,
                keys.allSatisfy({ id, key in
                    id != "guard" && allowed.contains(id) && key.code != nil
                })
            else { throw SetupIssue.binding }
        }
    }
    public func encoded(tools: Set<String>) throws -> Data {
        try validate(tools: tools)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(self)
        guard data.count <= Self.limit else { throw SetupIssue.size }
        return data
    }
    public static func read(_ data: Data, tools: Set<String>) throws -> Self {
        guard data.count <= limit else { throw SetupIssue.size }
        guard !data.isEmpty, let value = try? JSONDecoder().decode(Self.self, from: data) else {
            throw SetupIssue.format
        }
        try value.validate(tools: tools)
        // Codable accepts unknown fields by default. Refuse them, including in a nested rule.
        let canon = try JSONEncoder().encode(value)
        guard let object = try JSONSerialization.jsonObject(with: data) as? NSDictionary,
            let expected = try JSONSerialization.jsonObject(with: canon) as? NSDictionary, object.isEqual(expected)
        else { throw SetupIssue.format }
        return value
    }
}

public enum SetupExample: String, CaseIterable, Sendable {
    case coding = "写代码"
    case design = "做设计"
    case language = "学英语"
    case movie = "看视频"
    case light = "轻量"
    /// Keep the local policy intact except for the tools the example needs.
    public var file: SetupFile {
        var request = SetupFile()
        var wheel = RingLayout()
        let clicks: SetupActions
        switch self {
        case .coding:
            wheel.slots = ["area", "solutions", "groupWait", "fileUse", "note", "windowMagic"]
            clicks = SetupActions("note", "area")
        case .design:
            wheel.slots = ["area", "requests", "ruler", "sample", "lens", "tutorial"]
            clicks = SetupActions("requests", "area")
        case .language:
            wheel.slots = ["translate", "words", "subtitle", "replay", "area", "note"]
            clicks = SetupActions("words", "translate")
        case .movie:
            wheel.slots = ["mediaPlay", "episode", "musicFocus", "mediaMute", "subtitle", "replay"]
            clicks = SetupActions("episode", "musicFocus")
        case .light:
            wheel.slots = ["area", "translate", "note", "quick", "tools", "bag"]
            clicks = SetupActions("quick", "area")
        }
        request.actions = clicks
        request.ring = wheel
        var needed: Set<PartnerModule> = [.wheel, .pet]
        for id in wheel.slots + [clicks.single, clicks.double] {
            var current = PartnerModule.owner(of: id)
            while let m = current {
                needed.insert(m)
                current = m.parent
            }
        }
        request.modules = Dictionary(uniqueKeysWithValues: needed.map { ($0.id, true) })
        return request
    }
}
