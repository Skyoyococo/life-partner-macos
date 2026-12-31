import AppKit
import BuddyCore

// All drawings use a 128-point, top-left coordinate system, including the menu artwork.
enum Buddy {
    case drop, duck, swirl, pig, sprout, smokingSprout, cloud

    init(_ kind: Kind) {
        switch kind {
        case .water: self = .drop
        case .pee: self = .duck
        case .poop: self = .swirl
        case .expense: self = .pig
        case .smoking: self = .cloud
        }
    }

    func draw(_ rect: NSRect, jump: CGFloat = 0, decorated: Bool = false, asleep: Bool = false) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / 128, y: rect.height / 128)
        let ink = NSColor(0x382F2C)
        let pink = NSColor(0xFF937F)
        let p = NSBezierPath()
        func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: .init(x: x, y: y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { p.line(to: .init(x: x, y: y)) }
        func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            p.curve(to: .init(x: x, y: y), controlPoint1: .init(x: a, y: b), controlPoint2: .init(x: c, y: d))
        }
        func finish(_ fill: NSColor? = nil, _ width: CGFloat = 3.4, _ stroke: NSColor? = nil) {
            if let fill {
                fill.setFill()
                p.fill()
            }
            if width > 0 {
                (stroke ?? ink).setStroke()
                p.lineWidth = width
                p.lineJoinStyle = .round
                p.lineCapStyle = .round
                p.stroke()
            }
            p.removeAllPoints()
        }
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor, _ width: CGFloat = 0) {
            p.appendOval(in: .init(x: x, y: y, width: w, height: h))
            finish(color, width)
        }
        func face(_ x: CGFloat, _ y: CGFloat, _ space: CGFloat = 16, smile: Bool = true) {
            for side: CGFloat in [-1, 1] {
                let a = x + space * side
                oval(a + side * 6 - 6, y + 5, 12, 7, pink.withAlphaComponent(0.85))
                if asleep || jump > 0.48 {
                    let h: CGFloat = asleep ? 4 : -5
                    move(a - 4, y)
                    curve(a - 2, y + h, a + 2, y + h, a + 4, y)
                    finish(nil, 3)
                } else {
                    oval(a - 3.1, y - 4.6, 6.2, 9.2, ink)
                }
            }
            if smile {
                move(x - 5.5, y + 4)
                curve(x - 4, y + 10, x + 4, y + 10, x + 5.5, y + 4)
                finish(nil, 3)
            }
        }
        func star(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor) {
            let r = size * (1 + jump * 0.45)
            move(x, y - r)
            curve(x + 1, y - 2, x + 2, y - 1, x + r * 0.76, y)
            curve(x + 2, y + 1, x + 1, y + 2, x, y + r)
            curve(x - 1, y + 2, x - 2, y + 1, x - r * 0.76, y)
            curve(x - 2, y - 1, x - 1, y - 2, x, y - r)
            finish(color, 1.7)
        }
        if decorated {
            oval(23 + jump * 6, 109, 83 - jump * 12, 10, NSColor(0x5F5035, 0.12))
            star(109, 35 - jump * 9, 7, NSColor(0xFFE070))
            star(15, 53 - jump * 6, 5.5, .white)
            oval(97, 17 - jump * 6, 4, 4, ink)
            oval(25, 36 - jump * 5, 4, 4, .white)
        }
        ctx.translateBy(x: 64, y: 108 - jump * 12)
        ctx.rotate(by: jump * (self == .duck || self == .pig ? 0.1 : -0.1))
        ctx.scaleBy(x: 1 - jump * 0.035, y: 1 + jump * 0.025)
        ctx.translateBy(x: -64, y: -108)

        switch self {
        case .cloud:
            move(32, 95)
            curve(5, 95, 1, 56, 29, 51)
            curve(30, 17, 79, 11, 88, 43)
            curve(103, 40, 111, 51, 110, 63)
            curve(128, 72, 116, 98, 97, 95)
            curve(90, 107, 73, 109, 63, 100)
            curve(53, 109, 39, 106, 32, 95)
            finish(NSColor(0xF9F8FF), 4)
            move(17, 78)
            curve(31, 93, 95, 95, 115, 74)
            curve(118, 86, 108, 95, 96, 92)
            curve(87, 104, 73, 105, 63, 96)
            curve(53, 106, 41, 104, 33, 92)
            curve(25, 92, 19, 86, 17, 78)
            finish(NSColor(0xC6C4E6), 0)
            face(63, 66, 18, smile: false)
            move(58, 74)
            curve(61, 71, 65, 71, 68, 74)
            finish()
            oval(93, 20, 12, 12, .white, 3)
            oval(109, 9, 6, 6, .white, 2)
        case .drop:
            let blue = NSColor(0x75C9FE)
            oval(42, 96, 15, 16, blue, 3.2)
            oval(72, 96, 15, 16, blue, 3.2)
            move(65, 13)
            curve(60, 11, 56, 22, 48, 32)
            curve(35, 47, 22, 61, 24, 79)
            curve(26, 100, 44, 106, 64, 106)
            curve(88, 106, 106, 95, 105, 73)
            curve(104, 52, 81, 32, 71, 18)
            curve(69, 15, 67, 13, 65, 13)
            finish(blue)
            move(28, 82)
            curve(37, 97, 81, 106, 103, 73)
            curve(103, 93, 87, 104, 64, 104)
            curve(45, 104, 32, 98, 28, 82)
            finish(NSColor(0x44AFF1), 0)
            move(52, 41)
            curve(49, 45, 44, 50, 42, 55)
            finish(nil, 6, .white)
            oval(36, 60, 5, 6, .white)
            move(35, 82)
            curve(28, 84, 18, 76, 19, 70)
            finish(nil, 3.5)
            move(94, 81)
            curve(101, 84, 111, 75, 110, 70)
            finish(nil, 3.5)
            face(65, 71)
        case .duck:
            let yellow = NSColor(0xFFDA50)
            move(60, 35)
            curve(49, 28, 49, 18, 54, 18)
            curve(57, 17, 60, 21, 62, 24)
            curve(65, 13, 74, 17, 70, 23)
            line(66, 30)
            finish(yellow, 3)
            move(81, 67)
            curve(97, 68, 103, 62, 108, 59)
            curve(114, 55, 116, 64, 113, 75)
            curve(109, 98, 94, 109, 63, 109)
            curve(35, 109, 17, 93, 30, 73)
            curve(10, 51, 27, 26, 55, 26)
            curve(82, 26, 96, 49, 81, 67)
            finish(yellow)
            move(29, 89)
            curve(42, 104, 96, 104, 110, 73)
            curve(106, 99, 86, 108, 62, 107)
            curve(44, 107, 32, 99, 29, 89)
            finish(NSColor(0xFFBB38), 0)
            move(36, 42)
            curve(38, 39, 41, 37, 45, 36)
            finish(nil, 5, .white)
            face(48, 54, 14, smile: false)
            move(38, 62)
            curve(45, 57, 48, 58, 52, 61)
            curve(56, 64, 61, 63, 59, 68)
            curve(57, 74, 35, 74, 32, 69)
            curve(30, 65, 35, 65, 38, 62)
            finish(NSColor(0xFF943E), 2.7)
            move(62, 81)
            curve(71, 73, 80, 80, 87, 76)
            curve(97, 73, 87, 97, 70, 92)
            finish(NSColor(0xFFE774), 2.9)
            move(14, 106)
            line(28, 106)
            move(99, 106)
            line(116, 106)
            finish(nil, 2.5)
        case .swirl:
            move(30, 72)
            curve(24, 63, 29, 52, 42, 48)
            curve(39, 30, 70, 32, 61, 15)
            curve(59, 11, 64, 11, 69, 14)
            curve(86, 22, 91, 34, 85, 46)
            curve(101, 48, 106, 61, 99, 72)
            curve(119, 78, 120, 105, 95, 107)
            curve(83, 108, 44, 108, 30, 107)
            curve(8, 105, 10, 80, 30, 72)
            finish(NSColor(0xC98757))
            move(17, 91)
            curve(29, 105, 94, 105, 111, 88)
            curve(114, 107, 92, 106, 80, 106)
            line(33, 106)
            curve(24, 106, 18, 101, 17, 91)
            finish(NSColor(0xAC683E), 0)
            move(42, 48)
            curve(50, 45, 57, 47, 63, 43)
            move(85, 46)
            curve(81, 50, 78, 51, 74, 51)
            move(30, 72)
            curve(33, 70, 39, 70, 43, 70)
            move(99, 72)
            curve(96, 70, 92, 70, 89, 70)
            finish(nil, 3.2)
            move(53, 39)
            curve(56, 37, 61, 36, 64, 34)
            finish(nil, 4.5, NSColor(0xFFE0B5))
            move(38, 61)
            curve(39, 59, 42, 57, 44, 57)
            finish(nil, 4, NSColor(0xFFE0B5))
            face(65, 79, 17)
        case .pig:
            let rose = NSColor(0xFFA9AF)
            let darkRose = NSColor(0xF57D8B)
            move(105, 75)
            curve(118, 70, 122, 79, 116, 81)
            curve(111, 84, 110, 69, 122, 71)
            finish(nil, 3)
            oval(35, 94, 15, 18, rose, 3)
            oval(78, 94, 15, 18, rose, 3)
            oval(20, 41, 88, 65, rose, 3.4)
            move(27, 59)
            curve(17, 54, 24, 36, 29, 36)
            curve(33, 36, 41, 40, 43, 46)
            finish(rose, 3.1)
            move(76, 47)
            curve(84, 34, 94, 37, 94, 41)
            curve(99, 53, 93, 58, 91, 59)
            finish(rose, 3.1)
            move(46, 49)
            curve(51, 47, 62, 47, 68, 49)
            finish(nil, 3.5)
            face(58, 69, 20, smile: false)
            oval(44, 70, 28, 18, darkRose, 2.8)
            oval(51, 76, 4, 7, ink)
            oval(61, 76, 4, 7, ink)
            let y = 9 - 8 * jump
            oval(47, y, 25, 25, NSColor(0xFFCA42), 3)
            oval(51, y + 4, 17, 17, NSColor(0xFFE279))
            move(56, y + 9)
            line(59.5, y + 12)
            line(63, y + 9)
            move(59.5, y + 12)
            line(59.5, y + 17)
            move(56, y + 14)
            line(63, y + 14)
            finish(nil, 1.8)
        case .sprout, .smokingSprout:
            move(63, 48)
            curve(65, 37, 65, 28, 74, 21)
            finish(nil, 4)
            move(63, 37)
            curve(44, 41, 31, 28, 31, 17)
            curve(51, 13, 62, 21, 63, 37)
            finish(NSColor(0x72D899), 3.8)
            move(67, 32)
            curve(68, 13, 83, 7, 99, 11)
            curve(97, 28, 83, 36, 67, 32)
            finish(NSColor(0xA0DE68), 3.8)
            move(16, 84)
            curve(16, 56, 38, 40, 64, 40)
            curve(93, 40, 112, 59, 112, 84)
            curve(112, 105, 94, 112, 64, 112)
            curve(34, 112, 16, 106, 16, 84)
            finish(NSColor(0xFCFFF4), 4)
            if self == .smokingSprout {
                face(64, 71, 19, smile: false)
                move(58, 80)
                curve(59, 86, 65, 86, 69, 82)
                finish(nil, 3)
            } else {
                face(64, 77, 19)
            }
            oval(22, 96, 20, 15, NSColor(0xFCFFF4), 3.3)
            oval(86, 96, 20, 15, NSColor(0xFCFFF4), 3.3)
            if self == .smokingSprout {
                // Anchor the filter to the right corner of the mouth.
                move(133, 86)
                curve(148, 75, 122, 69, 137, 56)
                finish(nil, 3.8, NSColor(0x9792B3))
                move(129, 74)
                curve(125, 69, 123, 62, 127, 57)
                finish(nil, 2.6, NSColor(0xADA8C6))
                ctx.translateBy(x: 68, y: 83)
                ctx.rotate(by: 0.21)
                let body = NSRect(x: 0, y: -5.5, width: 68, height: 11)
                p.appendRoundedRect(body, xRadius: 3, yRadius: 3)
                finish(.white, 0)
                p.appendRect(NSRect(x: 1, y: -5, width: 19, height: 10))
                finish(NSColor(0xF6B659), 0)
                p.appendRect(NSRect(x: 60, y: -5, width: 7, height: 10))
                finish(NSColor(0xF57650), 0)
                for x: CGFloat in [20, 60] {
                    move(x, -5)
                    line(x, 5)
                    finish(nil, 2.5)
                }
                p.appendRoundedRect(body, xRadius: 3, yRadius: 3)
                finish(nil, 3.3)
            }
        }
    }
}

@MainActor
final class RecordCard: ActionButton {
    let kind: Kind
    let compact: Bool
    private(set) var value = 0
    private(set) var mouseClicks = 0
    private var lastTime = ""
    private var estimate = ""
    func update(_ day: Day) {
        value = day[kind]
        lastTime = day.latest[kind].map { "上次 " + Dates.time($0) } ?? ""
        if kind == .smoking {
            let cost = day.smokeCost
            estimate = cost.priced > 0 ? "估算 ¥" + Money.format(cost.roundedCents) : (value == 0 ? "" : "仅记支数")
            if cost.priced > 0 && cost.priced < value { estimate += "*" }
            toolTip = "吸烟 · 单击加一支，双击减一支  ⌘5\n\(estimate) · \(value - cost.priced) 支未计价"
        }
        let action = kind == .expense ? "点按记账" : "单击加一，双击减一"
        setAccessibilityLabel(
            [kind.name, "已记" + display, estimate, lastTime, action].filter { !$0.isEmpty }.joined(separator: "，"))
        needsDisplay = true
    }
    private var display: String { kind == .expense ? "¥" + Money.format(value) : "\(value) \(kind.unit)" }
    private var start: TimeInterval = 0
    private var timer: Timer?
    private var phase: CGFloat = 1
    private var decreasing = false

    init(_ kind: Kind, compact: Bool) {
        self.kind = kind
        self.compact = compact
        super.init(kind.name)
        toolTip = kind == .expense ? "记录花钱  ⌘4" : "\(kind.name) · 单击加一，双击减一  ⌘\(kind.rawValue + 1)"
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        // Let NSButton track the release, including a drag outside that cancels the click.
        mouseClicks = event.clickCount
        defer { mouseClicks = 0 }
        super.mouseDown(with: event)
    }

    func celebrate(decreasing: Bool = false) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        timer?.invalidate()
        self.decreasing = decreasing
        start = ProcessInfo.processInfo.systemUptime
        phase = 0
        let timer = Timer(
            timeInterval: 1.0 / 45, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func tick() {
        phase = min(1, (ProcessInfo.processInfo.systemUptime - start) / 0.52)
        if phase >= 1 || window == nil {
            timer?.invalidate()
            timer = nil
            phase = 1
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let w = bounds.width
        let h = bounds.height
        let pad: CGFloat = compact ? 14 : 16
        let radius: CGFloat = compact ? 17 : 23
        box(r, radius, kind.tint, border: hovered ? kind.bar : NSColor(0x2F312C, 0.045))
        if isHighlighted { box(r, radius, NSColor(0x22302B, 0.06)) }
        let jump = sin(phase * .pi) * (1 - phase * 0.25)
        if compact && w > 240 && kind != .smoking {
            text(kind.name, NSRect(x: 14, y: 10, width: 68, height: 24), 15, .semibold)
            text(lastTime, NSRect(x: 85, y: 10, width: 144, height: 24), 11, .medium, .muted, .right)
            let plus = NSRect(x: 14, y: 43, width: 27, height: 27)
            box(plus, 13.5, .white)
            symbol(decreasing && phase < 1 ? "minus" : "plus", plus, 13, .ink, .bold)
            text(
                display, NSRect(x: 51, y: 35, width: 180, height: 39), kind == .expense ? 21 : 24, .bold, .ink,
                .left, fit: true)
            Buddy(kind).draw(NSRect(x: w - 94, y: 1, width: 82, height: 82), jump: jump, decorated: true)
            return
        }
        text(kind.name, NSRect(x: pad, y: pad - 3, width: w - 2 * pad, height: 24), compact ? 15 : 18, .semibold)
        if !lastTime.isEmpty && kind != .smoking {
            text(
                lastTime, NSRect(x: pad + 40, y: pad - 3, width: w - 2 * pad - 40, height: 24),
                compact ? 10 : 11, .medium, NSColor.ink.withAlphaComponent(0.65), .right, fit: true)
        }
        let diameter: CGFloat = compact ? 27 : 33
        let plusY = kind == .smoking ? (compact ? 43 : h - 86) : h - pad - diameter
        let plus = NSRect(x: pad, y: plusY, width: diameter, height: diameter)
        box(plus, diameter / 2, .white.withAlphaComponent(hovered ? 1 : 0.88))
        symbol(decreasing && phase < 1 ? "minus" : "plus", plus, compact ? 13 : 17, .ink, .bold)
        if kind == .smoking {
            let side: CGFloat = compact ? 57 : min(81, w * 0.47)
            let icon = NSRect(
                x: compact ? 108 : w - side - 6, y: compact ? 25 : h - side - 46, width: side, height: side)
            Buddy.cloud.draw(icon, jump: jump)
            let x: CGFloat = compact ? 49 : pad
            let y: CGFloat = compact ? 35 : 39
            let width: CGFloat = compact ? 55 : w - 2 * pad
            let num = text(
                String(value), NSRect(x: x, y: y, width: width - 19, height: 39), compact ? 25 : 34, .bold, .ink,
                .left, fit: true)
            text("支", NSRect(x: x + num + 4, y: y + 4, width: 18, height: 39), compact ? 12 : 15, .medium)
            let costBox =
                compact
                ? NSRect(x: 171, y: 11, width: lastTime.isEmpty ? 147 : 78, height: 24)
                : NSRect(x: pad, y: 74, width: w - pad - 15, height: 20)
            text(estimate, costBox, compact ? 11 : 12, .medium, .muted, .left, fit: true)
            if phase < 1 {
                text(
                    decreasing ? "−1" : "+1",
                    NSRect(
                        x: compact ? 125 : 51, y: compact ? 12 - phase * 8 : plusY - phase * 12, width: 30,
                        height: 23), 13, .bold, .ink.withAlphaComponent(1 - phase), .center)
            }
            return
        }
        let side = min(w * (compact ? 0.55 : 0.62), h * (kind == .expense ? 0.59 : 0.68))
        let rect = NSRect(
            x: w - side - (compact ? 3 : 6), y: h - side - 3 - (hovered ? 2 : 0), width: side, height: side)
        Buddy(kind).draw(rect, jump: jump, decorated: true)
        let numberSize: CGFloat = compact ? 25 : 34
        let top = pad + (compact ? 21 : 25)
        let field = NSRect(x: pad, y: top, width: w - pad - side * 0.64, height: numberSize + 8)
        if kind == .expense {
            var price = field
            // Reserve room for the coin above the pig, including the moving frame.
            price.size.width = compact ? rect.minX + side * 0.35 - pad - 11 : w - 2 * pad
            text(display, price, compact ? 19 : 27, .bold, .ink, .left, fit: true)
        } else {
            let size = text(
                String(value),
                .init(
                    x: field.minX, y: field.minY, width: field.width - 20,
                    height: field.height), numberSize, .bold, .ink, .left, fit: true)
            text(
                "次", NSRect(x: pad + size + 4, y: top + (compact ? 4 : 7), width: 22, height: numberSize + 6),
                compact ? 12 : 15, .medium)
        }
        if phase < 1 && kind != .expense {
            text(
                decreasing ? "−1" : "+1",
                NSRect(x: pad + diameter, y: plus.minY - phase * 21, width: 30, height: 23),
                compact ? 13 : 16, .heavy, NSColor.ink.withAlphaComponent(1 - phase), .center)
        }
    }
}
