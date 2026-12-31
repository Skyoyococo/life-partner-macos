import Foundation

public struct ContextRule: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case app = "切到应用"
        case file = "打开文稿"
        case folder = "进入项目"
        case volume = "接入磁盘"
    }
    public let id: UUID
    public let kind: Kind
    public let label: String
    public let bundle: String
    public let target: String
    public let text: String
    public var repeating: Bool
    public var enabled: Bool
    public init(
        kind: Kind, label: String, bundle: String = "", target: String = "", text: String, repeating: Bool = false
    ) {
        id = UUID()
        self.kind = kind
        self.label = String(label.prefix(120))
        self.bundle = bundle
        self.target = target
        self.repeating = repeating
        enabled = true
        self.text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(140))
    }
    public var document: Bool { kind == .file || kind == .folder }
    public var valid: Bool {
        guard !label.isEmpty, label.count <= 120, !text.isEmpty, text.count <= 140,
            target.utf8.count <= 4096, bundle.utf8.count <= 255, !target.contains("\0"), !bundle.contains("\0")
        else { return false }
        switch kind {
        case .app: return !bundle.isEmpty && target.isEmpty
        case .file, .folder: return !bundle.isEmpty && target.hasPrefix("/") && target.count > 1
        case .volume: return !target.isEmpty && bundle.isEmpty
        }
    }
    public func matches(app: String?, file: String?, volume: String?) -> Bool {
        guard enabled, valid else { return false }
        switch kind {
        case .app: return volume == nil && file == nil && app == bundle
        case .volume: return volume != nil && volume == target
        case .file, .folder:
            guard volume == nil, app == bundle, let file, file.hasPrefix("/") else { return false }
            let path = URL(fileURLWithPath: file).standardizedFileURL.path
            let expected = URL(fileURLWithPath: target).standardizedFileURL.path
            return path == expected || (kind == .folder && path.hasPrefix(expected + "/"))
        }
    }
}

public struct ContextMatcher: Sendable {
    private var entered = Set<UUID>()
    public init() {}
    /// Only rearm on leaving the matching context. Several AX notifications
    /// about the same document should not generate several alerts.
    public mutating func fire(
        _ rules: [ContextRule], app: String? = nil, file: String? = nil, volume: String? = nil
    ) -> [ContextRule] {
        let matched = rules.filter { $0.matches(app: app, file: file, volume: volume) }
        if volume != nil { return matched }
        if file == nil {
            entered.removeAll()
            return matched
        }
        let events = matched.filter { !entered.contains($0.id) }
        entered = Set(matched.map(\.id))
        return events
    }
}
