import CoreGraphics
import Foundation

public struct DeskScreen: Codable, Equatable, Sendable {
    public var name: String
    public var bounds: CGRect
    public init(_ name: String, _ bounds: CGRect) {
        self.name = name
        self.bounds = bounds
    }
    public static func containing(_ frame: CGRect, among list: [DeskScreen]) -> DeskScreen? {
        list.max { a, b in
            func area(_ s: DeskScreen) -> CGFloat {
                let part = s.bounds.intersection(frame)
                return part.isNull ? 0 : part.width * part.height
            }
            return area(a) < area(b)
        }
    }
}

public struct DeskSlot: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let app: String
    public let label: String
    public let tag: String
    public let screen: String
    public let unit: CGRect
    public var own: Bool { app.isEmpty }
    public init?(app: String = "", label: String, tag: String, frame: CGRect, screens: [DeskScreen]) {
        guard frame.width >= 24, frame.height >= 24, !frame.isInfinite, !frame.isNull,
            let display = DeskScreen.containing(frame, among: screens), display.bounds.width >= 24,
            display.bounds.height >= 24
        else { return nil }
        let s = display.bounds
        self.id = UUID()
        self.app = app
        self.label = String(label.prefix(64))
        self.tag = tag
        screen = display.name
        self.unit = CGRect(
            x: (frame.minX - s.minX) / s.width, y: (frame.minY - s.minY) / s.height,
            width: frame.width / s.width, height: frame.height / s.height)
    }
    public func frame(in screens: [DeskScreen], minimum: CGSize = CGSize(width: 140, height: 90)) -> CGRect? {
        guard let s = (screens.first { $0.name == screen } ?? screens.first)?.bounds,
            s.width > 0, s.height > 0, unit.width > 0, unit.height > 0,
            [unit.origin.x, unit.origin.y, unit.width, unit.height].allSatisfy({ $0.isFinite && abs($0) < 100 })
        else { return nil }
        let w = min(s.width, max(minimum.width, (unit.width * s.width).rounded()))
        let h = min(s.height, max(minimum.height, (unit.height * s.height).rounded()))
        return CGRect(
            x: min(s.maxX - w, max(s.minX, (s.minX + unit.origin.x * s.width).rounded())),
            y: min(s.maxY - h, max(s.minY, (s.minY + unit.origin.y * s.height).rounded())), width: w, height: h)
    }
    /// Only allow a title-independent fallback if a single window was saved for the
    /// application and just one exists now. Never guess amongst several editors.
    public func matchIndex(in tags: [String], single: Bool) -> Int? {
        let exact = tags.indices.filter { !tag.isEmpty && tags[$0] == tag }
        if exact.count == 1 { return exact[0] }
        return tags.count == 1 && single ? 0 : nil
    }
}

public struct DeskPreset: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var title: String
    public var note: String
    public let date: Date
    public var slots: [DeskSlot]
    public var links: [String]
    public var pins: [String]
    public static let limit = 16
    public init(_ name: String, slots: [DeskSlot], note: String = "", links: [String] = [], pins: [String] = []) {
        id = UUID()
        date = Date()
        title = String(name.prefix(60))
        self.slots = Array(slots.prefix(48))
        self.note = String(note.prefix(600))
        self.links = Self.web(links)
        self.pins = Array(pins.prefix(4))
    }
    public static func web(_ links: [String]) -> [String] {
        var seen = Set<String>()
        return Array(
            links.compactMap { value -> String? in
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard clean.utf8.count <= 2048, let url = URL(string: clean),
                    let scheme = url.scheme?.lowercased(),
                    ["http", "https"].contains(scheme), url.host?.isEmpty == false, url.user == nil,
                    url.password == nil,
                    seen.insert(url.absoluteString).inserted
                else { return nil }
                return url.absoluteString
            }.prefix(8))
    }
}
