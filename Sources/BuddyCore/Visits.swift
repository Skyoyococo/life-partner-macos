import Foundation

/// Small allowlist. There is no free-text message, file, path, command,
/// address or clipboard field. Localized UI names stay off the wire.
public enum VisitAction: UInt8, CaseIterable, Sendable {
    case hello = 1
    case accept, wave, water, coffee, lunch, rice, noodles, salad, inviteBreak, joinBreak, decline, leave, returned
    public var meal: Bool { self == .rice || self == .noodles || self == .salad }
    public var title: String {
        switch self {
        case .hello: "来敲门了"
        case .accept: "来串门啦"
        case .wave: "挥挥手"
        case .water: "一起喝水"
        case .coffee: "送一杯咖啡"
        case .lunch: "午饭投票"
        case .rice: "米饭"
        case .noodles: "面食"
        case .salad: "轻食"
        case .inviteBreak: "一起休息 5 分钟"
        case .joinBreak: "好，一起休息"
        case .decline: "稍后再约"
        case .leave: "回家了"
        case .returned: "休息结束，回来啦"
        }
    }
    public var icon: String {
        switch self {
        case .wave, .hello, .accept: "hand.wave.fill"
        case .coffee: "cup.and.saucer.fill"
        case .water: "drop.fill"
        case .lunch, .rice, .noodles, .salad: "fork.knife"
        case .inviteBreak, .joinBreak: "moon.stars.fill"
        case .decline, .leave, .returned: "house.fill"
        }
    }
}

/// Both peers run the same transition rules. The first 2 bytes identify the
/// app protocol and version. All frames are fixed size and have a strict order.
public struct VisitConversation: Sendable {
    public private(set) var selfAccepted = false
    public private(set) var peerAccepted = false
    public private(set) var introduced = false
    public private(set) var peerIntroduced = false
    public private(set) var ended = false
    public private(set) var poll = false
    public private(set) var myVote: VisitAction?
    public private(set) var peerVote: VisitAction?
    public private(set) var invited = false
    public private(set) var invitation = false
    public private(set) var breaking = false
    public var linked: Bool { !ended && selfAccepted && peerAccepted }
    public init() {}
    public mutating func packet(_ action: VisitAction) -> Data? {
        guard act(action, own: true) else { return nil }
        return Data([0x51, 1, action.rawValue])
    }
    public mutating func receive(_ data: Data) -> VisitAction? {
        guard data.count == 3, data.first == 0x51, data.dropFirst().first == 1,
            let value = data.last, let action = VisitAction(rawValue: value), act(action, own: false)
        else { return nil }
        return action
    }
    private mutating func act(_ a: VisitAction, own: Bool) -> Bool {
        guard !ended else { return false }
        if a == .leave {
            ended = true
            return true
        }
        if a == .hello {
            guard own ? !introduced : !peerIntroduced else { return false }
            if own { introduced = true } else { peerIntroduced = true }
            return true
        }
        guard introduced, peerIntroduced else { return false }
        if a == .accept {
            guard own ? !selfAccepted : !peerAccepted else { return false }
            if own { selfAccepted = true } else { peerAccepted = true }
            return true
        }
        guard linked else { return false }
        switch a {
        case .hello, .accept, .leave: return false
        case .water, .wave, .coffee: break
        case .lunch:
            if !poll || (myVote != nil && peerVote != nil) {
                poll = true
                myVote = nil
                peerVote = nil
            }
        case .rice, .noodles, .salad:
            guard poll, own ? myVote == nil : peerVote == nil else { return false }
            if own { myVote = a } else { peerVote = a }
        case .inviteBreak:
            guard !breaking, own ? !invited : !invitation else { return false }
            if own { invited = true } else { invitation = true }
            if invited && invitation {
                invited = false
                invitation = false
                breaking = true
            }
        case .joinBreak, .decline:
            guard own ? invitation : invited else { return false }
            invitation = false
            invited = false
            breaking = a == .joinBreak
        case .returned:
            if own && !breaking { return false }
            breaking = false
        }
        return true
    }
}

public enum VisitInvite {
    private static let alphabet = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
    public static func make() -> String {
        (0..<4).map { _ in String((0..<6).map { _ in alphabet.randomElement()! }) }.joined(separator: "-")
    }
    public static func normalize(_ raw: String) -> String? {
        guard raw.utf8.count <= 48 else { return nil }
        let text = raw.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        return text.count == 24 && text.allSatisfy { alphabet.contains($0) } ? text : nil
    }
}
