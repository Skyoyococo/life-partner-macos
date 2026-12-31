import Foundation

public struct RingLayout: Equatable, Codable, Sendable {
    public static let standard = ["area", "translate", "clipboard", "mediaMute", "note", "bag"]
    public static let radius = 153.0
    public static let hubRadius = 54.0
    public var slots: [String] = standard
    public var hold = true
    public var petHold = true
    public var delay = 350
    public init() {}
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        slots = try values.decode([String].self, forKey: .slots)
        hold = try values.decode(Bool.self, forKey: .hold)
        // Layouts saved by 3.0.0 only had the summon-key gesture.
        petHold = try values.decodeIfPresent(Bool.self, forKey: .petHold) ?? true
        delay = try values.decode(Int.self, forKey: .delay)
    }
    public var valid: Bool {
        slots.count == 6 && (200...900).contains(delay)
            && slots.allSatisfy { $0.utf8.count <= 100 && $0 != "wheel" }
    }
    /// Coordinates in AppKit screen space (up is positive), clockwise from twelve o'clock.
    /// Direct manipulation stays on the visible glass. A held shortcut also accepts a longer flick.
    public static func index(x: Double, y: Double, insideWheel: Bool = false, sectors: Int = 6) -> Int? {
        guard (6...8).contains(sectors), x.isFinite, y.isFinite,
            (hubRadius + 2...(insideWheel ? radius : 395)).contains(hypot(x, y))
        else {
            return nil
        }
        return (Int((atan2(x, y) * (Double(sectors) / 2) / Double.pi).rounded()) + sectors) % sectors
    }
}
