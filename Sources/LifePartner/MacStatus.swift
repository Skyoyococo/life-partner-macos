import AppKit
import BuddyCore

extension MacActivity.Pressure {
    fileprivate var ink: NSColor {
        switch self {
        case .normal: .accent
        case .warning: NSColor(0x996000)
        case .critical: NSColor(0xBE3635)
        }
    }
    fileprivate var trace: NSColor {
        switch self {
        case .normal: NSColor(0x28A967)
        case .warning: NSColor(0xE69A19)
        case .critical: NSColor(0xE85852)
        }
    }
}

private enum Format {
    static func percent(_ value: Double?, short: Bool = false) -> String {
        guard let value else { return "—" }
        return String(format: short ? "%.1f%%" : "%.2f%%", value * 100)
    }

    static func gb(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        return String(format: "%.2f GB", Double(bytes) / 1_073_741_824)
    }

    static func count(_ value: Int?) -> String {
        value?.formatted(.number.locale(Locale(identifier: "zh_CN"))) ?? "—"
    }
}

/// One short-lived sampler belongs to the menu, shared by its two status views.
@MainActor
final class MacStatusButton: ActionButton {
    private(set) var data = MacActivity()
    private var task: Task<Void, Never>?
    private weak var page: MacStatusPage?
    var sampling: Bool { task != nil }

    init() {
        super.init("查看整台 Mac 的 CPU 负载与内存压力")
        paint = { [weak self] bounds, hover in self?.paintSummary(bounds, hover) }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { task?.cancel() }

    func start(page: MacStatusPage?) {
        task?.cancel()
        self.page = page
        let detailed = page != nil
        task = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                let sample = MacActivity.Reading.sample(details: detailed)
                guard let warming = await self?.receive(sample) else { return }
                let interval = warming ? Duration.milliseconds(350) : .seconds(detailed ? 1 : 2)
                do {
                    try await Task.sleep(for: interval, tolerance: .milliseconds(70))
                } catch { return }
            }
        }
    }

    private func receive(_ sample: MacActivity.Reading) -> Bool? {
        guard !Task.isCancelled else { return nil }
        data.append(sample)
        if let page {
            page.update()
        } else {
            setAccessibilityLabel("CPU 负载 \(loadText)，内存压力 \(pressureText)，查看详情")
            needsDisplay = true
        }
        return data.points.count == 1
    }

    func stop() {
        task?.cancel()
        task = nil
        page = nil
        data = MacActivity()
    }

    private var loadText: String {
        data.points.count < 2 ? "采样中" : Format.percent(data.cpu?.busy, short: true)
    }
    private var pressureText: String {
        data.latest?.pressure?.title ?? "—"
    }

    private func paintSummary(_ rect: NSRect, _ hover: Bool) {
        let pressure = data.latest?.pressure
        box(
            rect.insetBy(dx: 0.5, dy: 0.5), 12, hover ? NSColor(0xF0FAF5) : .white,
            border: hover ? NSColor(0x92C5B2) : .line)
        func slot(_ left: CGFloat, _ width: CGFloat) -> NSRect {
            NSRect(x: left, y: 0, width: width, height: rect.height)
        }
        symbol("cpu", slot(11, 21), 14, NSColor(0x2179A8), .semibold)
        text("CPU 负载", slot(38, 62), 12, .medium)
        text(loadText, slot(96, 53), 13, .bold, NSColor(0x196E9A), .right, fit: true)
        box(NSRect(x: 161, y: 10, width: 1, height: rect.height - 20), 0, .line)
        symbol("memorychip", slot(173, 22), 14, pressure?.ink ?? .muted, .semibold)
        text("内存压力", slot(201, 58), 12, .medium)
        text(pressureText, slot(265, 34), 13, .semibold, pressure?.ink ?? .muted, .right)
        symbol("chevron.right", slot(304, 22), 10, .muted, .semibold)
    }
}

@MainActor
final class MacStatusPage: CanvasView {
    let back = iconButton("chevron.left", "返回快记")
    private let source: MacStatusButton
    private let system = NSColor(0xF06057)
    private let user = NSColor(0x159ED0)
    private var data: MacActivity { source.data }

    init(source: MacStatusButton) {
        self.source = source
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 488))
        wantsLayer = true
        back.frame = NSRect(x: 10, y: 9, width: 34, height: 34)
        back.keyEquivalent = "\u{1b}"
        addSubview(back)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var cpuParts: [(String, String, NSColor)] {
        [
            ("系统", Format.percent(data.cpu?.system), system),
            ("用户", Format.percent(data.cpu?.user), user),
            ("闲置", Format.percent(data.cpu?.idle), NSColor(0x99A9A3)),
        ]
    }
    private var memoryParts: [(String, String)] {
        let memory = data.latest?.memory
        return [
            ("物理内存", Format.gb(memory?.physical)), ("App 内存", Format.gb(memory?.app)),
            ("已使用内存", Format.gb(memory?.used)), ("联动内存", Format.gb(memory?.wired)),
            ("已缓存文件", Format.gb(memory?.cached)), ("被压缩", Format.gb(memory?.compressed)),
            ("已使用的交换", Format.gb(memory?.swap)),
        ]
    }

    func update() {
        let counts = data.latest?.counts
        let cpu = cpuParts.map { $0.0 + $0.1 }.joined(separator: "，")
        let memory = memoryParts.map { $0.0 + $0.1 }.joined(separator: "，")
        setAccessibilityLabel(
            "整机 CPU 负载 \(Format.percent(data.cpu?.busy))，\(cpu)，线程 \(Format.count(counts?.threads))，"
                + "进程 \(Format.count(counts?.processes))，内存压力 \(data.latest?.pressure?.title ?? "未知")，\(memory)")
        needsDisplay = true
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { renderBitmapLayer(self, paint: drawContent) }
    override func draw(_ dirtyRect: NSRect) { drawContent() }

    private func drawContent() {
        NSColor.paper.setFill()
        bounds.fill()
        text("系统状态", NSRect(x: 48, y: 8, width: 126, height: 36), 18, .bold)
        let interval = historyWidth < 5 ? "每秒更新" : "实时更新 · 近 \(Int(ceil(historyWidth))) 秒"
        text(interval, NSRect(x: 170, y: 10, width: 171, height: 34), 11, .medium, .muted, .right)
        paintCPU()
        paintMemory()
    }

    private func paintCPU() {
        card(y: 54, height: 174, symbolName: "cpu", title: "CPU 负载", color: NSColor(0x167BA9))
        let busy = data.points.count < 2 ? "采样中" : Format.percent(data.cpu?.busy)
        text(busy, NSRect(x: 210, y: 62, width: 119, height: 28), 19, .bold, .ink, .right)
        let plot = NSRect(x: 29, y: 98, width: 302, height: 56)
        grid(plot)
        trace(plot, value: { $0.cpu?.busy }, color: { _ in user })
        trace(plot, value: { $0.cpu?.system }, color: { _ in system })
        for (i, (name, percent, color)) in cpuParts.enumerated() {
            let x = CGFloat(29 + 104 * i)
            box(NSRect(x: x, y: 171, width: 7, height: 7), 3.5, color)
            text(name, NSRect(x: x + 12, y: 162, width: 28, height: 24), 12, .medium, .muted)
            text(percent, NSRect(x: x + 40, y: 162, width: 54, height: 24), 12, .semibold, .ink, .right, fit: true)
        }
        divider(193)
        let counts = data.latest?.counts
        pair("线程", Format.count(counts?.threads), left: 29, y: 198, width: 138)
        pair("进程", Format.count(counts?.processes), left: 193, y: 198, width: 138)
        box(NSRect(x: 180, y: 202, width: 1, height: 16), 0, .line)
    }

    private func paintMemory() {
        let pressure = data.latest?.pressure
        let tone = pressure?.ink ?? .muted
        card(y: 238, height: 235, symbolName: "memorychip", title: "内存压力", color: tone)
        box(NSRect(x: 267, y: 249, width: 64, height: 23), 11.5, tone.withAlphaComponent(0.10))
        box(NSRect(x: 279, y: 257, width: 7, height: 7), 3.5, pressure?.trace ?? .muted)
        text(pressure?.title ?? "未知", NSRect(x: 289, y: 249, width: 34, height: 23), 12, .semibold, tone, .center)
        let plot = NSRect(x: 29, y: 282, width: 302, height: 61)
        grid(plot)
        trace(plot, value: { $0.pressureFraction }, color: { $0.pressure?.trace ?? .muted })
        let items = memoryParts
        for (index, item) in items.prefix(6).enumerated() {
            let left = CGFloat(index.isMultiple(of: 2) ? 29 : 193)
            pair(item.0, item.1, left: left, y: CGFloat(351 + index / 2 * 26), width: 138)
        }
        box(NSRect(x: 180, y: 355, width: 1, height: 69), 0, .line)
        divider(433)
        pair(items[6].0, items[6].1, left: 29, y: 439, width: 302)
    }

    private func divider(_ y: CGFloat) {
        box(NSRect(x: 29, y: y, width: 302, height: 1), 0, .line)
    }

    private func pair(_ name: String, _ value: String, left: CGFloat, y: CGFloat, width: CGFloat) {
        let labelWidth: CGFloat = width > 140 ? 145 : 64
        text(name, NSRect(x: left, y: y, width: labelWidth, height: 24), 12, .medium, .muted)
        text(
            value, NSRect(x: left + labelWidth, y: y, width: width - labelWidth, height: 24),
            12.5, .semibold, .ink, .right, fit: true)
    }

    private func card(y: CGFloat, height: CGFloat, symbolName: String, title: String, color: NSColor) {
        box(NSRect(x: 14.5, y: y, width: 331, height: height), 17, .white, border: .line)
        symbol(symbolName, NSRect(x: 27, y: y + 8, width: 22, height: 28), 15, color, .semibold)
        text(title, NSRect(x: 55, y: y + 8, width: 144, height: 28), 15, .bold)
    }
}

extension MacStatusPage {
    private var historyWidth: Double {
        guard let first = data.points.first, let last = data.points.last else { return 0 }
        return last.time - first.time
    }

    private func grid(_ rect: NSRect) {
        box(rect, 0, NSColor(0xF8FAF9))
        let grid = NSBezierPath()
        for index in 0...4 {
            let y = rect.minY + rect.height * CGFloat(index) / 4
            grid.move(to: NSPoint(x: rect.minX, y: y))
            grid.line(to: NSPoint(x: rect.maxX, y: y))
        }
        for index in 0...8 {
            let x = rect.minX + rect.width * CGFloat(index) / 8
            grid.move(to: NSPoint(x: x, y: rect.minY))
            grid.line(to: NSPoint(x: x, y: rect.maxY))
        }
        grid.lineWidth = 0.5
        NSColor(0xDBE6E1).setStroke()
        grid.stroke()
    }

    /// Place actual samples along the time axis. Never backfill a graph with repeated
    /// values. A missing reading breaks the line, and pressure changes keep their color.
    private func trace(
        _ rect: NSRect,
        value: (MacActivity.Point) -> Double?,
        color: (MacActivity.Point) -> NSColor
    ) {
        guard let last = data.points.last else { return }
        let seconds = max(historyWidth, 2)
        let plot = rect.insetBy(dx: 2, dy: 1)
        var points = [NSPoint]()
        var ink: NSColor?
        func finish() {
            guard let first = points.first, let end = points.last, let ink else { return }
            if points.count == 1 {
                box(NSRect(x: first.x - 2, y: first.y - 2, width: 4, height: 4), 2, ink)
                return
            }
            let path = NSBezierPath()
            path.move(to: first)
            for p in points.dropFirst() { path.line(to: p) }
            let area = path.copy() as! NSBezierPath
            area.line(to: NSPoint(x: end.x, y: rect.maxY))
            area.line(to: NSPoint(x: first.x, y: rect.maxY))
            area.close()
            NSGradient(starting: ink.withAlphaComponent(0.32), ending: ink.withAlphaComponent(0.10))?
                .draw(in: area, angle: 90)
            ink.setStroke()
            path.lineWidth = 1.5
            path.lineJoinStyle = .round
            path.stroke()
        }

        for item in data.points {
            guard let level = value(item) else {
                finish()
                points.removeAll(keepingCapacity: true)
                ink = nil
                continue
            }
            let tone = color(item)
            if ink != tone, let end = points.last {
                finish()
                points = [end]
            }
            ink = tone
            points.append(
                NSPoint(
                    x: plot.maxX - (last.time - item.time) / seconds * plot.width,
                    y: plot.maxY - min(1, max(0, level)) * plot.height))
        }
        finish()
    }
}
