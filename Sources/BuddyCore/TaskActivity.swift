import Foundation

/// Bounded by the existing board. A repeated working signal renews only that task,
/// even when the UI suppresses an unchanged row.
public struct TaskActivity: Sendable {
    public private(set) var heartbeats: [String: Date] = [:]
    private var cancelled = Set<String>()
    public init() {}
    public func deadline(minutes: Int) -> Date? {
        heartbeats.values.min()?.addingTimeInterval(Double(minutes) * 60)
    }
    public mutating func update(_ board: DutyBoard, pulse: DutyPulse? = nil, now: Date = Date()) {
        let ids = Set(board.items.lazy.filter { $0.pulse.agent != .demo && $0.pulse.phase.active }.map(\.id))
        cancelled.formIntersection(ids)
        heartbeats = heartbeats.filter { ids.contains($0.key) }
        if let pulse, ids.contains(pulse.id), pulse.phase.active, !cancelled.contains(pulse.id) {
            heartbeats[pulse.id] = now
        }
    }
    public mutating func expire(minutes: Int, now: Date = Date()) {
        heartbeats = heartbeats.filter { now.timeIntervalSince($0.value) < Double(minutes) * 60 }
    }
    public mutating func cancelCurrent() {
        cancelled.formUnion(heartbeats.keys)
        heartbeats.removeAll()
    }
}
