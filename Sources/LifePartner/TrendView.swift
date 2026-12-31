import AppKit
import BuddyCore

@MainActor
final class TrendView: CanvasView {
    let habits = ActionButton("查看次数趋势")
    let cost = ActionButton("查看支出趋势")
    let smoking = ActionButton("查看吸烟支数和估算烟费")
    let span = ActionButton("切换统计时长")
    var count = 7
    private enum Metric: Int { case habits, expenses, smoking }
    private var metric: Metric = .habits {
        didSet {
            hover = nil
            needsDisplay = true
            cost.needsDisplay = true
            habits.needsDisplay = true
            smoking.needsDisplay = true
        }
    }
    var reload: () -> Void = {}
    var days: [Day] = [] {
        didSet {
            hover = nil
            needsDisplay = true
        }
    }
    private var hover: Int? { didSet { if hover != oldValue { needsDisplay = true } } }
    private var tracking: NSTrackingArea?
    private var showExpenses: Bool { metric == .expenses }
    private var kinds: [Kind] {
        switch metric {
        case .habits: [.water, .pee, .poop]
        case .expenses: [.expense]
        case .smoking: [.smoking]
        }
    }
    private var plot: NSRect {
        let x: CGFloat = showExpenses ? 70 : 46
        return NSRect(x: x, y: 116, width: bounds.width - x - 22, height: bounds.height - 168)
    }

    init() {
        super.init(frame: .zero)
        for (i, button) in [habits, cost, smoking].enumerated() {
            button.paint = { [weak self] r, hovered in
                guard let self else { return }
                let active = self.metric.rawValue == i
                if active { box(r.insetBy(dx: 1, dy: 1), 8, .white, border: .line) }
                text(
                    ["次数", "支出", "吸烟"][i], r, 13, active ? .semibold : .medium,
                    active || hovered ? .ink : .muted, .center)
            }
            button.actionBlock = { [weak self] in self?.metric = Metric(rawValue: i)! }
            addSubview(button)
        }
        span.paint = { [weak self] r, hovered in
            guard let self else { return }
            box(r.insetBy(dx: 0.5, dy: 0.5), 10, hovered ? .paper : .white, border: .line)
            text("近 \(self.count) 天", NSRect(x: 6, y: 0, width: 57, height: 32), 12, .medium, .ink, .center)
            symbol("chevron.down", NSRect(x: 61, y: 0, width: 21, height: 32), 10)
        }
        span.actionBlock = { [weak self] in self?.chooseRange() }
        addSubview(span)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("趋势统计")
    }
    required init?(coder: NSCoder) { fatalError() }

    func chooseRange() {
        let menu = NSMenu()
        for n in [7, 30] {
            let item = menu.addItem(withTitle: "近 \(n) 天", action: #selector(changeRange), keyEquivalent: "")
            item.target = self
            item.tag = n
            item.state = n == count ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: span.bounds.maxY + 4), in: span)
    }
    @objc func changeRange(_ item: NSMenuItem) {
        count = item.tag
        span.needsDisplay = true
        reload()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        habits.frame = NSRect(x: w - 280, y: 21, width: 53, height: 30)
        cost.frame = NSRect(x: w - 227, y: 21, width: 53, height: 30)
        smoking.frame = NSRect(x: w - 174, y: 21, width: 53, height: 30)
        span.frame = NSRect(x: w - 109, y: 20, width: 86, height: 32)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [
                .inVisibleRect, .activeInKeyWindow, .mouseMoved,
                .mouseEnteredAndExited,
            ], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hover = plot.contains(point) ? Int((point.x - plot.minX) / plot.width * CGFloat(days.count)) : nil
    }
    override func mouseExited(with event: NSEvent) { hover = nil }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        box(bounds.insetBy(dx: 0.5, dy: 0.5), 22, .white, border: .line)
        text("趋势统计", NSRect(x: 24, y: 17, width: 142, height: 38), 18, .bold)
        box(NSRect(x: w - 282, y: 19, width: 163, height: 34), 10, NSColor(0xF2F4F1))
        guard !days.isEmpty else { return }
        let n = CGFloat(days.count)
        var x: CGFloat = 25
        for k in kinds {
            let total = days.reduce(0) { $0 + $1[k] }
            box(NSRect(x: x, y: 76, width: 10, height: 10), 5, k.bar)
            let label = k == .expense ? "累计支出" : k.name
            x += 17
            x += text(label, NSRect(x: x, y: 67, width: 74, height: 27), 13, .regular, .muted) + 6
            let value = k == .expense ? "¥" + Money.format(total) : "\(total) \(k.unit)"
            x +=
                text(
                    value, NSRect(x: x, y: 67, width: k == .expense ? 137 : 66, height: 27),
                    14, .bold, .ink, .left, fit: true) + 27
            if k == .smoking {
                let cost = days.reduce(SmokingCost()) { $0 + $1.smokeCost }
                let estimate = cost.priced > 0 ? "估算烟费  ¥" + Money.format(cost.roundedCents) : ""
                let detail =
                    cost.priced < total
                    ? "\(total - cost.priced) 支未计价"
                    : "日均 " + String(format: "%.1f", Double(total) / Double(days.count)) + " 支"
                text(
                    [estimate, detail].filter { !$0.isEmpty }.joined(separator: "     "),
                    NSRect(x: x, y: 67, width: w - x - 16, height: 27), 13, .medium, .muted, .left, fit: true)
            } else if k == .expense {
                let average = (total + days.count / 2) / days.count
                text(
                    "日均  ¥" + Money.format(average), NSRect(x: x, y: 67, width: w - x - 16, height: 27),
                    13, .medium, .muted, .left, fit: true)
            }
        }
        let peak = days.map { day in kinds.map { day[$0] }.max() ?? 0 }.max() ?? 0
        let scale = showExpenses ? 100 : 1
        let step = max(1, Int(ceil(Double(peak) / Double(scale * 4))))
        let maxValue = CGFloat(step * 4 * scale)
        let area = plot
        let slot = area.width / n
        let base = area.maxY
        for i in 0...4 {
            let y = round(base - CGFloat(i) / 4 * area.height)
            text(
                (showExpenses ? "¥" : "") + String(step * i),
                NSRect(x: 4, y: y - 11, width: area.minX - 14, height: 22), 11, .medium, .muted, .right, fit: true)
            let path = NSBezierPath()
            path.move(to: NSPoint(x: area.minX, y: y + 0.5))
            path.line(to: NSPoint(x: area.maxX, y: y + 0.5))
            if i > 0 { path.setLineDash([4, 4], count: 2, phase: 0) }
            NSColor.line.setStroke()
            path.stroke()
        }
        let group = CGFloat(kinds.count)
        let barWidth = min(group == 1 ? 26 : 11, slot / (group + 1.8))
        let gap = min(3, barWidth * 0.25)
        for (i, day) in days.enumerated() {
            let mid = area.minX + slot * (CGFloat(i) + 0.5)
            if hover == i {
                box(
                    NSRect(x: mid - slot * 0.46, y: area.minY - 7, width: slot * 0.92, height: area.height + 9),
                    8, NSColor(0x25302A, 0.04))
            }
            for (j, k) in kinds.enumerated() {
                let x = mid + (CGFloat(j) - (group - 1) / 2) * (barWidth + gap) - barWidth / 2
                let h = day[k] == 0 ? 2 : max(3, CGFloat(day[k]) / maxValue * area.height)
                box(
                    NSRect(x: x, y: base - h, width: barWidth, height: h), min(h / 2, barWidth * 0.42),
                    day[k] == 0 ? k.bar.withAlphaComponent(0.4) : k.bar)
            }
            if n == 7 || (i % 5 == 0 && i <= days.count - 5) || i == days.count - 1 {
                let today = Calendar.current.isDateInToday(day.date)
                let label = today ? "今天" : Dates.short(day.date)
                text(
                    label, NSRect(x: mid - 23, y: base + 11, width: 46, height: 22),
                    12, today ? .bold : .medium, today ? .ink : .muted, .center)
            }
        }
        if let i = hover, days.indices.contains(i) {
            let day = days[i]
            let width: CGFloat = showExpenses ? 164 : 128
            let mid = area.minX + slot * (CGFloat(i) + 0.5)
            let left = mid + width + 20 > w ? mid - width - 10 : mid + 10
            let top = area.minY + 3
            box(.init(x: left, y: top, width: width, height: 40 + group * 23), 12, .ink)
            text(
                Dates.label(day.date) + " " + Dates.weekday(day.date),
                NSRect(x: left + 12, y: top + 6, width: width - 21, height: 23), 12, .medium, .white)
            for (j, k) in kinds.enumerated() {
                let y = top + 30 + CGFloat(j) * 23
                text(k.name, NSRect(x: left + 12, y: y, width: 32, height: 22), 12, .medium, k.bar)
                text(
                    day.display(k), NSRect(x: left + 47, y: y, width: width - 59, height: 22), 13, .bold, .white,
                    .right, fit: true)
            }
        }
    }
}
