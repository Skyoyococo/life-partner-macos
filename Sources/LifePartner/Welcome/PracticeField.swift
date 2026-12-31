import AppKit
import BuddyCore

/// No global event monitor, pasteboard, live capture, or hit testing outside this small view.
/// Only the three lessons below can run. The ring and image editor are the app's real views.
@MainActor final class PracticeField: CanvasView {
    unowned let app: AppDelegate
    var done: (WelcomeView.Lesson?, String) -> Void = { _, _ in }
    var practice = false { didSet { reset() } }
    private(set) var ring: RingCanvas?
    private var labels: [String?] = []
    private var held: Timer?
    private var moving: NSPoint?
    private var draggingFile = false
    private var holding = false
    private var origin = NSPoint.zero
    private var status = ""
    private let portrait = QingBrand.welcomeArt()
    private let mascot = NSRect(x: 60, y: 148, width: 214, height: 190)
    private let file = NSRect(x: 31, y: 383, width: 124, height: 42)
    var idle: Bool { held == nil && ring == nil && !draggingFile && !holding }

    init(_ app: AppDelegate) {
        self.app = app
        super.init(frame: .init(x: 0, y: 0, width: 336, height: 486))
        clipsToBounds = true
        setAccessibilityLabel("小青练习区。也可使用右侧按钮。")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }

    func stop() {
        held?.invalidate()
        held = nil
        moving = nil
        draggingFile = false
        holding = false
        ring?.removeFromSuperview()
        ring = nil
        labels.removeAll()
    }
    private func reset() {
        stop()
        status = ""
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    override func resetCursorRects() {
        if practice {
            addCursorRect(file, cursor: .openHand)
            addCursorRect(mascot, cursor: .pointingHand)
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard practice else { return }
        reset()
        origin = convert(event.locationInWindow, from: nil)
        if file.contains(origin) {
            draggingFile = true
            done(nil, "拖到小青身上，直接松手暂存，停一会儿选操作。")
            return
        }
        guard mascot.contains(origin) else { return }
        if event.clickCount == 2 {
            demonstrate(.capture)
            return
        }
        holding = true
        scheduleWheel()
    }
    private func scheduleWheel() {
        let delay = Double(app.workbench.ring.layout.delay) / 1000
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.held = nil
                guard self.holding || self.draggingFile, self.window?.isVisible == true else { return }
                self.reveal(file: self.draggingFile)
            }
        }
        held = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    override func mouseDragged(with event: NSEvent) {
        guard practice else { return }
        let p = convert(event.locationInWindow, from: nil)
        if draggingFile {
            moving = p
            if ring == nil {
                if mascot.contains(p) {
                    if held == nil { scheduleWheel() }
                } else {
                    held?.invalidate()
                    held = nil
                }
            }
            needsDisplay = true
        } else if holding && ring == nil && hypot(p.x - origin.x, p.y - origin.y) > 8 {
            reset()
        }
        if let ring { ring.selection = index(p) }
    }
    override func mouseUp(with event: NSEvent) {
        guard practice else { return }
        held?.invalidate()
        held = nil
        if draggingFile && ring == nil && mascot.contains(convert(event.locationInWindow, from: nil)) {
            reset()
            done(.file, "练习成功。真实文件会暂存在桌宠背包里。")
            return
        }
        if ring != nil && (holding || draggingFile) {
            confirm(index(convert(event.locationInWindow, from: nil)), file: draggingFile)
        }
        moving = nil
        draggingFile = false
        holding = false
        needsDisplay = true
    }
    private func index(_ p: NSPoint) -> Int? {
        RingLayout.index(x: p.x - bounds.midX, y: bounds.midY - p.y, insideWheel: true, sectors: labels.count)
    }
    private func confirm(_ index: Int?, file: Bool) {
        let label: String? = index.flatMap { labels.indices.contains($0) ? labels[$0] : nil }
        reset()
        if let label {
            done(file ? .file : .hold, "选中「" + label + "」 · 练习中不会执行工具。")
        } else {
            done(nil, index == nil ? "已取消。滑到工具上再松手，就可以选中它。" : "这个方向不可用，试试其他方向。")
        }
    }
    private func reveal(file: Bool) {
        let slots: [(String, String, String)]
        if file {
            slots = DropKind.files.visibleActions(in: app.modules).map { $0.slot(app.modules) }
        } else {
            let available = app.workbench.ring.choices
            slots = app.workbench.ring.layout.slots.map { id in
                available.first { $0.0 == id } ?? ("none", "已停用", "minus")
            }
        }
        labels = slots.map { $0.0 == "none" ? nil : $0.1 }
        let pet = app.pet.view
        let canvas = RingCanvas(slots, pet: pet?.pack?.manifest.name == "小青" ? pet : nil, lesson: true)
        canvas.frame.origin = NSPoint(x: bounds.midX - canvas.frame.midX, y: bounds.midY - canvas.frame.midY)
        canvas.complete = { [weak self] index in self?.confirm(index, file: file) }
        ring = canvas
        addSubview(canvas)
        status = file ? "文件轮盘" : "快捷轮盘"
        done(nil, file ? "滑到文件操作上松手。中心松手取消。" : "选中一个方向后松手。中心松手取消。")
        needsDisplay = true
    }
    func demonstrate(_ lesson: WelcomeView.Lesson) {
        reset()
        switch lesson {
        case .file, .hold:
            let file = lesson == .file
            reveal(file: file)
            let preferred = file ? "谁在用" : "划词翻译"
            guard let pick = labels.firstIndex(of: preferred) ?? labels.firstIndex(where: { $0 != nil }) else {
                done(nil, "轮盘方向均为空或已停用，可在轮盘设置中调整。")
                return
            }
            ring?.selection = pick
            done(lesson, file ? "文件直接松手可暂存，停留一下可选操作。" : "长按小青，滑向高亮的工具，再松手。")
        case .capture:
            guard app.modules.allows(.screenshots) else {
                done(nil, "「截图与贴图」已停用，可在模块管理中开启。")
                return
            }
            let demo = SampleCard(frame: NSRect(x: 0, y: 0, width: 542, height: 290))
            demo.portrait = portrait
            guard let image = demo.bitmapImageRepForCachingDisplay(in: demo.bounds) else { return }
            demo.cacheDisplay(in: demo.bounds, to: image)
            app.capture.edit(image)
            done(lesson, "已载入示例图。关掉编辑器后可以继续。")
        }
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { renderBitmapLayer(self, paint: drawContent) }
    override func draw(_ dirtyRect: NSRect) { drawContent() }
    private func drawContent() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clip(to: bounds)
        NSGradient(starting: NSColor(0xC6EADB), ending: NSColor(0xF5F7D8))?
            .draw(in: bounds, angle: 68)
        // A few fixed paths keep the landscape sharp at Retina scales without any idle animation.
        func ellipse(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: y, width: w, height: h)).fill()
        }
        func sparkle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: NSColor) {
            let path = NSBezierPath()
            for i in 0...7 {
                let a = Double(i) * .pi / 4
                let r = i % 2 == 0 ? radius : radius * 0.33
                let p = NSPoint(x: x + cos(a) * r, y: y + sin(a) * r)
                if i == 0 { path.move(to: p) } else { path.line(to: p) }
            }
            path.close()
            color.setFill()
            path.fill()
        }
        ellipse(215, 119, 79, 79, NSColor(0xFFFADE))
        for p in [(23.0, 145.0), (245.0, 199.0)] {
            let white = NSColor.white.withAlphaComponent(0.67)
            ellipse(p.0 + 9, p.1 - 10, 25, 24, white)
            ellipse(p.0 + 25, p.1 - 5, 21, 18, white)
            box(NSRect(x: p.0, y: p.1 + 1, width: 55, height: 12), 6, white)
        }
        ellipse(-135, 248, 388, 311, NSColor(0xA2D7B6))
        ellipse(105, 221, 459, 382, NSColor(0x86C9AC))
        ellipse(-86, 301, 432, 326, NSColor(0x6BBB98))
        ellipse(-85, 307, 555, 320, NSColor(0xC1E6AD))
        ellipse(-188, 361, 548, 339, NSColor(0x9DD5A9))
        ellipse(86, 382, 484, 296, NSColor(0x82C99E))
        for (x, y) in [(37.0, 337.0), (256.0, 356.0), (277.0, 417.0), (72.0, 398.0), (198.0, 447.0)] {
            for sign in [-1.0, 1.0] {
                ctx.saveGState()
                ctx.translateBy(x: x, y: y)
                ctx.rotate(by: sign * 0.7)
                ellipse(-2.4, -9, 5, 10, NSColor(0x37895D, 0.5))
                ctx.restoreGState()
            }
        }
        for (x, y) in [(58.0, 222.0), (244.0, 195.0), (265.0, 172.0), (75.0, 357.0), (295.0, 326.0)] {
            sparkle(x, y, x == 244 ? 11 : 6, x > 260 ? NSColor(0xFFF2A0) : .white)
        }
        text("Life Partner", NSRect(x: 28, y: 45, width: 184, height: 31), 21, .bold, .ink)
        text(
            app.preview ? "4.3  /  临时预览" : "4.3", NSRect(x: 180, y: 46, width: 127, height: 30),
            12, .semibold, NSColor(0x285A49), .right)
        if ring == nil {
            QingBrand.draw(mascot, art: portrait)
        }
        if practice && ring == nil {
            let r =
                moving.map { NSRect(x: $0.x - file.width / 2, y: $0.y - 21, width: file.width, height: 42) }
                ?? file
            box(r, 13, .white, border: NSColor(0xD8E8D8))
            symbol("doc.fill", .init(x: r.minX + 9, y: r.minY, width: 28, height: 42), 17, .accent)
            text("示例文件", .init(x: r.minX + 44, y: r.minY, width: 72, height: 42), 14, .semibold)
        } else if !practice {
            text("你好，我是小青", .init(x: 12, y: 363, width: 312, height: 36), 20, .bold, .ink, .center)
        }
        let note =
            practice
            ? (status.isEmpty ? "在这里试试长按、拖动或双击" : status + "  ·  点击一个方向试试")
            : app.preview ? "预览数据只保留到退出" : "工作搭把手，累了歇一会儿"
        text(
            note, .init(x: 14, y: practice ? 435 : 398, width: 308, height: 25), 13, .medium, NSColor(0x1E5343),
            .center)
    }
}

@MainActor private final class SampleCard: CanvasView {
    var portrait: NSImage?
    override func draw(_ dirtyRect: NSRect) {
        NSColor(0xE2F4E7).setFill()
        bounds.fill()
        box(bounds.insetBy(dx: 24, dy: 24), 22, .white)
        text("Life Partner", .init(x: 56, y: 62, width: 240, height: 26), 17, .bold, .accent)
        text("Take a short break.", .init(x: 56, y: 108, width: 296, height: 44), 26, .bold)
        text("今天，也要记得喝水。", .init(x: 56, y: 154, width: 272, height: 35), 19, .medium)
        text("小青的练习图", .init(x: 56, y: 206, width: 239, height: 22), 13, .medium, .muted)
        QingBrand.draw(.init(x: 331, y: 71, width: 162, height: 150), art: portrait)
    }
}
