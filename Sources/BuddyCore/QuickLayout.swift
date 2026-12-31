import Foundation

/// Records keep their original storage and shortcut IDs regardless of their position on screen.
public enum QuickTile: Hashable, Sendable {
    case record(Kind)
    case tool(String)

    public var id: String {
        switch self {
        case .record(let kind): "record.\(kind.rawValue)"
        case .tool(let key): "tool.\(key)"
        }
    }
}

public struct QuickLayout: Equatable, Sendable {
    public static let standard = Kind.allCases.map(QuickTile.record)
    public static let work: [QuickTile] = [
        .record(.water), .record(.expense), .tool("area"), .tool("clipboard"), .tool("summon"), .tool("guard"),
    ]
    public private(set) var visible: [QuickTile]
    private let catalog: [QuickTile]
    public var stored: [String] { visible.map(\.id) }
    public var hidden: [QuickTile] { catalog.filter { !visible.contains($0) } }

    public init(toolIDs: [String], stored: [String]? = nil) {
        let items = Self.standard + toolIDs.map(QuickTile.tool)
        catalog = items
        guard let stored else {
            visible = Self.standard
            return
        }
        var seen = Set<String>()
        let valid = stored.compactMap { id -> QuickTile? in
            guard seen.insert(id).inserted else { return nil }
            return items.first { $0.id == id }
        }
        // An intentionally empty layout is a supported choice. Stale IDs alone fall back to defaults.
        visible = valid.isEmpty && !stored.isEmpty ? Self.standard : valid
    }

    public mutating func toggle(_ tile: QuickTile) {
        guard catalog.contains(tile) else { return }
        if let index = visible.firstIndex(of: tile) { visible.remove(at: index) } else { visible.append(tile) }
    }

    public mutating func move(_ tile: QuickTile, to index: Int) {
        guard let from = visible.firstIndex(of: tile), visible.indices.contains(index), from != index else {
            return
        }
        visible.remove(at: from)
        visible.insert(tile, at: index)
    }

    public mutating func reset(work: Bool = false) {
        visible = (work ? Self.work : Self.standard).filter(catalog.contains)
    }

    /// Smoking has secondary controls and takes a full row. An unpaired neighbor also spans the row.
    public var rows: [[QuickTile]] {
        var rows = [[QuickTile]]()
        var pending = [QuickTile]()
        for tile in visible {
            if tile == .record(.smoking) {
                if !pending.isEmpty {
                    rows.append(pending)
                    pending.removeAll()
                }
                rows.append([tile])
            } else {
                pending.append(tile)
                if pending.count == 2 {
                    rows.append(pending)
                    pending.removeAll()
                }
            }
        }
        if !pending.isEmpty { rows.append(pending) }
        return rows
    }
}
