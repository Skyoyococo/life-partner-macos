import AppKit
import BuddyCore
import SwiftUI

@MainActor final class EdgeDrawer: NSObject, ObservableObject {
    enum Side: String {
        case left = "左"
        case right = "右"
    }
    struct Candidate: Identifiable {
        let window: NSWindow
        let title: String
        let symbol: String
        var id: ObjectIdentifier { ObjectIdentifier(window) }
    }
    private unowned let app: AppDelegate
    private let defaults: UserDefaults?
    private var work: Workbench { app.workbench }
    @Published private(set) var tabs: [DrawerTab] = []
    @Published var automatic: Bool {
        didSet {
            defaults?.set(automatic, forKey: "drawer.snap")
            observers()
        }
    }
    @Published var hover: Bool {
        didSet { defaults?.set(hover, forKey: "drawer.hover") }
    }
    @Published var delay: Double {
        didSet { defaults?.set(delay, forKey: "drawer.delay") }
    }
    private weak var moving: NSWindow?
    private var settle: Timer?
    private(set) var concealed = false
    private let deferred = NSHashTable<NSWindow>.weakObjects()
    private var sleeping = false
    var covered: Bool {
        concealed || sleeping || app.pet.capturing || app.pet.temporarilyHidden || app.deskGuard.active
            || work.rest.sleeping
    }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        automatic = defaults?.bool(forKey: "drawer.snap") ?? false
        hover = defaults?.object(forKey: "drawer.hover") as? Bool ?? true
        delay = min(0.9, max(0.1, defaults?.object(forKey: "drawer.delay") as? Double ?? 0.28))
        super.init()
    }
    func connect() {
        app.capture.live.willPauseAll = { [weak self] in
            for tab in self?.tabs ?? [] { tab.shouldResume = false }
        }
        app.modules.register(
            .drawer,
            state: { [weak self] in
                guard let self else { return nil }
                return tabs.isEmpty ? (automatic ? "等待停靠" : nil) : "\(tabs.count) 个标签"
            },
            change: { [weak self] on in
                if on { self?.observers() } else { self?.stop() }
            })
    }
    func show() {
        work.windows.present("drawer", "边缘抽屉", 500, 454) { DrawerPanel(drawer: self) }
    }
    private func observers() {
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        center.removeObserver(self)
        workspace.removeObserver(self)
        settle?.invalidate()
        settle = nil
        moving = nil
        guard app.modules.allows(.drawer) else { return }
        if automatic {
            center.addObserver(
                self, selector: #selector(moved(_:)), name: NSWindow.willMoveNotification, object: nil)
            center.addObserver(
                self, selector: #selector(moved(_:)), name: NSWindow.didMoveNotification, object: nil)
        }
        guard !tabs.isEmpty else {
            sleeping = false
            return
        }
        center.addObserver(
            self, selector: #selector(closed(_:)), name: NSWindow.willCloseNotification, object: nil)
        center.addObserver(
            self, selector: #selector(displays), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        for event in [
            NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.willSleepNotification,
        ] {
            workspace.addObserver(self, selector: #selector(suspend), name: event, object: nil)
        }
        for event in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(wake), name: event, object: nil)
        }
    }
    @objc private func suspend() {
        sleeping = true
        visibility()
    }
    @objc private func wake() {
        sleeping = false
        visibility()
    }
    func visibility(conceal: Bool? = nil) {
        if let conceal { concealed = conceal }
        if !covered && deferred.count > 0 {
            var known: [NSWindow] = Array(work.windows.panels.values)
            known.append(contentsOf: [app.language.translation, app.language.book].compactMap { $0 })
            known += app.capture.editors
            known += app.capture.live.sessions.compactMap { $0.panel }
            for window in deferred.allObjects where known.contains(window) { window.orderFrontRegardless() }
            deferred.removeAllObjects()
        }
        for tab in tabs {
            if covered {
                tab.fold()
                if !app.pet.capturing { tab.shouldResume = false }
                tab.panel.orderOut(nil)
            } else {
                tab.panel.orderFrontRegardless()
            }
        }
    }
    func updateDuty(_ phase: DutyPhase?) {
        for tab in tabs where tab.window === work.windows["duty"] { tab.badge.phase = phase }
    }
    var candidates: [Candidate] {
        var list = [Candidate]()
        func add(_ window: NSWindow?, _ name: String, _ symbol: String) {
            guard let window, window.isVisible, !window.isMiniaturized, !window.ignoresMouseEvents,
                window.attachedSheet == nil, !tabs.contains(where: { $0.window === window })
            else { return }
            list.append(.init(window: window, title: name, symbol: symbol))
        }
        add(app.language.translation, "划词翻译", "character.bubble")
        add(app.language.book, "单词本", "book")
        for key in [
            "note", "bag", "duty", "memory", "interruptions", "queue", "downloads", "receipt", "replay", "dev",
            "pins", "countdown",
        ] {
            if let window = work.windows[key] {
                add(
                    window, window.title.replacingOccurrences(of: "Life Partner · ", with: ""),
                    app.toolbox.items.first { $0.id == key }?.symbol ?? "rectangle")
            }
        }
        for (i, editor) in app.capture.editors.enumerated() where editor.result == nil {
            add(editor, (editor.canvas.pinned ? "贴图 " : "截图 ") + String(i + 1), "pin")
        }
        for (i, session) in app.capture.live.sessions.enumerated() where session.settings == nil {
            add(session.panel, "动态贴图 \(i + 1)", "rectangle.on.rectangle")
        }
        return list
    }
    func park(_ option: Candidate, side: Side) {
        guard app.modules.allows(.drawer), !covered, tabs.count < 8,
            candidates.contains(where: { $0.id == option.id }),
            let screen = option.window.screen ?? NSScreen.main
        else { return }
        let session = app.capture.live.sessions.first { $0.panel === option.window && $0.settings == nil }
        let tab = DrawerTab(self, candidate: option, session: session, side: side, screen: screen)
        tabs.append(tab)
        observers()
        updateDuty(work.duty.primary?.pulse.phase)
        tab.fold()
        place()
    }
    func remove(_ tab: DrawerTab, restore: Bool = true) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        tabs.removeAll { $0 === tab }
        if restore && covered, let window = tab.window { deferred.add(window) }
        tab.detach(restore: restore, visible: !covered)
        observers()
        place()
    }
    func stop() {
        let old = tabs
        tabs = []
        for tab in old {
            if covered, let window = tab.window { deferred.add(window) }
            tab.detach(restore: true, visible: !covered)
        }
        settle?.invalidate()
        settle = nil
        moving = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        sleeping = false
    }
    @objc private func closed(_ note: Notification) {
        guard let window = note.object as? NSWindow, let tab = tabs.first(where: { $0.window === window }) else {
            return
        }
        remove(tab, restore: false)
    }
    @objc private func moved(_ note: Notification) {
        guard !covered, NSEvent.pressedMouseButtons & 1 != 0,
            let window = note.object as? NSWindow, window.isVisible, !window.inLiveResize,
            note.name == NSWindow.willMoveNotification || window === moving
                || window === NSApp.currentEvent?.window || NSApp.currentEvent?.type == .leftMouseDragged,
            candidates.contains(where: { $0.window === window })
        else { return }
        moving = window
        scheduleSnap()
    }
    private func scheduleSnap() {
        settle?.invalidate()
        let t = Timer(timeInterval: 0.12, target: self, selector: #selector(snap), userInfo: nil, repeats: false)
        settle = t
        RunLoop.main.add(t, forMode: .common)
    }
    @objc private func snap() {
        settle = nil
        guard automatic, !covered, let window = moving, let screen = window.screen,
            let item = candidates.first(where: { $0.window === window })
        else { return }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            scheduleSnap()
            return
        }
        moving = nil
        let area = screen.visibleFrame
        if window.frame.minX <= area.minX + 5 {
            park(item, side: .left)
        } else if window.frame.maxX >= area.maxX - 5 {
            park(item, side: .right)
        }
    }
    @objc private func displays() {
        for tab in tabs {
            tab.fold()
            if !NSScreen.screens.contains(tab.screen), let primary = NSScreen.main { tab.screen = primary }
        }
        place()
    }
    private func place() {
        for tab in tabs {
            let group = tabs.filter { $0.screen == tab.screen && $0.side == tab.side }
            let i = group.firstIndex(where: { $0 === tab }) ?? 0
            let area = tab.screen.visibleFrame
            let height = min(66, max(28, floor((area.height - 16) / CGFloat(group.count)) - 5))
            let y = area.midY + ((CGFloat(group.count) - 1) / 2 - CGFloat(i)) * (height + 5) - height / 2
            tab.panel.setFrame(
                NSRect(
                    x: tab.side == .left ? area.minX : area.maxX - 26,
                    y: y.rounded(), width: 26, height: height), display: true)
            if !covered { tab.panel.orderFrontRegardless() }
        }
    }
}

@MainActor final class DrawerTab: NSObject, Identifiable {
    let id = UUID()
    let title: String
    let side: EdgeDrawer.Side
    var screen: NSScreen
    let panel: NSPanel
    let badge: DrawerBadge
    private weak var owner: EdgeDrawer?
    private(set) weak var window: NSWindow?
    private weak var session: LiveSession?
    private let original: NSRect
    private var tracking: NSTrackingArea?
    private var timer: Timer?
    private(set) var latched = false
    var shouldResume = false
    init(
        _ drawer: EdgeDrawer, candidate: EdgeDrawer.Candidate, session: LiveSession?, side: EdgeDrawer.Side,
        screen: NSScreen
    ) {
        self.owner = drawer
        self.window = candidate.window
        self.original = candidate.window.frame
        self.title = candidate.title
        self.session = session
        self.side = side
        self.screen = screen
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 26, height: 66), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        badge = DrawerBadge(frame: NSRect(x: 0, y: 0, width: 26, height: 66))
        super.init()
        panel.title = "抽屉 · " + title
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hasShadow = false
        badge.tab = self
        badge.icon = candidate.symbol
        badge.setAccessibilityLabel(title + "，单击固定，右键移出抽屉")
        badge.toolTip = title + " · 单击展开或收起，右键移出"
        panel.contentView = badge
        if let view = candidate.window.contentView {
            let area = NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self,
                userInfo: nil)
            tracking = area
            view.addTrackingArea(area)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(selected),
            name: NSWindow.didBecomeKeyNotification, object: candidate.window)
    }
    @objc private func selected() {
        guard window?.isVisible == true, owner?.covered == false else { return }
        latch(true)
    }
    private func latch(_ flag: Bool) {
        latched = flag
        badge.needsDisplay = true
        timer?.invalidate()
        timer = nil
    }
    func fold() {
        latch(false)
        if let session, !session.paused {
            session.pause()
            shouldResume = true
        }
        window?.orderOut(nil)
    }
    func unfold(fixed: Bool) {
        guard let owner, !owner.covered, let window else { return }
        for other in owner.tabs where other !== self && !other.latched && other.window?.isVisible == true {
            other.fold()
        }
        latch(fixed)
        let area = screen.visibleFrame
        let x = side == .left ? area.minX + 28 : area.maxX - 28 - window.frame.width
        let y = max(area.minY, min(area.maxY - window.frame.height, panel.frame.midY - window.frame.height / 2))
        window.setFrameOrigin(NSPoint(x: max(area.minX, x), y: y))
        window.orderFrontRegardless()
        if shouldResume && session?.paused == true { session?.run() }
        shouldResume = false
    }
    func toggle() { if latched && window?.isVisible == true { fold() } else { unfold(fixed: true) } }
    func remove() { owner?.remove(self) }
    func detach(restore: Bool, visible: Bool) {
        timer?.invalidate()
        timer = nil
        NotificationCenter.default.removeObserver(self)
        if let tracking { window?.contentView?.removeTrackingArea(tracking) }
        tracking = nil
        owner = nil
        badge.tab = nil
        panel.orderOut(nil)
        if let window, restore {
            window.setFrame(window.constrainFrameRect(original, to: screen), display: false)
            guard visible else { return }
            window.orderFrontRegardless()
            if shouldResume && session?.paused == true { session?.run() }
        }
    }
    private func wait(_ delay: TimeInterval, _ action: Selector) {
        timer?.invalidate()
        let next = Timer(timeInterval: delay, target: self, selector: action, userInfo: nil, repeats: false)
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }
    @objc func mouseEntered(with event: NSEvent) {
        timer?.invalidate()
        timer = nil
    }
    @objc func mouseExited(with event: NSEvent) { leave() }
    func enter() {
        timer?.invalidate()
        guard let owner, owner.hover, !owner.covered, !latched, NSEvent.pressedMouseButtons == 0 else { return }
        wait(owner.delay, #selector(peek))
    }
    func leave() {
        timer?.invalidate()
        if !latched { wait(0.34, #selector(tuck)) }
    }
    @objc private func peek() {
        guard owner?.hover == true, owner?.covered == false, panel.frame.contains(NSEvent.mouseLocation),
            NSEvent.pressedMouseButtons == 0, !latched
        else { return }
        unfold(fixed: false)
        wait(0.55, #selector(tuck))
    }
    @objc private func tuck() {
        guard !latched, let window, window.isVisible, window.attachedSheet == nil else { return }
        let p = NSEvent.mouseLocation
        if !window.frame.contains(p) && !panel.frame.contains(p) && NSEvent.pressedMouseButtons == 0 { fold() }
    }
}

@MainActor final class DrawerBadge: NSView {
    weak var tab: DrawerTab?
    var icon = "rectangle"
    var phase: DutyPhase? { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self,
            userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { tab?.enter() }
    override func mouseExited(with event: NSEvent) { tab?.leave() }
    override func mouseDown(with event: NSEvent) { tab?.toggle() }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(CommandItem("移出抽屉") { [weak tab] in tab?.remove() })
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    override func draw(_ dirty: NSRect) {
        let fill: NSColor =
            phase == .failed
            ? .systemRed
            : phase == .waiting ? .systemOrange : tab?.latched == true ? .accent : NSColor(0x182E2C, 0.86)
        box(bounds.insetBy(dx: 1, dy: 0), 11, fill, border: NSColor.white.withAlphaComponent(0.45))
        symbol(icon, bounds, 14, .white, .medium)
    }
}

private struct DrawerPanel: View {
    @ObservedObject var drawer: EdgeDrawer
    @ShotState private var epoch = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("边缘抽屉", "sidebar.right", "悬停看一眼，单击标签保持展开，再点收起。右键可移出。")
            HStack {
                Toggle("推到左右边缘自动收起", isOn: $drawer.automatic)
                Spacer()
                Toggle("悬停展开", isOn: $drawer.hover)
                Picker("", selection: $drawer.delay) {
                    Text("0.15 秒").tag(0.15)
                    Text("0.28 秒").tag(0.28)
                    Text("0.5 秒").tag(0.5)
                    Text("0.8 秒").tag(0.8)
                }.labelsHidden().frame(width: 93).disabled(!drawer.hover)
            }.sheetCard()
            HStack {
                Text("当前窗口 · 已停靠 \(drawer.tabs.count) / 8").font(.headline)
                Spacer()
                Button("刷新列表") { epoch += 1 }
            }
            ScrollView {
                VStack {
                    ForEach(drawer.tabs) { tab in
                        HStack {
                            Label(tab.title, systemImage: tab.badge.icon).lineLimit(1)
                            Spacer()
                            Button(tab.side.rawValue + "侧 · 展开") { tab.unfold(fixed: true) }
                            Button("移出") { tab.remove() }
                        }.sheetCard()
                    }
                    ForEach(drawer.candidates) { row in
                        HStack {
                            Label(row.title, systemImage: row.symbol).lineLimit(1)
                            Spacer()
                            Button("停靠左侧") { drawer.park(row, side: .left) }
                            Button("右侧") { drawer.park(row, side: .right) }
                        }.sheetCard().disabled(drawer.tabs.count >= 8 || drawer.covered)
                    }
                    if drawer.tabs.isEmpty && drawer.candidates.isEmpty {
                        ContentUnavailableView(
                            "还没有能收起的窗口", systemImage: "macwindow",
                            description: Text("打开便签、翻译、截图或小青值班，再刷新列表。"))
                    }
                }.id(epoch)
            }
            Text("仅限 Life Partner 自己的窗口。收起后暂停动态贴图，画面监测继续运行。")
                .font(.caption).foregroundStyle(Color.lpMuted)
        }.padding(17)
    }
}
