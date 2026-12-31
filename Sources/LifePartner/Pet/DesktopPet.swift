import AppKit
import BuddyCore
import UniformTypeIdentifiers

struct PetSettings: Codable, Equatable {
    var enabled = true
    var character = "qing"
    var height = 148
    var floating = true
    var animate = true
    var single = "hello"
    var double = "area"
    var water = true
    var goal = true
    var period: Int?
    var origin: NSPoint?
}

@MainActor
final class DesktopPet: NSObject {
    private static let key = "desktopPet.v1"
    static var resources: URL {
        #if DEBUG
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Pets")
            if Bundle.main.bundleIdentifier == nil { return source }
        #endif
        return Bundle.main.resourceURL!.appendingPathComponent("Pets")
    }
    static let builtins: [(id: String, name: String, art: Buddy)] = [
        ("ember", "小烟卷", .sprout), ("qing", "小青（内置）", .sprout), ("sprout", "小绿芽", .sprout), ("duck", "小黄鸭", .duck),
        ("drop", "小水滴", .drop), ("pig", "存钱猪", .pig),
    ]
    unowned let app: AppDelegate
    private let defaults: UserDefaults?
    let library: URL?
    private(set) var settings: PetSettings
    private(set) var panel: NSPanel?
    private(set) var view: PetView?
    private(set) var capturing = false
    private var guarding = false
    private(set) var temporarilyHidden = false
    private var trip: (start: NSPoint, end: NSPoint, time: TimeInterval, duration: TimeInterval)?
    private var walking: Timer?
    let greeting = FloatingNotice()
    let watcher = FloatingNotice()
    let assignment = FloatingNotice()
    let quota = FloatingNotice()
    let delivery = FloatingNotice()
    let checkpoint = FloatingNotice()
    let guest = FloatingNotice()
    let companion = FloatingNotice()
    private var water: FloatingNotice { app.reminders.notice }
    private var goal: FloatingNotice { app.smokingGoal.notice }
    private var notices: [FloatingNotice] {
        [water, goal, watcher, assignment, quota, delivery, checkpoint, guest, companion, greeting]
    }

    init(_ app: AppDelegate, defaults: UserDefaults?, library: URL?) {
        self.app = app
        self.defaults = defaults
        self.library = library
        settings =
            defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(PetSettings.self, from: $0) }
            ?? PetSettings()
        if defaults == nil { settings.enabled = false }
        super.init()
        for notice in notices {
            notice.changed = { [weak self] in self?.arrange() }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(adjust), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(visibility),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        apply(settings)
    }

    private func save() {
        defaults?.set(try? JSONEncoder().encode(settings), forKey: Self.key)
    }
    private func load(_ id: String) throws -> PetPack? {
        if id == "ember" || id == "qing" {
            return try PetPack(
                url: Self.resources.appendingPathComponent(
                    id == "qing" ? "LittleQing" : "Ember", isDirectory: true))
        }
        if Self.builtins.contains(where: { $0.id == id }) { return nil }
        guard let library, UUID(uuidString: id)?.uuidString == id else { throw PetError("找不到这个角色。") }
        return try PetPack(url: library.appendingPathComponent(id, isDirectory: true))
    }

    func apply(_ value: PetSettings) {
        cancelWalk()
        let previous = settings
        settings = value
        if !(60...256).contains(settings.height) { settings.height = 148 }
        if let period = settings.period, !(5...86400).contains(period) { settings.period = nil }
        if !settings.enabled || !app.modules.allows(.pet) {
            greeting.dismiss()
            view?.stop()
            if let panel {
                NotificationCenter.default.removeObserver(
                    self, name: NSWindow.didChangeOcclusionStateNotification, object: panel)
            }
            panel?.orderOut(nil)
            panel = nil
            view = nil
        } else {
            if view == nil || previous.character != settings.character {
                let pack: PetPack?
                do { pack = try load(settings.character) } catch {
                    if view != nil {
                        settings = previous
                        NSApp.presentError(error)
                        return
                    }
                    settings.character = "sprout"
                    pack = nil
                    NSLog("桌宠读取失败，使用小绿芽。")
                }
                let art = Self.builtins.first { $0.id == settings.character }?.art ?? .sprout
                let pet = PetView(pack: pack, buddy: art)
                view?.stop()
                greeting.dismiss()
                view = pet
                pet.ring = app.workbench.ring
                configureVolume()
                pet.pressedDown = { [weak self] in self?.cancelWalk() }
                pet.moved = { [weak self] point, done in self?.move(point, save: done) }
                pet.clicked = { [weak self] clicks in self?.activate(clicks) }
                pet.context = { [weak self] in self?.menu() }
                pet.sleeping = app.workbench.rest.sleeping
                pet.openJob = { [weak self] in self?.app.toolbox.run("duty") }
                app.workbench.duty.refreshPet()
                app.workbench.grouped?.refreshPet()
                if app.modules.allows(.pocket) {
                    pet.registerForDraggedTypes(Backpack.types)
                    pet.bagCount = app.workbench.bag.items.count
                }
                pet.openBag = { [weak self] in self?.app.workbench.openBag() }
                pet.receive = { [weak self] board in
                    guard let self, app.modules.allows(.pocket), !app.deskGuard.active, !capturing else {
                        return false
                    }
                    let bag = app.workbench.bag
                    let success = bag.accept(board)
                    if let hint = bag.message { handFeedback(hint, heading: "桌宠背包") }
                    if success { view?.react("receive") }
                    return success
                }
                if panel == nil {
                    let panel = NSPanel(
                        contentRect: NSRect(x: 0, y: 0, width: 90, height: 120),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                    panel.title = "Life Partner · 桌宠"
                    panel.isReleasedWhenClosed = false
                    panel.hidesOnDeactivate = false
                    panel.collectionBehavior = [
                        .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
                    ]
                    panel.backgroundColor = .clear
                    panel.isOpaque = false
                    panel.hasShadow = true
                    panel.isMovableByWindowBackground = false
                    self.panel = panel
                    NotificationCenter.default.addObserver(
                        self, selector: #selector(visibility), name: NSWindow.didChangeOcclusionStateNotification,
                        object: panel)
                }
                panel?.contentView = pet
            }
            if let panel, let view {
                let info = view.pack?.manifest
                let aspect = CGFloat(info?.frameWidth ?? 1) / CGFloat(info?.frameHeight ?? 1)
                let side = CGFloat(settings.height)
                let height = info == nil ? side * 0.73 : side
                let size = NSSize(
                    width: max(36, round(height * min(1, aspect))), height: max(36, round(height / max(1, aspect)))
                )
                panel.setContentSize(size)
                panel.level =
                    settings.floating
                    ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
                view.cycleSeconds = settings.period
                view.canAnimate = settings.animate
                updateHint()
                if previous.period != settings.period { view.restart() }
                adjust()
                if !capturing && !guarding && !temporarilyHidden { panel.orderFrontRegardless() }
                view.updateAnimation()
            }
        }
        app.workbench?.activity.petEnabled = panel != nil && !temporarilyHidden
        app.workbench?.growth?.attach()
        save()
        arrange()
    }
    func configureVolume() {
        guard app.modules.allows(.volume) else {
            view?.adjustVolume = nil
            return
        }
        view?.adjustVolume = { [weak self] up in
            guard let self, app.modules.allows(.volume), !capturing, !temporarilyHidden, !app.deskGuard.active,
                app.workbench.defaults != nil, app.workbench.ring.panel == nil
            else { return }
            let options = app.workbench.ring.overrides
            for _ in 0..<options.volumeStep {
                if !RemoteEvents.send(up != options.reverse ? .louder : .quieter) {
                    handFeedback("请先允许辅助功能", heading: "音量旋钮")
                    break
                }
            }
        }
    }
    func updateHint() {
        guard let view else { return }
        let name = view.pack?.manifest.name ?? Self.builtins.first { $0.id == settings.character }?.name ?? ""
        let prefer = app.modules.allows(.windowMagic) && app.workbench.magic.layout.preferMagic
        var wheel = app.workbench.ring.petHoldEnabled ? (prefer ? " · ⌥ 长按打开轮盘" : " · 长按打开轮盘") : ""
        if app.modules.allows(.windowMagic) { wheel += prefer ? " · 长按窗口魔法" : " · ⌥ 长按窗口魔法" }
        let hint =
            "单击" + title(settings.single) + " · 双击" + title(settings.double) + wheel
            + (app.modules.allows(.dropWheel) ? " · 拖入停留选动作" : "") + " · 右键设置"
        view.toolTip = hint
        view.setAccessibilityLabel("桌宠 " + name + "，" + hint)
    }
    @objc private func visibility() { view?.updateAnimation() }
    @objc private func adjust() {
        cancelWalk()
        guard let panel, let screen = NSScreen.main else { return }
        let origin =
            settings.origin
            ?? NSPoint(x: screen.visibleFrame.maxX - panel.frame.width - 34, y: screen.visibleFrame.minY + 26)
        move(origin, save: true)
    }
    private func move(_ origin: NSPoint, save persist: Bool) {
        guard let panel, let main = NSScreen.main else { return }
        var rect = NSRect(origin: origin, size: panel.frame.size)
        if persist {
            let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) } ?? main
            let area = screen.visibleFrame.insetBy(dx: 3, dy: 3)
            rect.origin.x = max(area.minX, min(area.maxX - rect.width, rect.minX))
            rect.origin.y = max(area.minY, min(area.maxY - rect.height, rect.minY))
            settings.origin = rect.origin
            save()
        }
        panel.setFrameOrigin(rect.origin)
        arrange()
    }

    func setCapturing(_ active: Bool) {
        capturing = active
        updatePresence()
        if !active { app.workbench.plus.deliverWaitIfReady() }
    }

    func setGuarding(_ active: Bool) {
        guarding = active
        updatePresence()
    }

    func setTemporarilyHidden(_ hidden: Bool) {
        guard hidden != temporarilyHidden else { return }
        temporarilyHidden = hidden
        app.workbench.activity.petEnabled = panel != nil && !hidden
        updatePresence()
        if !hidden { app.workbench.plus.deliverWaitIfReady() }
    }

    private func updatePresence() {
        app.workbench.drawer.visibility()
        app.reminders.setCovered(capturing || guarding || temporarilyHidden)
        if capturing || guarding || temporarilyHidden {
            cancelWalk()
            greeting.dismiss()
            view?.stop()
            panel?.orderOut(nil)
        } else if let panel {
            panel.orderFrontRegardless()
            // stop() released the ornament while the pet was hidden. The clock
            // or even the day may have changed during a long guard session.
            app.workbench?.growth?.refresh()
            view?.updateAnimation()
        }
        arrange()
    }

    func guardArt() -> PetView {
        let pack = view?.pack ?? (try? load(settings.character))
        let art = Self.builtins.first { $0.id == settings.character }?.art ?? .sprout
        let illustration = PetView(pack: pack, buddy: art)
        illustration.canAnimate = false
        illustration.reminding = true
        return illustration
    }

    func summon(at point: NSPoint) {
        guard app.modules.allows(.pet) else { return }
        guard !capturing, !temporarilyHidden,
            let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main
        else { return }
        if !settings.enabled {
            var restored = settings
            restored.enabled = true
            apply(restored)
        }
        guard let panel else { return }
        cancelWalk()
        if !settings.floating {
            panel.level = .floating
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(lower), object: nil)
            perform(#selector(lower), with: nil, afterDelay: 12)
        }
        panel.orderFrontRegardless()
        let area = screen.visibleFrame.insetBy(dx: 3, dy: 3)
        let size = panel.frame.size
        let sideX = point.x + size.width + 8 <= area.maxX ? point.x + 8 : point.x - size.width - 8
        let target = NSPoint(
            x: max(area.minX, min(area.maxX - size.width, sideX)),
            y: max(area.minY, min(area.maxY - size.height, point.y - size.height / 2)))
        let origin = panel.frame.origin
        let distance = hypot(target.x - origin.x, target.y - origin.y)
        guard distance > 10, settings.animate, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            move(target, save: true)
            return
        }
        trip = (origin, target, ProcessInfo.processInfo.systemUptime, min(0.72, max(0.26, distance / 2000)))
        let timer = Timer(
            timeInterval: 1 / 45.0, target: self, selector: #selector(stepTowardPointer), userInfo: nil,
            repeats: true)
        walking = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func lower() {
        if !settings.floating {
            panel?.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        }
    }
    private func cancelWalk() {
        walking?.invalidate()
        walking = nil
        trip = nil
    }
    @objc private func stepTowardPointer() {
        guard let trip else {
            cancelWalk()
            return
        }
        let t = min(1, (ProcessInfo.processInfo.systemUptime - trip.time) / trip.duration)
        if t >= 1 {
            cancelWalk()
            move(trip.end, save: true)
            view?.react()
            return
        }
        let k = t * t * (3 - 2 * t)
        let lift = abs(sin(t * .pi * 4)) * 7
        move(
            NSPoint(
                x: trip.start.x + (trip.end.x - trip.start.x) * k,
                y: trip.start.y + (trip.end.y - trip.start.y) * k + lift), save: false)
    }
    private func arrange() {
        let attached = [
            (water, settings.water), (goal, settings.goal), (watcher, true), (assignment, true), (delivery, true),
            (checkpoint, true), (guest, true), (companion, true), (quota, true), (greeting, true),
        ]
        let stack = attached.filter { $0.0.panel != nil && $0.1 && panel != nil }
        let height = stack.reduce(CGFloat.zero) { $0 + ($1.0.body?.frame.height ?? 0) + 15 }
        let above = (panel?.screen?.visibleFrame.maxY ?? 0) - (panel?.frame.maxY ?? 0) >= height
        var gap: CGFloat = 0
        for (notice, near) in attached where notice.panel != nil {
            let anchor = near ? panel : nil
            notice.place(near: anchor, above: above, gap: gap, hidden: capturing || guarding || temporarilyHidden)
            if anchor != nil { gap += (notice.body?.frame.height ?? 0) + 15 }
        }
        let alerting = stack.contains { $0.0 !== greeting }
        if view?.reminding != alerting { view?.reminding = alerting }
    }
    func watchAlert(_ message: String, image: CGImage?) {
        guard !guarding else { return }
        if app.workbench.rest.deferMessage(message, watch: !temporarilyHidden, image: image) { return }
        if settings.enabled && !capturing { summon(at: NSEvent.mouseLocation) }
        watcher.present(
            WatchNotice(message, image: image, close: { [weak self] in self?.watcher.dismiss() }), duration: 24)
    }

    func handFeedback(_ message: String, heading: String = "手势遥控") {
        guard !guarding, !capturing, water.panel == nil, goal.panel == nil else { return }
        greeting.present(PetGreeting(message, heading: heading), duration: 1.6)
        greeting.panel?.ignoresMouseEvents = true
    }
    func activate(_ clicks: Int) {
        guard !capturing, !app.deskGuard.active, settings.enabled, NSApp.modalWindow == nil else { return }
        if app.workbench.rest.sleeping {
            app.workbench.rest.wake()
            return
        }
        let action = clicks == 2 ? settings.double : settings.single
        guard action != "none" else { return }
        view?.react()
        switch action {
        case "hello":
            if water.panel != nil || goal.panel != nil { return }
            let phrase = view?.pack?.manifest.greetings?.randomElement() ?? Dates.greeting(Date())
            greeting.present(PetGreeting(phrase), duration: 4)
        case "quick": app.application(NSApp, open: [URL(string: "lifepartner://quick")!])
        case "tools": app.openToolbox()
        case "stats": if app.quick?.editing != true { app.openStatistics() }
        default: app.toolbox.run(action)
        }
    }
}

@MainActor private final class PetGreeting: CanvasView {
    let phrase: String
    let heading: String
    init(_ phrase: String, heading: String = Dates.weekday(Date()) + " · " + Dates.label(Date())) {
        self.heading = heading
        self.phrase = phrase
        let w = min(
            292, max(164, ceil((phrase as NSString).size(withAttributes: [.font: font(13, .medium)]).width) + 36))
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: phrase.count > 18 ? 99 : 66))
        setAccessibilityLabel(phrase)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        box(bounds.insetBy(dx: 1, dy: 1), 18, .paper, border: .white)
        text(
            heading,
            NSRect(x: 15, y: 8, width: bounds.width - 30, height: 18), 11, .semibold, .accent)
        (phrase as NSString).draw(
            with: NSRect(x: 15, y: 30, width: bounds.width - 30, height: bounds.height - 34),
            options: [.usesLineFragmentOrigin],
            attributes: [.font: font(13, .medium), .foregroundColor: NSColor.ink])
    }
}

extension DesktopPet {
    private var actions: [(String, String)] {
        [("none", "无动作"), ("hello", "打个招呼"), ("quick", "快捷记录"), ("tools", "工具箱"), ("stats", "查看统计")]
            + app.toolbox.items.map { ($0.id, $0.title) }
    }
    private func title(_ id: String) -> String { actions.first { $0.0 == id }?.1 ?? "无动作" }

    func menu() -> NSMenu {
        let menu = NSMenu()
        @discardableResult func item(
            _ title: String, in parent: NSMenu, check: Bool? = nil, action: Selector? = nil, value: String? = nil
        ) -> NSMenuItem {
            let i = parent.addItem(withTitle: title, action: action, keyEquivalent: "")
            i.target = self
            i.representedObject = value
            if let check { i.state = check ? .on : .off }
            return i
        }
        func submenu(_ title: String) -> NSMenu {
            let sub = NSMenu()
            item(title, in: menu).submenu = sub
            return sub
        }
        if temporarilyHidden {
            menu.addItem(CommandItem("恢复桌宠和个人面板") { [weak self] in self?.app.workbench.routines.restore() })
        }
        if app.modules.allows(.growth) {
            menu.addItem(CommandItem("小青养成…") { [weak self] in self?.app.workbench.plus.open(.growth) })
        }
        if app.modules.allows(.visits) {
            menu.addItem(CommandItem("桌宠串门…") { [weak self] in self?.app.workbench.plus.open(.visits) })
        }
        if app.modules.allows(.duty) {
            menu.addItem(CommandItem("小青值班…") { [weak self] in self?.app.toolbox.run("duty") })
        }
        if app.modules.allows(.quota) {
            menu.addItem(CommandItem("AI 额度管家…") { [weak self] in self?.app.toolbox.run("quota") })
        }
        if app.modules.allows(.wheel) {
            menu.addItem(CommandItem("快捷轮盘…") { [weak self] in self?.app.toolbox.run("wheel") })
            menu.addItem(CommandItem("自定义轮盘…") { [weak self] in self?.app.toolbox.run("wheelSettings") })
        }
        if app.modules.allows(.windowMagic) {
            menu.addItem(CommandItem("小青窗口魔法…") { [weak self] in self?.app.toolbox.run("windowMagic") })
            menu.addItem(CommandItem("窗口魔法设置…") { [weak self] in self?.app.toolbox.run("magicSettings") })
        }
        item("显示桌宠", in: menu, check: settings.enabled, action: #selector(change(_:)), value: "enabled")
        menu.addItem(
            CommandItem("桌宠背包（\(app.workbench.bag.items.count)）") { [weak self] in self?.app.workbench.openBag() })
        menu.addItem(
            CommandItem(app.workbench.rest.sleeping ? "叫醒桌宠" : "让桌宠睡觉") { [weak self] in
                self?.app.workbench.rest.toggle()
            })
        menu.addItem(CommandItem("睡眠与提醒设置…") { [weak self] in self?.app.workbench.showRest() })
        item("始终置顶", in: menu, check: settings.floating, action: #selector(change(_:)), value: "floating")
        item("播放动画", in: menu, check: settings.animate, action: #selector(change(_:)), value: "animate")
        let characters = submenu("选择角色")
        for option in Self.builtins {
            item(
                option.name, in: characters, check: settings.character == option.id,
                action: #selector(character(_:)), value: option.id)
        }
        if let library,
            let folders = try? FileManager.default.contentsOfDirectory(
                at: library, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        {
            for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let id = folder.lastPathComponent
                if UUID(uuidString: id)?.uuidString == id, let info = try? PetPack.metadata(in: folder) {
                    item(
                        info.name, in: characters, check: settings.character == id,
                        action: #selector(character(_:)), value: id)
                }
            }
        }
        let sizes = submenu("桌宠大小")
        for (size, name) in [(106, "小号"), (148, "中号"), (204, "大号")] {
            item(name, in: sizes, check: settings.height == size, action: #selector(change(_:)), value: "size")
                .tag = size
        }
        if settings.character == "ember" || view?.pack?.manifest.cycle != nil {
            let cycle = submenu(settings.character == "ember" ? "燃烧周期" : "循环周期")
            for (s, name) in [
                (0, "跟随角色（默认）"), (30, "30 秒"), (60, "1 分钟"), (180, "3 分钟"), (300, "5 分钟"), (600, "10 分钟"),
                (1800, "30 分钟"),
            ] {
                item(
                    name, in: cycle, check: (settings.period ?? 0) == s, action: #selector(change(_:)),
                    value: "period"
                ).tag = s
            }
            cycle.addItem(.separator())
            item("重新开始", in: cycle, action: #selector(restartCycle))
        }
        menu.addItem(.separator())
        for (key, title, selected) in [("single", "单击", settings.single), ("double", "双击", settings.double)] {
            let sub = submenu(title + " · " + self.title(selected))
            func add(_ id: String, _ name: String, to sub: NSMenu) {
                let opt = item(
                    name, in: sub, check: id == selected, action: #selector(selectAction(_:)), value: id)
                opt.tag = key == "single" ? 1 : 2
            }
            for (id, name) in actions.prefix(5) { add(id, name, to: sub) }
            sub.addItem(.separator())
            for scope in ToolScope.allCases where scope != .all {
                let tools = app.toolbox.groups.filter { $0.scope == scope }.flatMap(\.items).filter {
                    app.toolbox.allowed($0.id)
                }
                guard !tools.isEmpty else { continue }
                let branch = NSMenu()
                let category = item(scope.rawValue, in: sub, check: tools.contains { $0.id == selected })
                category.submenu = branch
                for command in tools { add(command.id, command.title, to: branch) }
            }
        }
        let alerts = submenu("桌宠气泡")
        item("喝水时在桌宠旁提醒", in: alerts, check: settings.water, action: #selector(change(_:)), value: "water")
        item("间隔达标时在桌宠旁提醒", in: alerts, check: settings.goal, action: #selector(change(_:)), value: "goal")
        alerts.addItem(.separator())
        item("喝水提醒设置", in: alerts).submenu = app.reminders.menu()
        item("吸烟间隔设置", in: alerts).submenu = app.smokingGoal.menu()
        item("预览喝水提醒", in: alerts, action: #selector(previewWater))
        menu.addItem(.separator())
        let custom = submenu("自定义角色")
        item("导入角色包或 PNG…", in: custom, action: #selector(importPet))
        item("复制给 AI 的制作要求", in: custom, action: #selector(copyPrompt))
        item("查看示例包", in: custom, action: #selector(showExample))
        item("打开我的角色文件夹", in: custom, action: #selector(showLibrary))
        item("移回主屏幕", in: menu, action: #selector(change(_:)), value: "reset")
        return menu
    }

    @objc private func change(_ sender: NSMenuItem) {
        var next = settings
        switch sender.representedObject as? String {
        case "enabled": next.enabled.toggle()
        case "floating": next.floating.toggle()
        case "animate": next.animate.toggle()
        case "water": next.water.toggle()
        case "goal": next.goal.toggle()
        case "size": next.height = sender.tag
        case "period": next.period = sender.tag == 0 ? nil : sender.tag
        case "reset":
            next.origin = nil
            next.enabled = true
        default: return
        }
        apply(next)
    }
    @objc private func selectAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var next = settings
        if sender.tag == 1 { next.single = id } else { next.double = id }
        apply(next)
    }
    @objc private func character(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        select(id)
    }
    private func select(_ id: String) {
        var next = settings
        if next.character != id { next.period = nil }
        next.character = id
        next.enabled = true
        apply(next)
    }
    @objc private func restartCycle() { view?.restart() }
    @objc private func previewWater() { app.reminders.show() }
    @objc private func showExample() { NSWorkspace.shared.open(Self.resources.appendingPathComponent("Ember")) }
    @objc private func showLibrary() {
        guard let library else { return }
        do {
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
            NSWorkspace.shared.open(library)
        } catch { NSApp.presentError(error) }
    }
    @objc private func copyPrompt() {
        do {
            let prompt = try String(contentsOf: Self.resources.appendingPathComponent("制作要求.txt"), encoding: .utf8)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)
        } catch { NSApp.presentError(error) }
    }
    @objc private func importPet() {
        guard let library else { return }
        let chooser = NSOpenPanel()
        chooser.title = "选择角色文件夹、pet.json 或单张 PNG"
        chooser.allowedContentTypes = [.png, .json, .folder]
        chooser.canChooseDirectories = true
        chooser.allowsMultipleSelection = false
        chooser.prompt = "导入"
        NSApp.activate()
        guard chooser.runModal() == .OK, let url = chooser.url else { return }
        do {
            let folder = try PetPack(url: url).install(in: library)
            select(folder.lastPathComponent)
        } catch { NSApp.presentError(error) }
    }
}
