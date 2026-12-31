import Foundation

/// An absent slot inherits today's base layout, including later changes to the common tools.
public struct RingOverrides: Codable, Equatable, Sendable {
    public struct Rule: Codable, Equatable, Sendable {
        public let name: String
        public var tools: [Int: String] = [:]
        public init(name: String) { self.name = name }
    }
    public var rules: [String: Rule] = [:]
    public var button = 3
    public var volumeStep = 1
    public var reverse = false
    public init() {}
    public var valid: Bool {
        (2...4).contains(button) && (1...4).contains(volumeStep) && rules.count <= 64
            && rules.allSatisfy { id, rule in
                !id.isEmpty && id.utf8.count < 512 && rule.name.utf8.count < 512
                    && rule.tools.allSatisfy {
                        (0..<6).contains($0.key) && $0.value != "wheel" && $0.value.utf8.count <= 100
                    }
            }
    }
    public func resolve(_ layout: RingLayout, bundle: String?) -> [String] {
        guard let bundle, let rule = rules[bundle] else { return layout.slots }
        return layout.slots.enumerated().map { rule.tools[$0.offset] ?? $0.element }
    }
}
