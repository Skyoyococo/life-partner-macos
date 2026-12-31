import AppKit
import BuddyCore

/// An optional in-process desktop card for Macs where the system gallery rejects local signatures.
@MainActor
final class DesktopWidget: NSObject {
    enum Content: String {
        case today = "今日记录"
        case tools = "工具箱"
    }
    private let content: Content
    private var sizeKey: String { content == .today ? "desktopSize" : "toolDesktopSize" }
    private var originKey: String { content == .today ? "desktopOrigin" : "toolDesktopOrigin" }
    private var yOffset: CGFloat { content == .today ? 24 : 202 }

    enum Size: Int, CaseIterable {
        case hidden, small, medium
        var title: String {
            switch self {
            case .hidden: "隐藏"
            case .small: "小号"
            case .medium: "中号"
            }
        }
    }
    private let defaults: UserDefaults?
    private unowned let app: AppDelegate
    private(set) var panel: NSPanel?
    private(set) var size = Size.hidden
    private var card: DesktopCard? { panel?.contentView as? DesktopCard }

    init(app: AppDelegate, defaults: UserDefaults?, content: Content = .today) {
        self.content = content
        self.app = app
        self.defaults = defaults
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(adjust), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        if let saved = Size(rawValue: defaults?.integer(forKey: sizeKey) ?? 0), saved != .hidden {
            show(saved)
        }
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        for option in Size.allCases {
            let item = menu.addItem(withTitle: option.title, action: #selector(pick(_:)), keyEquivalent: "")
            item.tag = option.rawValue
            item.target = self
            item.state = size == option ? .on : .off
        }
        if panel != nil {
            menu.addItem(.separator())
            menu.addItem(
                withTitle: content == .today ? "查看统计" : "打开工具箱",
                action: content == .today
                    ? #selector(AppDelegate.openStatistics) : #selector(AppDelegate.openToolbox), keyEquivalent: ""
            )
            .target = app
            menu.addItem(withTitle: "移回主屏幕", action: #selector(resetPosition), keyEquivalent: "").target = self
        }
        return menu
    }
    @objc private func pick(_ sender: NSMenuItem) { if let mode = Size(rawValue: sender.tag) { show(mode) } }

    func show(_ mode: Size) {
        let previous = panel?.frame.origin
        panel?.orderOut(nil)
        panel = nil
        size = mode
        defaults?.set(mode.rawValue, forKey: sizeKey)
        guard mode != .hidden, let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let saved = defaults?.string(forKey: originKey).map(NSPointFromString)
        let origin = previous ?? saved ?? NSPoint(x: frame.minX + 24, y: frame.minY + yOffset)
        let bounds = NSRect(origin: origin, size: NSSize(width: mode == .small ? 158 : 338, height: 158))
        let panel = NSPanel(
            contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.title = "Life Partner · " + content.rawValue
        let rect = NSRect(origin: .zero, size: bounds.size)
        let view: DesktopSurface
        switch content {
        case .today:
            let today = DesktopCard(frame: rect)
            today.toolTip = "点按快记，点金额看统计。拖动移位，右键调整大小或隐藏。"
            today.open = { [weak self] stats in
                guard let app = self?.app else { return }
                if stats { app.openStatistics() } else if app.popover?.isShown != true { app.toggleMenu() }
            }
            view = today
        case .tools:
            let tools = ToolsCard(frame: rect)
            tools.toolTip = "点工具直接使用，点标题设置快捷键。拖动移位，右键调整大小或隐藏。"
            tools.open = { [weak self] id in
                guard let app = self?.app else { return }
                if let id { app.toolbox.run(id) } else { app.openToolbox() }
            }
            view = tools
        }
        view.context = { [weak self] in self?.menu() }
        view.moved = { [weak self] in self?.adjust() }
        panel.contentView = view
        self.panel = panel
        adjust()
        try? refresh()
        panel.orderFrontRegardless()
    }

    @objc private func resetPosition() {
        guard let screen = NSScreen.main else { return }
        panel?.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 24, y: screen.visibleFrame.minY + yOffset))
        adjust()
    }

    @objc private func adjust() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame.insetBy(dx: 5, dy: 5)
        let frame = panel.frame
        let point = NSPoint(
            x: min(max(frame.minX, area.minX), area.maxX - frame.width),
            y: min(max(frame.minY, area.minY), area.maxY - frame.height))
        panel.setFrameOrigin(point)
        defaults?.set(NSStringFromPoint(point), forKey: originKey)
    }

    func refresh() throws {
        if let tools = panel?.contentView as? ToolsCard {
            tools.items = app.toolbox.snapshot.items
            tools.setAccessibilityLabel(
                "工具箱，" + tools.items.map { $0.title + " " + $0.shortcut }.joined(separator: "，"))
            tools.needsDisplay = true
            return
        }
        guard let card else { return }
        let today = try app.ledger.days(ending: Date(), count: 1)[0]
        if card.day != today {
            card.day = today
            card.setAccessibilityLabel(
                "今日记录，" + Kind.allCases.map { $0.name + today.display($0) }.joined(separator: "，"))
            card.needsDisplay = true
        }
    }
}

@MainActor
private class DesktopSurface: CanvasView {
    func activate(_ point: NSPoint) {}
    var context: () -> NSMenu? = { nil }
    var moved: () -> Void = {}
    private var downPoint = NSPoint.zero
    private var original = NSPoint.zero
    private var dragging = false
    var small: Bool { bounds.width < 250 }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) {
        downPoint = NSEvent.mouseLocation
        original = window?.frame.origin ?? .zero
        dragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        let x = mouse.x - downPoint.x
        let y = mouse.y - downPoint.y
        if !dragging && hypot(x, y) < 4 { return }
        dragging = true
        window?.setFrameOrigin(NSPoint(x: original.x + x, y: original.y + y))
    }
    override func mouseUp(with event: NSEvent) {
        if dragging {
            moved()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) { activate(point) }
    }
    override func rightMouseDown(with event: NSEvent) {
        if let menu = context() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }

}

@MainActor
private final class DesktopCard: DesktopSurface {
    var day = Day(.distantPast)
    var open: (Bool) -> Void = { _ in }
    override func activate(_ point: NSPoint) { open(priceArea.contains(point)) }
    private var priceArea: NSRect {
        small ? NSRect(x: 8, y: 122, width: 142, height: 31) : NSRect(x: 146, y: 9, width: 103, height: 34)
    }
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let ink = dark ? NSColor.white : .ink
        let paper = dark ? NSColor(0x25292A, 0.97) : NSColor(0xFCFCF9, 0.98)
        box(bounds.insetBy(dx: 0.5, dy: 0.5), 22, paper, border: .white.withAlphaComponent(0.22))
        let side: CGFloat = small ? 24 : 30
        QingBrand.draw(NSRect(x: 10, y: 10, width: side, height: side))
        text(
            "周" + Dates.weekday(day.date).suffix(1) + "  " + Dates.short(day.date),
            NSRect(x: 15 + side, y: 10, width: small ? 82 : 101, height: side), small ? 13 : 15, .bold, ink, .left,
            fit: true)
        if small {
            symbol(
                "plus.circle.fill", NSRect(x: 124, y: 10, width: 24, height: 24), 15, ink.withAlphaComponent(0.65))
        } else {
            let button = NSRect(x: 258, y: 11, width: 66, height: 29)
            box(button, 14, NSColor(0xD8F3DF))
            text("＋ 快记", button, 12, .semibold, .ink, .center)
        }
        Buddy.pig.draw(NSRect(x: priceArea.minX, y: priceArea.midY - 12, width: 24, height: 24))
        let amount = (small ? "支出  " : "") + day.display(.expense)
        text(
            amount,
            NSRect(
                x: priceArea.minX + 28, y: priceArea.minY, width: priceArea.width - 30, height: priceArea.height),
            14, .semibold, ink, .left, fit: true)
        for (i, kind) in [Kind.water, .pee, .poop, .smoking].enumerated() {
            let rect =
                small
                ? NSRect(x: 10 + (i % 2) * 71, y: 39 + (i / 2) * 43, width: 67, height: 39)
                : NSRect(x: 12 + i * 80, y: 49, width: 74, height: 96)
            box(rect, small ? 11 : 14, dark ? kind.bar.withAlphaComponent(0.29) : kind.tint)
            let icon =
                small
                ? NSRect(x: rect.minX + 5, y: rect.minY + 5, width: 29, height: 29)
                : NSRect(x: rect.minX + 12, y: rect.minY + 8, width: 50, height: 50)
            Buddy(kind).draw(icon)
            let label = small ? "\(day[kind])" : "\(kind.name)  \(day[kind])"
            let field =
                small
                ? NSRect(x: rect.minX + 34, y: rect.minY, width: 27, height: 39)
                : NSRect(x: rect.minX + 3, y: rect.minY + 60, width: 68, height: 25)
            text(label, field, small ? 16 : 14, .semibold, ink, .center, fit: true)
        }
    }
}

@MainActor
private final class ToolsCard: DesktopSurface {
    var items: [ToolboxSnapshot.Item] = []
    var open: (String?) -> Void = { _ in }

    private func tile(_ i: Int) -> NSRect {
        if small {
            return NSRect(x: 9, y: 30 + i * 20, width: 140, height: 20)
        }
        return NSRect(x: 10 + i % 2 * 162, y: 33 + i / 2 * 40, width: 156, height: 36)
    }

    override func activate(_ point: NSPoint) {
        let item = items.prefix(6).enumerated().first { tile($0.offset).contains(point) }
        open(item?.element.id)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let ink = dark ? NSColor.white : .ink
        let muted = dark ? NSColor(0xB4C4C0) : NSColor(0x65736E)
        box(
            bounds.insetBy(dx: 0.5, dy: 0.5), 22, dark ? NSColor(0x222927, 0.98) : NSColor(0xFAFBF8, 0.98),
            border: .white.withAlphaComponent(0.22))
        symbol(
            "wrench.and.screwdriver.fill", NSRect(x: 12, y: 6, width: 18, height: 22), 12,
            dark ? NSColor(0x9CE7BF) : .accent)
        text("工具箱", NSRect(x: 34, y: 6, width: 80, height: 22), small ? 13 : 14, .bold, ink)
        if !small {
            text("全部工具", NSRect(x: 225, y: 6, width: 82, height: 22), 11, .medium, muted, .right)
        }
        symbol("chevron.right", NSRect(x: bounds.width - 28, y: 6, width: 17, height: 22), 10, muted)
        for (index, item) in items.prefix(6).enumerated() {
            let r = tile(index)
            let colors = toolColors(index)
            let color = dark ? colors.tint : colors.ink
            let badge = NSRect(
                x: r.minX + (small ? 1 : 5), y: r.minY + (small ? 1 : 4), width: small ? 18 : 28,
                height: small ? 18 : 28)
            if !small {
                box(r, 11, dark ? NSColor(0x323B39) : .white, border: ink.withAlphaComponent(0.06))
                box(badge, 9, dark ? colors.ink.withAlphaComponent(0.4) : colors.tint)
            }
            symbol(item.symbol, badge, small ? 10 : 13, color, .semibold)
            let start = badge.maxX + (small ? 3 : 5)
            let keyWidth: CGFloat = small ? 60 : 55
            text(
                item.title, NSRect(x: start, y: r.minY, width: r.maxX - start - keyWidth, height: r.height),
                small ? 11 : 12, .medium, ink, .left, fit: true)
            let key = NSRect(
                x: r.maxX - keyWidth + 1, y: r.minY, width: keyWidth - (small ? 3 : 9), height: r.height)
            text(
                item.shortcut, key, small ? 10 : 11, .medium, item.shortcut == "未设置" ? muted : color, .right,
                fit: true)
        }
    }
}
