import AppKit
import BuddyCore
import SwiftUI

@MainActor final class ToolRing: NSObject, ObservableObject {
    private static let key = "tools.wheel.v1"
    private unowned let app: AppDelegate
    private var work: Workbench { app.workbench }
    @Published private(set) var layout: RingLayout
    @Published var settingsTab = 0
    private(set) var panel: NSPanel?
    private var canvas: RingCanvas?
    private var reveal: Timer?
    private var tracking: Timer?
    private var mouse: Any?
    private var local: Any?
    private var start: NSPoint?
    private enum Hold { case summon, pet, side, drop, magicKey }
    private(set) var magicMode = false
    private var magicDown: TimeInterval = 0
    private var dropKind: DropKind?
    private var shown = [String]()
    private var timerDuration: Int?
    private var timerScrollAt = -Double.infinity
    private var exitTimer: Timer?
    let sideButton = SideButton()
    @Published private(set) var overrides: RingOverrides
    private var held: Hold?
    private var center: NSPoint = .zero
    private var sleepDeadline: TimeInterval = 0
    private var targetPID: pid_t?
    private var safe: Bool {
        app.modules.allows(magicMode ? .windowMagic : .wheel) && !app.deskGuard.active && !app.pet.capturing
            && NSApp.modalWindow == nil
    }
    var petHoldEnabled: Bool { layout.petHold && app.modules.allows(.wheel) }
    #if DEBUG || LIFEPARTNER_PROFILE
        var isIdle: Bool {
            held == nil && start == nil && targetPID == nil && panel == nil && canvas == nil
                && reveal == nil && tracking == nil && local == nil && mouse == nil
                && exitTimer == nil && dropKind == nil && timerDuration == nil && shown.isEmpty && !magicMode
        }
    #endif
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        let saved = defaults?.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(RingLayout.self, from: $0)
        }
        layout = saved.flatMap { $0.valid ? $0 : nil } ?? RingLayout()
        let extra = defaults?.data(forKey: "tools.wheel.rules").flatMap {
            try? JSONDecoder().decode(RingOverrides.self, from: $0)
        }
        overrides = extra.flatMap { $0.valid ? $0 : nil } ?? RingOverrides()
        super.init()
    }
    func connect() {
        app.modules.register(
            .mouseWheel,
            state: { [weak self] in
                self?.sideButton.listening == true ? "侧键监听中" : nil
            }, change: { [weak self] _ in self?.updateSideButton() })
        app.modules.register(.dropWheel, change: { [weak self] _ in self?.app.pet.updateHint() })
        app.toolbox.onSummonDown = { [weak self] in self?.press() ?? false }
        app.toolbox.onSummonUp = { [weak self] in self?.release() }
        app.toolbox.onMagicUp = { [weak self] in self?.endMagicKey() }
        app.modules.register(
            .wheel, state: { [weak self] in self?.panel == nil ? nil : "使用中" },
            change: { [weak self] on in
                if !on { self?.cancel() }
                self?.app.pet.updateHint()
            })
    }
    func modify(_ change: (inout RingOverrides) -> Void) {
        var copy = overrides
        change(&copy)
        guard copy.valid else { return }
        let switched = overrides.button != copy.button
        cancel()
        overrides = copy
        work.defaults?.set(try? JSONEncoder().encode(copy), forKey: "tools.wheel.rules")
        if switched { updateSideButton() }
    }
    func updateSideButton() {
        sideButton.stop()
        if work.defaults != nil, app.modules.allows(.mouseWheel) {
            sideButton.start(button: overrides.button, ring: self)
        }
        objectWillChange.send()
    }
    var sidePending: Bool { held == .side && reveal != nil }
    func beginSide(at p: NSPoint) -> Bool {
        guard safe, app.modules.allows(.mouseWheel), held == nil, panel == nil else { return false }
        begin(.side, at: p)
        return true
    }
    func cancelSide() { if held == .side { cancel() } }
    func releaseSide(at point: NSPoint) {
        guard held == .side, let panel else { return }
        let index = chosen(point)
        // The tap must return promptly. A different hold must never receive this release.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel, self.held == .side else { return }
            self.finish(index)
        }
    }

    var showingDrop: Bool { held == .drop && panel != nil }
    func beginDrop(_ kind: DropKind, at point: NSPoint) {
        guard safe, !app.pet.temporarilyHidden, app.modules.allows(.dropWheel), !showingDrop else { return }
        begin(.drop, at: point)
        dropKind = kind
    }
    func withdrawPendingDrop() { if held == .drop && reveal != nil { cancel() } }
    func endDrop() { if held == .drop { cancel() } }
    func exitDropSurface() {
        guard showingDrop else { return }
        canvas?.selection = nil
        exitTimer?.invalidate()
        let timer = Timer(
            timeInterval: 0.22, target: self, selector: #selector(cancel), userInfo: nil, repeats: false)
        exitTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func dragSelection(at point: NSPoint, board: NSPasteboard, release: Bool) -> Bool {
        guard showingDrop, let dropKind else { return false }
        exitTimer?.invalidate()
        exitTimer = nil
        let index = chosen(point)
        canvas?.selection = index
        guard safe, let index, shown.indices.contains(index), shown[index] != "none" else {
            if release { cancel() }
            return false
        }
        guard release else { return true }
        let actions = dropKind.visibleActions(in: app.modules)
        guard actions.indices.contains(index), actions[index].rawValue == shown[index] else {
            cancel()
            return false
        }
        let action = actions[index]
        cancel()
        let success = work.handleDrop(action, board: board)
        if success { app.pet.view?.react("receive") }
        return success
    }

    private func watchFocus() {
        for name in [
            NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.didActivateApplicationNotification,
        ] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(cancel), name: name, object: nil)
        }
    }
    func update(_ value: RingLayout) {
        guard value.valid else { return }
        cancel()
        let hintChanged = layout.petHold != value.petHold
        layout = value
        if hintChanged { app.pet.updateHint() }
        work.defaults?.set(try? JSONEncoder().encode(value), forKey: Self.key)
    }
    var choices: [(String, String, String)] {
        let special = [
            ("none", "留空", "minus"), ("mediaMute", "静音", "speaker.slash"), ("mediaPlay", "播放暂停", "playpause"),
            ("quick", "快速记录", "plus"), ("stats", "查看统计", "chart.bar.fill"),
            ("tools", "工具箱", "wrench.and.screwdriver"),
        ]
        return special + app.toolbox.activeItems.filter { $0.id != "wheel" }.map { ($0.id, $0.title, $0.symbol) }
    }
    private func press() -> Bool {
        if held != nil { return true }
        guard layout.hold, safe else { return false }
        begin(.summon, at: NSEvent.mouseLocation)
        return true
    }
    func pressPet(at point: NSPoint, option: Bool = false) {
        guard !app.pet.temporarilyHidden, !app.deskGuard.active, !app.pet.capturing, NSApp.modalWindow == nil
        else { return }
        let magic = app.modules.allows(.windowMagic) && (option != work.magic.layout.preferMagic)
        guard magic || petHoldEnabled else { return }
        begin(.pet, at: point, magic: magic)
    }
    // A short click or an early drag belongs to the pet. Only a revealed wheel owns the release.
    func withdrawPetPress() {
        guard held == .pet else { return }
        held = nil
        cancel()
    }
    func selectFromPet(at point: NSPoint, release: Bool) -> Bool {
        guard held == .pet, panel != nil else { return false }
        let index = chosen(point)
        if release {
            finish(index)
        } else {
            canvas?.selection = index
        }
        return true
    }
    private func begin(_ source: Hold, at point: NSPoint, magic: Bool = false) {
        cancel()
        magicMode = magic
        held = source
        watchFocus()
        start = point
        targetPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let t = Timer(
            timeInterval: Double(layout.delay) / 1000, target: self, selector: #selector(revealHold),
            userInfo: nil, repeats: false)
        reveal = t
        RunLoop.main.add(t, forMode: .common)
    }
    @objc private func revealHold() {
        reveal = nil
        guard held != nil, safe, let start, targetPID == NSWorkspace.shared.frontmostApplication?.processIdentifier
        else {
            cancel()
            return
        }
        if held == .side { sideButton.revealed() }
        open(at: start)
    }
    private func release() {
        guard held == .summon else { return }
        if reveal != nil {
            cancel()
            if safe { app.toolbox.run("summon") }
            return
        }
        let index = chosen(NSEvent.mouseLocation)
        finish(index)
    }
    func toggle() {
        if panel != nil || held != nil {
            cancel()
            return
        }
        guard safe else { return }
        open(at: NSEvent.mouseLocation)
    }
    func toggleMagic(preview: Bool = false) {
        if magicMode {
            cancel()
            return
        }
        cancel()
        magicMode = true
        guard safe else {
            cancel()
            return
        }
        targetPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if app.toolbox.pressedTool == "windowMagic" {
            held = .magicKey
            magicDown = ProcessInfo.processInfo.systemUptime
            watchFocus()
        }
        open(at: NSEvent.mouseLocation, magicPreview: preview)
    }
    private func endMagicKey() {
        guard held == .magicKey, magicMode else { return }
        if ProcessInfo.processInfo.systemUptime - magicDown < 0.25 {
            held = nil
        } else {
            finish(chosen(NSEvent.mouseLocation))
        }
    }
    func preview(_ bundle: String) {
        guard safe else { return }
        cancel()
        open(at: NSEvent.mouseLocation, preview: bundle)
    }
    private func open(at point: NSPoint, preview: String? = nil, magicPreview: Bool = false) {
        if magicMode, !work.magic.start(preview: magicPreview) {
            cancel()
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else {
            cancel()
            return
        }
        let frame = screen.visibleFrame
        let side = RingCanvas.side
        func clamp(_ x: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(hi, x)) }
        center = NSPoint(
            x: clamp(point.x, frame.minX + side / 2, frame.maxX - side / 2),
            y: clamp(point.y, frame.minY + side / 2, frame.maxY - side / 2))
        start = point
        if held == nil { watchFocus() }
        let win = NSPanel(
            contentRect: NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.animationBehavior = .none
        win.hidesOnDeactivate = false
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        win.isOpaque = false
        win.backgroundColor = .clear
        // AppKit keeps sending the current drag to the original pet window.
        win.ignoresMouseEvents = held == .pet
        win.hasShadow = true
        win.level = .popUpMenu
        win.title = magicMode ? "小青窗口魔法" : "小青快捷轮盘"
        let actions: [(String, String, String)]
        if magicMode {
            actions = work.magic.layout.slots.map { ("layout." + $0.rawValue, $0.title, $0.symbol) }
        } else if let dropKind {
            actions = dropKind.visibleActions(in: app.modules).map { $0.slot(app.modules) }
        } else {
            let items = choices
            let bundle =
                app.modules.allows(.appWheel)
                ? (preview ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier) : nil
            let slots = overrides.resolve(layout, bundle: bundle)
            actions = slots.map { id in items.first(where: { $0.0 == id }) ?? ("none", "已停用", "minus") }
        }
        shown = actions.map { $0.0 }
        let view = RingCanvas(actions, pet: app.pet.view, targetLabel: magicMode ? work.magic.targetLabel : "")
        view.complete = { [weak self] i in self?.finish(i) }
        view.changed = { [weak self] index in self?.updateTimerSelection(index) }
        let surface = view.glassSurface()
        if held == .drop {
            let receiver = RingDropSurface(frame: view.bounds)
            receiver.ring = self
            receiver.registerForDraggedTypes(Backpack.types)
            surface.addSubview(receiver)
        }
        win.contentView = surface
        panel = win
        canvas = view
        win.orderFrontRegardless()
        win.invalidateShadow()
        sleepDeadline = ProcessInfo.processInfo.systemUptime + 15
        // Pet drags push their own positions. Only keyboard / click mode needs polling.
        let drivenByPet = held == .pet || held == .drop
        let timer = Timer(
            timeInterval: drivenByPet ? 15 : 1.0 / 30, target: self,
            selector: drivenByPet ? #selector(cancel) : #selector(track), userInfo: nil, repeats: !drivenByPet)
        tracking = timer
        RunLoop.main.add(timer, forMode: .common)
        mouse = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.cancel()
        }
        var events: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown]
        if shown.contains("countdown") { events.insert(.scrollWheel) }
        local = NSEvent.addLocalMonitorForEvents(matching: events) {
            [weak self] event in
            guard let self else { return event }
            if event.type == .scrollWheel { return self.scroll(event) ? nil : event }
            if event.type == .keyDown && event.keyCode == 53 {
                self.cancel()
                return nil
            }
            if event.type == .rightMouseDown && self.held == .pet {
                self.cancel()
                return nil
            }
            if event.type != .keyDown && event.window !== self.panel { self.cancel() }
            return event
        }
    }
    private func updateTimerSelection(_ index: Int?) {
        guard let index, shown.indices.contains(index), shown[index] == "countdown", !work.countdown.running else {
            if held == .pet { panel?.ignoresMouseEvents = true }
            canvas?.timerLabel = nil
            timerDuration = nil
            return
        }
        // Mouse drags stay captured by the pet, but wheel deltas must not also scroll the underlying app.
        if held == .pet { panel?.ignoresMouseEvents = false }
        timerScrollAt = -Double.infinity
        timerDuration = work.countdown.minutes
        updateTimerLabel()
    }
    private func updateTimerLabel() {
        guard let timerDuration else { return }
        canvas?.timerLabel = ["\(timerDuration) 分钟", work.countdown.wheelTitle]
    }
    private func scroll(_ event: NSEvent) -> Bool {
        guard let current = timerDuration else { return false }
        guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0,
            event.timestamp - timerScrollAt > (event.hasPreciseScrollingDeltas ? 0.16 : 0.04)
        else { return true }
        timerScrollAt = event.timestamp
        let more = (event.scrollingDeltaY > 0) != event.isDirectionInvertedFromDevice
        timerDuration =
            (more ? Countdown.durations.first { $0 > current } : Countdown.durations.last { $0 < current })
            ?? current
        updateTimerLabel()
        return true
    }
    private func chosen(_ p: NSPoint) -> Int? {
        if let start, hypot(p.x - start.x, p.y - start.y) < 9 { return nil }
        return RingLayout.index(
            x: p.x - center.x, y: p.y - center.y, insideWheel: held != .summon && held != .magicKey,
            sectors: shown.count)
    }
    @objc private func track() {
        guard safe, ProcessInfo.processInfo.systemUptime < sleepDeadline else {
            cancel()
            return
        }
        canvas?.selection = chosen(NSEvent.mouseLocation)
    }
    @objc func cancel() {
        if magicMode { work.magic.cancelSelection() }
        magicMode = false
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        let interruptedPet = held == .pet
        held = nil
        if interruptedPet { app.pet.view?.interruptPress() }
        start = nil
        targetPID = nil
        shown.removeAll()
        timerDuration = nil
        dropKind = nil
        exitTimer?.invalidate()
        exitTimer = nil
        reveal?.invalidate()
        reveal = nil
        tracking?.invalidate()
        tracking = nil
        if let mouse {
            NSEvent.removeMonitor(mouse)
            self.mouse = nil
        }
        if let local {
            NSEvent.removeMonitor(local)
            self.local = nil
        }
        panel?.orderOut(nil)
        panel = nil
        canvas = nil
    }
    func finish(_ i: Int?) {
        guard panel != nil else {
            cancel()
            return
        }
        let pid = targetPID
        let ids = shown
        if magicMode {
            if safe, let i, ids.indices.contains(i),
                pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
            {
                work.magic.commit(i)
            }
            cancel()
            return
        }
        let duration = i == canvas?.selection ? timerDuration : nil
        cancel()
        guard safe, let i, ids.indices.contains(i),
            pid == nil || pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { return }
        let id = ids[i]
        switch id {
        case "none": return
        case "mediaMute", "mediaPlay":
            if work.defaults != nil && !RemoteEvents.send(id == "mediaMute" ? .mute : .toggle) {
                app.pet.handFeedback("请允许辅助功能以控制媒体", heading: "快捷轮盘")
            }
        case "countdown": work.countdown.launch(duration)
        case "quick": app.toggleMenu()
        case "stats": app.openStatistics()
        case "tools": app.openToolbox()
        default:
            if app.toolbox.allowed(id) {
                app.toolbox.run(id)
            } else {
                app.pet.handFeedback("这个模块已停用", heading: "快捷轮盘")
            }
        }
    }
    func showVolumeSettings() {
        guard app.modules.allows(.pet) else { return }
        work.windows.present("volumeOptions", "桌宠音量旋钮", 405, 188) {
            VStack(alignment: .leading, spacing: 14) {
                DeskTitle("桌宠音量旋钮", "speaker.wave.2", "只接收桌宠上的滚动，忽略触控板惯性。")
                VolumeOptions(ring: self, manager: app.modules).sheetCard()
            }.padding(16)
        }
    }
    func showSettings(gestures: Bool = false) {
        guard app.modules.allows(.wheel) else { return }
        settingsTab = gestures ? 1 : 0
        work.windows.present("wheelSettings", "小青快捷轮盘", 546, 524) {
            RingSettings(ring: self, manager: app.modules)
        }
    }
}

private struct VolumeOptions: View {
    @ObservedObject var ring: ToolRing
    @ObservedObject var manager: ModuleManager
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ModuleToggle(manager, .volume, "在桌宠上滚动调系统音量")
            HStack {
                Stepper(
                    "每次 \(ring.overrides.volumeStep) 格",
                    value: Binding(
                        get: { ring.overrides.volumeStep },
                        set: { v in ring.modify { $0.volumeStep = v } }), in: 1...4)
                Spacer()
                Toggle(
                    "反向",
                    isOn: Binding(get: { ring.overrides.reverse }, set: { v in ring.modify { $0.reverse = v } }))
            }.disabled(!manager.allows(.volume))
        }
    }
}

private struct RingSettings: View {
    @ObservedObject var ring: ToolRing
    @ObservedObject var manager: ModuleManager
    @ShotState private var editing: Int?
    @ShotState private var query = ""
    @ShotState private var bundle = ""
    private var rule: RingOverrides.Rule? { ring.overrides.rules[bundle] }
    private var current: [String] { ring.overrides.resolve(ring.layout, bundle: bundle) }
    private func change(_ index: Int, _ id: String?) {
        if rule != nil {
            ring.modify { $0.rules[bundle]?.tools[index] = id }
        } else if let id {
            var layout = ring.layout
            layout.slots[index] = id
            ring.update(layout)
        }
        editing = nil
    }
    private var applications: some View {
        HStack {
            Picker("布局", selection: $bundle) {
                Text("通用 · 所有应用").tag("")
                ForEach(ring.overrides.rules.keys.sorted(), id: \.self) { key in
                    Text(ring.overrides.rules[key]?.name ?? key).tag(key)
                }
            }
            AppPicker { id, name in
                ring.modify { if $0.rules[id] == nil { $0.rules[id] = .init(name: name) } }
                bundle = id
            }.disabled(ring.overrides.rules.count >= 64)
            if rule != nil {
                Button("移除") {
                    ring.modify { $0.rules[bundle] = nil }
                    bundle = ""
                }.help("移除此应用的轮盘布局，保留通用设置")
            }
        }
    }
    private var gestures: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ModuleToggle(manager, .dropWheel, "拖到桌宠上停留，展开素材轮盘")
                Text("直接松开暂存。停留后，图片可以打码、压缩，文字可以翻译或补记，文件可以复制路径。滑回中心松开取消。")
                    .font(.callout).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
                Divider()
                HStack {
                    ModuleToggle(manager, .mouseWheel, "长按鼠标按键唤出")
                    Spacer()
                    Picker(
                        "",
                        selection: Binding(
                            get: { ring.overrides.button }, set: { v in ring.modify { $0.button = v } })
                    ) {
                        Text("滚轮中键").tag(2)
                        Text("侧键 1").tag(3)
                        Text("侧键 2").tag(4)
                    }.labelsHidden().frame(width: 135)
                }
                if manager.allows(.mouseWheel) && !ring.sideButton.listening {
                    Button("允许辅助功能并重试") {
                        if AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) {
                            ring.updateSideButton()
                        }
                    }
                }
                Text("与桌宠长按共用等待时间。短按保留原点击，长按占用这个键。若鼠标驱动已改键，请换另一个。")
                    .font(.callout).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
                Divider()
                VolumeOptions(ring: ring, manager: manager)
            }.sheetCard()
        }
    }
    var key: String { manager.app.toolbox.title("summon") }
    var canHoldKey: Bool { manager.allows(.pet) && manager.app.toolbox.available("summon") }
    var canHoldPet: Bool { manager.allows(.pet) }
    private func setting(_ path: WritableKeyPath<RingLayout, Bool>) -> Binding<Bool> {
        Binding(
            get: { ring.layout[keyPath: path] },
            set: {
                var changed = ring.layout
                changed[keyPath: path] = $0
                ring.update(changed)
            })
    }
    let labels = ["↑ 正上", "↗ 右上", "↘ 右下", "↓ 正下", "↙ 左下", "↖ 左上"]
    var body: some View {
        let choices = ring.choices
        VStack(alignment: .leading, spacing: 13) {
            DeskTitle("小青快捷轮盘", "circle.hexagongrid", "轮盘出现后，移到工具上松开执行，移回中心松开取消。")
            if let editing {
                HStack {
                    Button("返回") { self.editing = nil }
                    Text(labels[editing]).fontWeight(.semibold)
                    TextField("搜索工具或英文名称", text: $query)
                }
                let options = choices.filter {
                    query.isEmpty || $0.0.localizedCaseInsensitiveContains(query)
                        || $0.1.localizedCaseInsensitiveContains(query)
                }
                ScrollView {
                    LazyVStack(spacing: 3) {
                        if rule != nil { Button("跟随通用布局") { change(editing, nil) }.padding(6) }
                        ForEach(options, id: \.0) { option in
                            Button {
                                change(editing, option.0)
                            } label: {
                                HStack {
                                    Image(systemName: option.2).frame(width: 23).foregroundStyle(Color.lpGreen)
                                    Text(option.1)
                                    Spacer()
                                    if option.0 == current[editing] {
                                        Image(systemName: "checkmark").foregroundStyle(Color.lpGreen)
                                    }
                                }.padding(7).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if options.isEmpty { Text("没有匹配的可用工具").foregroundStyle(Color.lpMuted).padding() }
                    }.sheetCard(7)
                }
            } else {
                Picker("", selection: $ring.settingsTab) {
                    Text("六个方向").tag(0)
                    Text("拖放与鼠标").tag(1)
                }.pickerStyle(.segmented).labelsHidden()
                if ring.settingsTab == 1 {
                    gestures
                } else {
                    HStack {
                        Toggle("鼠标左键长按桌宠打开轮盘", isOn: setting(\.petHold))
                        Spacer()
                        Text(canHoldPet ? "直接拖动可移动桌宠" : "请先开启桌宠模块")
                            .font(.caption).foregroundStyle(Color.lpMuted)
                    }.disabled(!canHoldPet)
                    Toggle(
                        canHoldKey ? "短按 \(key) 召唤桌宠，长按打开轮盘" : "在「召唤桌宠」设置可用快捷键后支持长按",
                        isOn: setting(\.hold)
                    ).disabled(!canHoldKey)
                    HStack {
                        Text("长按时间")
                        Slider(
                            value: Binding(
                                get: { Double(ring.layout.delay) },
                                set: {
                                    var c = ring.layout
                                    c.delay = Int($0)
                                    ring.update(c)
                                }), in: 200...900, step: 50)
                        Text(String(format: "%.2f 秒", Double(ring.layout.delay) / 1000)).monospacedDigit()
                    }
                    if manager.allows(.appWheel) { applications }
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(0..<6, id: \.self) { i in
                                let item =
                                    choices.first(where: { $0.0 == current[i] }) ?? ("none", "已停用", "minus")
                                Button {
                                    query = ""
                                    editing = i
                                } label: {
                                    HStack {
                                        Text(labels[i]).frame(width: 80, alignment: .leading)
                                        Image(systemName: item.2).frame(width: 22).foregroundStyle(Color.lpGreen)
                                        Text(item.1).fontWeight(.medium)
                                        Spacer()
                                        if let rule {
                                            Text(rule.tools[i] == nil ? "跟随通用" : "仅此应用")
                                                .font(.caption).foregroundStyle(Color.lpMuted)
                                        }
                                        Image(systemName: "chevron.right").foregroundStyle(Color.lpMuted)
                                    }.padding(.horizontal, 7).frame(height: 28).contentShape(Rectangle())
                                }.buttonStyle(.plain).help("更换工具")
                            }
                        }.sheetCard()
                    }
                    HStack {
                        if rule != nil {
                            Button("全部跟随通用") { ring.modify { $0.rules[bundle]?.tools = [:] } }
                        } else {
                            Button("恢复默认") { ring.update(RingLayout()) }
                        }
                        Spacer()
                        Button("试试轮盘") { ring.preview(bundle) }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }.padding(18)
    }
}
