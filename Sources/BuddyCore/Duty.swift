import Foundation

/// All on-the-wire fields are enumerations or short, validated task identifiers.
/// No arbitrary tool arguments, approval decisions, project paths or prompts cross the pipe.
public enum DutyAgent: String, Codable, Sendable, CaseIterable {
    case codex, claude, build, demo
    public var title: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .build: "本地编译"
        case .demo: "演示任务"
        }
    }
}
public enum DutyPhase: String, Codable, Sendable, CaseIterable {
    case thinking, working, waiting, failed, complete, ended
    public var active: Bool { self == .thinking || self == .working }
    public var title: String {
        switch self {
        case .thinking: "思考中"
        case .working: "工作中"
        case .waiting: "等你确认"
        case .failed: "执行失败"
        case .complete: "已完成"
        case .ended: "已结束"
        }
    }
}
public struct DutyPulse: Codable, Equatable, Sendable {
    public static let pipeName = "duty-v1.fifo"
    public let agent: DutyAgent
    public let session: String
    public let phase: DutyPhase
    public var id: String { agent.rawValue + "." + session }
    public var valid: Bool {
        guard (1...70).contains(session.utf8.count),
            session.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
            })
        else { return false }
        return true
    }
    public init(agent: DutyAgent, session: String, phase: DutyPhase) {
        self.agent = agent
        self.session = session
        self.phase = phase
    }
    private struct Hook: Decodable {
        let hookEventName: String
        let sessionID: String
        let notificationType: String?
        let agentID: String?
        enum CodingKeys: String, CodingKey {
            case hookEventName = "hook_event_name"
            case sessionID = "session_id"
            case notificationType = "notification_type"
            case agentID = "agent_id"
        }
    }
    public static func hook(_ data: Data, agent: DutyAgent) -> Self? {
        guard [.codex, .claude].contains(agent), data.count <= 2_097_152,
            let event = try? JSONDecoder().decode(Hook.self, from: data),
            event.agentID == nil
        else { return nil }
        let phase: DutyPhase
        switch event.hookEventName {
        case "UserPromptSubmit": phase = .thinking
        case "PreToolUse", "PostToolUse", "PostToolUseFailure": phase = .working
        case "PermissionRequest": phase = .waiting
        case "Notification"
        where ["permission_prompt", "idle_prompt", "elicitation_dialog"].contains(event.notificationType ?? ""):
            phase = .waiting
        case "Stop": phase = .complete
        case "StopFailure": phase = .failed
        case "SessionEnd", "Interrupt": phase = .ended
        default: return nil
        }
        // Some clients use opaque, case-sensitive IDs rather than UUIDs.
        // Deep links are handled separately and only accept actual UUIDs.
        let session = UUID(uuidString: event.sessionID)?.uuidString.lowercased() ?? event.sessionID
        let pulse = Self(agent: agent, session: session, phase: phase)
        return pulse.valid ? pulse : nil
    }
}

public protocol PartnerFrame: Codable, Sendable {
    var valid: Bool { get }
}
extension DutyPulse: PartnerFrame {}
public typealias DutyFrames = PartnerFrames<DutyPulse>
public struct PartnerFrames<Event: PartnerFrame>: Sendable {
    private var buffer = Data()
    private var overflow = false
    public init() {}
    public mutating func feed(_ data: Data) -> [Event] {
        var result = [Event]()
        for byte in data {
            if byte == 10 {
                if !overflow, let value = try? JSONDecoder().decode(Event.self, from: buffer), value.valid {
                    result.append(value)
                }
                buffer.removeAll(keepingCapacity: true)
                overflow = false
            } else if buffer.count < 500 {
                buffer.append(byte)
            } else {
                overflow = true
            }
        }
        return result
    }
}

public struct DutyItem: Identifiable, Equatable, Sendable {
    public let pulse: DutyPulse
    public let since: Date
    public var id: String { pulse.id }
    public var title: String { pulse.agent.title + " · " + String(pulse.session.suffix(7)) }
}
public struct DutyBoard: Sendable {
    public static let capacity = 24
    public private(set) var items = [DutyItem]()
    public init() {}
    public var waiting: [DutyItem] { items.filter { $0.pulse.phase == .waiting } }
    public var active: Int { items.filter { $0.pulse.phase.active }.count }
    public mutating func forget(_ id: String) { items.removeAll { $0.id == id } }
    @discardableResult public mutating func receive(_ pulse: DutyPulse, now: Date = Date()) -> Bool {
        guard pulse.valid, !items.contains(where: { $0.pulse == pulse }) else { return false }
        forget(pulse.id)
        if pulse.phase != .ended { items.insert(DutyItem(pulse: pulse, since: now), at: 0) }
        while items.count > Self.capacity {
            let victim =
                items.lastIndex(where: { [.failed, .complete].contains($0.pulse.phase) }) ?? items.lastIndex(
                    where: { $0.pulse.phase != .waiting }) ?? items.endIndex - 1
            items.remove(at: victim)
        }
        return true
    }
}

public enum DutyHooks {
    public enum Issue: LocalizedError {
        case unexpected
        public var errorDescription: String? { "已有配置格式不受支持，未写入任何更改。请使用「复制配置」手动合并。" }
    }
    private static let marker = " # life-partner-duty-v1"
    public static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    /// Keep the original command's exit status. A missing or offline notifier
    /// must not flip a build result or exit an interactive shell.
    public static func buildExample(helper: String) -> String {
        let tool = shellQuote(helper)
        return """
            (
              \(tool) build project working || :
              if swift build; then
                \(tool) build project complete || :
                exit 0
              else
                build_result=$?
                \(tool) build project failed || :
                exit "$build_result"
              fi
            )
            """
    }
    /// A closed app or disabled module takes the shell's no-op path, without launching the helper.
    public static func merge(existing: Data?, agent: DutyAgent, helper: String, pipe: String, install: Bool) throws
        -> Data
    {
        guard agent == .codex || agent == .claude,
            !helper.contains("\n"), !pipe.contains("\n")
        else { throw Issue.unexpected }
        var root = [String: Any]()
        if let existing {
            guard existing.count < 2 * 1024 * 1024,
                let object = try JSONSerialization.jsonObject(with: existing) as? [String: Any]
            else { throw Issue.unexpected }
            root = object
        }
        if root["hooks"] != nil && !(root["hooks"] is [String: Any]) { throw Issue.unexpected }
        var map = root["hooks"] as? [String: Any] ?? [:]
        var events = [
            "UserPromptSubmit", "PermissionRequest", "PreToolUse", "PostToolUse", "Stop", "SessionEnd",
            "Interrupt",
        ]
        if agent == .claude { events += ["Notification", "StopFailure", "PostToolUseFailure"] }
        let cmd =
            "if test -p " + shellQuote(pipe) + "; then " + shellQuote(helper) + " " + agent.rawValue
            + " || true; fi" + marker
        for event in Set(map.keys).union(events) {
            if map[event] != nil && !(map[event] is [[String: Any]]) { throw Issue.unexpected }
            var groups = map[event] as? [[String: Any]] ?? []
            groups.removeAll { group in
                guard let hooks = group["hooks"] as? [[String: Any]], hooks.count == 1,
                    let line = hooks.first?["command"] as? String
                else { return false }
                return line.hasSuffix(marker) && line.contains("PartnerSignal") && line.hasPrefix("if test -p ")
            }
            if install && events.contains(event) {
                groups.append(["hooks": [["type": "command", "command": cmd, "timeout": 3]]])
            }
            if !groups.isEmpty {
                map[event] = groups
            } else if let old = map[event] as? [Any], !old.isEmpty {
                map.removeValue(forKey: event)
            }
        }
        if !map.isEmpty || root["hooks"] != nil { root["hooks"] = map }
        return try JSONSerialization.data(
            withJSONObject: root, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
    }
}
