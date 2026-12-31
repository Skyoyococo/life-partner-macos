import Foundation

public struct OutputSafety: Sendable {
    public enum Route: String, Sendable { case wireless, wired, speakers, usb, other }
    public enum Change: Sendable, Equatable { case unchanged, protect, reconnected }
    public var watchUSB = false
    public var watchWired = true
    public private(set) var previous: Route?
    public private(set) var incident = false
    public init() {}
    public func personal(_ r: Route) -> Bool {
        r == .wireless || (watchWired && r == .wired) || (watchUSB && r == .usb)
    }
    public mutating func reset(_ route: Route?) {
        previous = route
        incident = false
    }
    public mutating func update(_ next: Route?, wake: Bool = false) -> Change {
        // Core Audio may briefly report no default device during a handoff.
        guard let next else { return .unchanged }
        defer { previous = next }
        if personal(next) {
            if incident {
                incident = false
                return .reconnected
            }
            return .unchanged
        }
        if previous.map(personal) == true || (wake && next == .speakers) {
            incident = true
            return .protect
        }
        return .unchanged
    }
}
