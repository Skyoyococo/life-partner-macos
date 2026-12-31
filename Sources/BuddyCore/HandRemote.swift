import Foundation

// Bit order is index, middle, ring, little. Ignore the thumb so either hand works.
public enum HandShape: Int, CaseIterable, Codable, Sendable {
    case fist = 0
    case index, middle, pair, ring, indexRing, middleRing, three
    case little, horns, middleLittle, indexMiddleLittle, ringLittle, indexRingLittle, lastThree, palm

    public var title: String {
        switch self {
        case .palm: return "张开手掌"
        case .fist: return "握拳"
        default:
            return ["食指", "中指", "无名指", "小指"].enumerated().compactMap { i, name in
                rawValue & (1 << i) == 0 ? nil : name
            }.joined(separator: "＋")
        }
    }
}

public enum HandMotion: String, Codable, CaseIterable, Sendable {
    case hold = "保持"
    case up = "向上划"
    case down = "向下划"
}

public enum RemoteAction: String, Codable, CaseIterable, Sendable {
    case toggle = "播放 / 暂停"
    case louder = "音量调高"
    case quieter = "音量调低"
    case scrollDown = "往下浏览"
    case scrollUp = "往上浏览"
    case mute = "切换静音"
    case stop = "结束遥控"
    case off = "不执行"

    var repeatable: Bool { [.louder, .quieter, .scrollDown, .scrollUp].contains(self) }
}

public struct HandBinding: Codable, Equatable, Sendable {
    public var shape: HandShape
    public var motion: HandMotion
    public var action: RemoteAction
    public init(_ shape: HandShape, _ motion: HandMotion, _ action: RemoteAction) {
        self.shape = shape
        self.motion = motion
        self.action = action
    }
}

public struct HandSettings: Codable, Equatable, Sendable {
    public enum Sensitivity: String, Codable, CaseIterable, Sendable {
        case low = "稳健"
        case normal = "标准"
        case high = "灵敏"
        var distance: Double {
            switch self {
            case .low: 0.13
            case .normal: 0.085
            case .high: 0.055
            }
        }
        var hold: TimeInterval {
            switch self {
            case .low: 0.65
            case .normal: 0.45
            case .high: 0.3
            }
        }
    }
    public static let durations = [5, 15, 30, 60, 120]
    public var minutes = 30
    public var feedback = true
    public var sensitivity = Sensitivity.normal
    public var bindings: [HandBinding] = [
        .init(.fist, .hold, .toggle),
        .init(.index, .up, .scrollDown), .init(.index, .down, .scrollUp),
        .init(.pair, .up, .louder), .init(.pair, .down, .quieter),
        .init(.three, .hold, .stop),
    ]
    public init() {}

    public var problem: String? {
        guard bindings.count == 6, Self.durations.contains(minutes) else { return "设置无效，请恢复默认" }
        let enabled = bindings.filter { $0.action != .off }
        guard !enabled.isEmpty else { return "请至少设置一个动作" }
        for (i, binding) in enabled.enumerated() {
            guard binding.shape != .palm else { return "张开手掌用于唤醒和复位" }
            for other in enabled.prefix(i) where other.shape == binding.shape {
                if other.motion == binding.motion {
                    return "「\(binding.shape.title)」的\(binding.motion.rawValue)重复了"
                }
                if other.motion == .hold || binding.motion == .hold {
                    return "「\(binding.shape.title)」不能同时设置保持和划动"
                }
            }
        }
        return nil
    }
}

/// Coordinates use Vision's lower-left origin. The palm, not a fingertip, drives vertical motion.
public struct HandSample: Equatable, Sendable {
    public let shape: HandShape
    public let y: Double
    public init(_ shape: HandShape, y: Double) {
        self.shape = shape
        self.y = y
    }

    public struct Finger: Sendable {
        public let base, joint, tip: CGPoint
        public init(_ base: CGPoint, _ joint: CGPoint, _ tip: CGPoint) {
            self.base = base
            self.joint = joint
            self.tip = tip
        }
    }

    public init?(wrist: CGPoint, fingers: [Finger]) {
        guard fingers.count == 4 else { return nil }
        let knuckles = CGPoint(
            x: fingers.reduce(0) { $0 + $1.base.x } / 4,
            y: fingers.reduce(0) { $0 + $1.base.y } / 4)
        let dx = knuckles.x - wrist.x
        let dy = knuckles.y - wrist.y
        let scale = hypot(dx, dy)
        guard scale > 0.045, dy > scale * 0.68 else { return nil }
        func projection(_ a: CGPoint, _ b: CGPoint) -> Double {
            ((a.x - b.x) * dx + (a.y - b.y) * dy) / (scale * scale)
        }
        var mask = 0
        for (i, finger) in fingers.enumerated() {
            let distal = projection(finger.tip, finger.joint)
            let full = projection(finger.tip, finger.base)
            if distal > 0.18 && full > 0.40 {
                mask |= 1 << i
            } else if distal > 0.08 && full > 0.28 {
                return nil  // Half-bent or foreshortened fingers aren't a deliberate pose.
            }
        }
        guard let shape = HandShape(rawValue: mask) else { return nil }
        self.init(shape, y: (wrist.y + knuckles.y) / 2)
    }
}

/// One open palm arms a short interaction. Returning to the palm resets the stroke.
/// A return movement in the opposite direction must never undo the previous command.
public struct HandRecognizer: Sendable {
    private let settings: HandSettings
    private var previousTime: TimeInterval?
    private var seen = -Double.infinity
    private var lastIntent = -Double.infinity
    private var since: TimeInterval = 0
    private var pose: HandShape?
    private var origin = 0.0
    private var fired: HandMotion?
    private var missed = false
    private var count = 0
    private var lastFire = -Double.infinity
    public private(set) var awake = false
    public private(set) var needsReset = false
    public init(settings: HandSettings) { self.settings = settings }

    public mutating func accept(_ sample: HandSample?, at time: TimeInterval) -> RemoteAction? {
        guard time.isFinite, time > (previousTime ?? -Double.infinity) else { return nil }
        if time - seen > 1.5 || time - lastIntent > 8 {
            awake = false
            needsReset = false
            fired = nil
        }
        if let previousTime, time - previousTime > 0.38 { pose = nil }
        previousTime = time
        guard let sample, (0...1).contains(sample.y) else {
            // Allow one missed landmark frame in a static pose. Never join two distant swipes.
            if missed || time - seen > 0.18 { pose = nil }
            missed = true
            return nil
        }
        if missed && time - seen > 0.24 { pose = nil }
        missed = false
        seen = time
        if sample.shape != pose {
            pose = sample.shape
            since = time
            origin = sample.y
            if fired != nil { needsReset = true }
            return nil
        }
        let elapsed = time - since
        if sample.shape == .palm {
            if elapsed >= (awake ? 0.14 : 0.6) {
                awake = true
                lastIntent = time
                fired = nil
                count = 0
                needsReset = false
            }
            return nil
        }
        guard awake, !needsReset, elapsed >= 0.12, time - lastFire >= 0.20 else { return nil }
        let dy = sample.y - origin
        let motion: HandMotion
        let held = settings.bindings.first { $0.shape == sample.shape && $0.motion == .hold && $0.action != .off }
        if let held {
            // Give the hand time to settle into a fist. Exiting needs a longer, intentional hold.
            if abs(dy) >= settings.sensitivity.distance {
                origin = sample.y
                since = time
                return nil
            }
            guard elapsed >= (held.action == .stop ? 1.2 : settings.sensitivity.hold) else { return nil }
            motion = .hold
        } else if abs(dy) >= settings.sensitivity.distance {
            motion = dy > 0 ? .up : .down
        } else {
            return nil
        }
        guard let row = settings.bindings.first(where: { $0.shape == sample.shape && $0.motion == motion }),
            row.action != .off
        else { return nil }
        if let fired, fired != motion || motion == .hold || !row.action.repeatable || count >= 3 {
            return nil
        }
        fired = motion
        count += 1
        origin = sample.y
        lastIntent = time
        lastFire = time
        needsReset = motion == .hold || !row.action.repeatable || count >= 3
        return row.action
    }
}
