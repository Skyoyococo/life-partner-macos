import Foundation

/// The widget receives only command names, symbols and public keyboard labels.
public struct ToolboxSnapshot: Codable, Equatable, Sendable {
    public static let filename = "Toolbox.json"
    public static let widgetKind = "LifePartnerToolbox"
    public struct Item: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let symbol: String
        public let shortcut: String
        public init(id: String, title: String, symbol: String, shortcut: String) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.shortcut = shortcut
        }
    }
    public let items: [Item]
    public init(items: [Item]) { self.items = items }
}
