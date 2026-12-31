import Foundation

/// One subscription per concrete task. An identity is consumed at most once,
/// even if its producer retries the completion event.
public struct WaitGroup: Sendable {
    public enum Key: Hashable, Sendable {
        case job(String)
        case watch(UUID)
        case download
    }
    public enum Goal: String, CaseIterable, Sendable {
        case all = "全部完成"
        case any = "任意一项"
    }
    public enum Outcome: Sendable, Equatable { case done, incomplete, timedOut, cancelled }
    public let keys: [Key]
    public let goal: Goal
    public let stopOnFailure: Bool
    public private(set) var results: [Key: Bool] = [:]
    public private(set) var outcome: Outcome?
    public var succeeded: Int { results.values.filter { $0 }.count }
    public var pending: [Key] { keys.filter { results[$0] == nil } }
    public init?(_ keys: [Key], goal: Goal, stopOnFailure: Bool) {
        guard (1...8).contains(keys.count), Set(keys).count == keys.count else { return nil }
        self.keys = keys
        self.goal = goal
        self.stopOnFailure = stopOnFailure
    }
    public func observes(_ key: Key) -> Bool { outcome == nil && keys.contains(key) && results[key] == nil }
    @discardableResult public mutating func update(_ key: Key, success: Bool) -> Bool {
        guard observes(key) else { return false }
        results[key] = success
        if !success && stopOnFailure {
            outcome = .incomplete
        } else if goal == .any && success {
            outcome = .done
        } else if results.count == keys.count {
            outcome = succeeded == keys.count ? .done : .incomplete
        }
        return true
    }
    public mutating func expire() { if outcome == nil { outcome = .timedOut } }
    public mutating func cancel() { if outcome == nil { outcome = .cancelled } }
}
