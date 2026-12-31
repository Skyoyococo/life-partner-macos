import AppKit
import BuddyCore
import CoreServices
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private(set) var ledger: Ledger!
    private(set) var statusItem: NSStatusItem!
    private(set) var popover: NSPopover?
    private(set) var quick: QuickView?
    private(set) var quickLayout = QuickLayout(toolIDs: [])
    private var layoutDefaults: UserDefaults?
    private let layoutKey = FirstLaunch.layoutKey
    private(set) var welcome: DeskPanel?
    let preview = Bundle.main.bundleIdentifier == "local.wkbuddy.preview5"
    private(set) var window: NSWindow?
    private(set) var dashboard: Dashboard?
    private(set) var packs = PackList()
    private(set) var reminders: WaterReminders!
    private(set) var smokingGoal: SmokingGoal!
    private(set) var capture: Capture!
    private(set) var language: LanguageTools!
    private(set) var clipboard: ClipboardHistory!
    private(set) var handRemote: HandRemote!
    let deskGuard = DeskGuard()
    private(set) var toolbox: Toolbox!
    private(set) var modules: ModuleManager!
    private(set) var workbench: Workbench!
    private(set) var desktop: DesktopWidget!
    private(set) var toolDesktop: DesktopWidget!
    private(set) var pet: DesktopPet!
    private var widgetSync: WidgetSync?
    private var initialDestination: String?
    private var pendingCount: (card: RecordCard, date: Date, backfill: Bool, pack: SmokePack?)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            #if LIFEPARTNER_PROFILE
                ledger = try Ledger(path: ":memory:")
                try setup(temporary: true)
                measure(self)
            #else
                #if DEBUG
                    if ProcessInfo.processInfo.environment["LIFEPARTNER_GUARD_EDITOR"] != nil {
                        runGuardEditorHost()
                        return
                    }
                    if let directory = ProcessInfo.processInfo.environment["LIFEPARTNER_SMOKE_DIR"] {
                        ledger = try Ledger(path: ":memory:")
                        try setup(temporary: true)
                        runSmokeTest(app: self, directory: directory)
                        return
                    }
                #endif
                if preview {
                    // A second copy for reviewing 5.0 alongside an installed app. No login item,
                    // WidgetKit writes, shared defaults, production ledger or global hotkey registration.
                    ledger = try Ledger(path: ":memory:")
                    try setup(temporary: true)
                    pet.apply(PetSettings())
                    modules.use(.light, replaceTiles: true, firstRun: true)
                    statusItem.button?.toolTip = "Life Partner 5 · 临时预览"
                    showWelcome(firstRun: true)
                    if CommandLine.arguments.contains("--verify-preview") {
                        let ok =
                            workbench.defaults == nil && workbench.root == nil && workbench.board.name != .general
                            && layoutDefaults == nil && widgetSync == nil && !clipboard.monitoring
                            && !workbench.phone.running && !workbench.ring.sideButton.listening
                            && workbench.quota.idle
                            && welcome?.contentView is WelcomeView && pet.view?.pack?.manifest.name == "小青"
                            && modules.policy == WorkspacePreset.light.policy
                            && quickLayout.visible == WorkspacePreset.light.tiles
                        if !ok { exit(1) }
                        welcome?.close()
                        print("PASS isolated 5.0 preview, starter layout, art and private storage")
                        NSApp.terminate(nil)
                    }
                    return
                }
                let fileManager = FileManager.default
                let root = try fileManager.url(
                    for: .applicationSupportDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: true)
                // Keep the original store and bundle identifier across the rename.
                let folder = root.appendingPathComponent("WKbuddy", isDirectory: true)
                try fileManager.createDirectory(
                    at: folder, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                let path = folder.appendingPathComponent("records.sqlite3").path
                let hasLedger = fileManager.fileExists(atPath: path)
                ledger = try Ledger(path: path)
                let onboarding = FirstLaunch.seedIfNew(hasLedger: hasLedger, defaults: .standard)
                try setup(petLibrary: folder.appendingPathComponent("Pets", isDirectory: true))
                widgetSync = WidgetSync(folder: folder)
                widgetSync?.publish(ledger)
                widgetSync?.publishTools(toolbox.snapshot)
                if let initialDestination {
                    navigate(to: initialDestination)
                    self.initialDestination = nil
                    return
                }
                let launchReason = NSAppleEventManager.shared().currentAppleEvent?
                    .paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
                if launchReason != OSType(keyAELaunchedAsLogInItem)
                    && !CommandLine.arguments.contains("--menu-only")
                    && NSAppleEventManager.shared().currentAppleEvent?.eventID != AEEventID(kAEGetURL)
                {
                    if onboarding { showWelcome(firstRun: true) } else { openStatistics() }
                }
            #endif
        } catch {
            showError(error)
            NSApp.terminate(nil)
        }
    }

    func setup(temporary: Bool = false, petLibrary: URL? = nil) throws {
        modules = ModuleManager(self, defaults: temporary ? nil : .standard)
        packs = try ledger.packs()
        let file = petLibrary?.deletingLastPathComponent().appendingPathComponent("Wordbook.json")
        clipboard = ClipboardHistory(
            board: temporary ? NSPasteboard.withUniqueName() : .general, defaults: temporary ? nil : .standard,
            moduleEnabled: modules.allows(.clipboard))
        language = LanguageTools(
            file: file, defaults: temporary ? nil : .standard, clipboard: clipboard,
            moduleEnabled: modules.allows(.language))
        language.available = { [weak self] in
            guard let self else { return false }
            return self.modules.allows(.language) && !self.deskGuard.active && self.pet?.capturing != true
                && NSApp.modalWindow == nil
        }
        if !temporary { NSApp.servicesProvider = language }
        capture = Capture(library: language.library)
        handRemote = HandRemote(defaults: temporary ? nil : .standard)
        let office = ToolGroup(
            title: "办公助手",
            items: [
                Tool(id: "clipboard", title: "剪贴板", symbol: "list.clipboard", help: "搜索并复制历史文字 · 剪切板") {
                    [weak self] in
                    self?.clipboard.toggle()
                },
                Tool(id: "summon", title: "召唤桌宠", symbol: "pawprint.fill", help: "让桌宠走到鼠标旁边") { [weak self] in
                    self?.pet.summon(at: NSEvent.mouseLocation)
                },
                Tool(id: "guard", title: "离席守护", symbol: "shield.lefthalf.filled", help: "桌宠跟随指针，拦住点击，再按原快捷键恢复") {
                    [weak self] in
                    self?.toggleGuard(temporary: temporary)
                },
                Tool(
                    id: "gestures", title: "手势遥控", symbol: "hand.raised.fill",
                    help: "Mac 内置摄像头识别手势 · 播放暂停、音量、上下滚动"
                ) { [weak self] in
                    self?.handRemote.show()
                },
            ])
        capture.live.start = { [weak self] in self?.capture.beginLive($0) }
        capture.live.alert = { [weak self] message, image in
            guard let self, !self.deskGuard.active else { return }
            self.pet.watchAlert(message, image: image)
        }
        workbench = Workbench(
            self, root: petLibrary?.deletingLastPathComponent(), defaults: temporary ? nil : .standard)
        toolbox = Toolbox(
            groups: [office, workbench.portable, language.group] + workbench.additionalGroups
                + [workbench.pocket, capture.live.group] + capture.groups + workbench.secondary
                + workbench.plus.groups + [
                    workbench.routineGroup
                ],
            defaults: temporary ? nil : .standard,
            allowed: { [weak self] id in self?.modules?.permits(id) == true })
        layoutDefaults = temporary ? nil : .standard
        quickLayout = QuickLayout(
            toolIDs: toolbox.items.map(\.id), stored: layoutDefaults?.stringArray(forKey: layoutKey))
        toolbox.prepare = { [weak self] in
            guard let self, self.quick?.editing != true else { return false }
            self.popover?.performClose(nil)
            return true
        }
        toolbox.guarding = { [weak self] in self?.deskGuard.active == true }
        deskGuard.isRestoreKey = { [weak self] event in self?.toolbox.matches(event, id: "guard") == true }
        deskGuard.followingChanged = { [weak self] following in self?.pet.setGuarding(following) }
        deskGuard.changed = { [weak self] active in
            self?.workbench.drawer.visibility()
            if active {
                self?.workbench.plus.suspend()
                self?.workbench.quickLog.voice.cancel()
                self?.workbench.countdown.dismissNotice()
                self?.workbench.reader.stop()
                self?.workbench.ring.cancel()
                self?.workbench.magic.cancel()
                self?.workbench.fileUse.clear()
                self?.workbench.arcade.interrupt("已暂停", always: true)
                self?.workbench.sound.notice.dismiss()
                self?.pet.assignment.dismiss()
                self?.pet.quota.dismiss()
                self?.pet.delivery.dismiss()
                self?.pet.checkpoint.dismiss()
                self?.workbench.desk.cancel()
                self?.workbench.pins.stop()
                self?.workbench.phone.stop("已开启离席守护，手机已断开。")
                self?.handRemote.stop()
                self?.language.cancelPending()
                self?.capture.live.pauseAll()
                self?.language.library.player.stop()
            }
            if !active {
                self?.workbench.interruptions.rearm()
                self?.workbench.plus.resumeContext()
            }
            self?.clipboard.close()
            self?.clipboard.suspended = active || self?.workbench.routines.clipboardPaused == true
            self?.statusItem.button?.toolTip = active ? "Life Partner · 离席守护中" : "Life Partner · 快速记录"
        }
        reminders = WaterReminders(
            defaults: temporary ? nil : .standard, moduleEnabled: modules.allows(.reminders))
        smokingGoal = SmokingGoal(defaults: temporary ? nil : .standard, moduleEnabled: modules.allows(.reminders))
        smokingGoal.observe(try ledger.latestSmokingDate())
        smokingGoal.changed = { [weak self] in
            self?.quick?.goalButton.needsDisplay = true
            self?.dashboard?.goalButton.needsDisplay = true
        }
        reminders.record = { [weak self] in
            self?.finishPendingCount()
            self?.save(Entry(kind: .water))
        }
        reminders.changed = { [weak self] in
            self?.quick?.bell.needsDisplay = true
            self?.dashboard?.bell.needsDisplay = true
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = Artwork.statusIcon()
            button.toolTip = "Life Partner · 快速记录"
            button.setAccessibilityLabel("Life Partner 快速记录")
            button.target = self
            button.action = #selector(toggleMenu)
        }
        let center = NotificationCenter.default
        for event in [
            Notification.Name.NSCalendarDayChanged, NSNotification.Name.NSSystemTimeZoneDidChange,
            NSNotification.Name.NSSystemClockDidChange,
        ] {
            center.addObserver(self, selector: #selector(refresh), name: event, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh),
            name: NSWorkspace.didWakeNotification, object: nil)
        configureMenu()
        desktop = DesktopWidget(app: self, defaults: temporary ? nil : .standard)
        toolDesktop = DesktopWidget(app: self, defaults: temporary ? nil : .standard, content: .tools)
        pet = DesktopPet(self, defaults: temporary ? nil : .standard, library: petLibrary)
        handRemote.available = { [weak self] in
            guard let self else { return false }
            return self.modules.allows(.gestures) && self.workbench.plus[.cameraScan]?.activity == nil
                && !self.deskGuard.active && !self.pet.capturing
                && NSApp.modalWindow == nil
        }
        handRemote.feedback = { [weak self] message in self?.pet.handFeedback(message) }
        capture.activity = { [weak self] active in
            if active {
                self?.workbench.plus.willCapture()
                self?.workbench.quickLog.voice.cancel()
                self?.workbench.countdown.dismissNotice()
                self?.workbench.reader.stop()
                self?.workbench.ring.cancel()
                self?.workbench.magic.cancel()
                self?.workbench.fileUse.clear()
                self?.pet.quota.dismiss()
                self?.workbench.arcade.interrupt("已暂停", always: true)
                self?.workbench.sound.notice.dismiss()
                self?.workbench.pins.stop()
                self?.handRemote.stop()
                self?.language.cancelPending()
            }
            self?.pet.setCapturing(active)
        }
        workbench.connect()
        modules.connect()
        toolbox.changed = { [weak self] in
            guard let self else { return }
            self.workbench.ring.objectWillChange.send()
            try? self.toolDesktop.refresh()
            self.quick?.camera.toolTip = "区域截图　" + self.toolbox.title("area")
            self.quick?.toolboxView?.reload()
            if let quick { for button in quick.toolButtons.values { button.needsDisplay = true } }
            self.widgetSync?.publishTools(self.toolbox.snapshot)
        }
    }

    private func toggleGuard(temporary: Bool) {
        guard !preview else {
            explain("临时预览", "预览版不会启动离席守护。请在正式版使用。")
            return
        }
        if deskGuard.active {
            deskGuard.disarm()
            return
        }
        guard !pet.capturing else {
            NSSound.beep()
            return
        }
        guard toolbox.available("guard") else {
            // Never cover a screen without a registered way back.
            if let tool = toolbox.items.first(where: { $0.id == "guard" }) { toolbox.configure(tool) }
            return
        }
        let frames =
            temporary
            ? [NSRect(x: 0, y: 0, width: 780, height: 540), NSRect(x: -640, y: 0, width: 640, height: 480)] : nil
        deskGuard.arm(
            art: { [unowned self] in self.pet.guardArt() }, petSize: CGFloat(pet.settings.height),
            testFrames: frames)
    }

    private func configureMenu() {
        let menu = NSMenu()
        let application = NSMenu(title: "Life Partner")
        let edit = NSMenu(title: "编辑")
        let records = NSMenu(title: "记录")
        for submenu in [application, edit, records] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            menu.addItem(item)
        }
        application.addItem(withTitle: "查看统计", action: #selector(openStatistics), keyEquivalent: "0").target = self
        application.addItem(withTitle: "工具箱", action: #selector(openToolbox), keyEquivalent: "").target = self
        application.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        application.addItem(.separator())
        application.addItem(
            withTitle: preview ? "退出 Life Partner 预览" : "退出 Life Partner",
            action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        edit.addItem(withTitle: "撤销", action: #selector(undo(_:)), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for kind in Kind.allCases {
            let item = records.addItem(
                withTitle: kind.name, action: #selector(shortcut(_:)),
                keyEquivalent: String(kind.rawValue + 1))
            item.tag = kind.rawValue
            item.target = self
        }
        NSApp.mainMenu = menu
    }

    @objc private func shortcut(_ sender: NSMenuItem) {
        guard !deskGuard.active, clipboard.panel == nil, !(NSApp.keyWindow is ShotPanel),
            !(NSApp.keyWindow is ShotResultPanel), !(NSApp.keyWindow is LanguagePanel),
            !(NSApp.keyWindow is DeskPanel)
        else { return }
        guard let kind = Kind(rawValue: sender.tag) else { return }
        if let quick { quick.record(kind) } else { dashboard?.record(kind) }
    }

    @objc func openToolbox() {
        guard !deskGuard.active, quick?.editing != true, NSApp.modalWindow == nil else { return }
        if popover?.isShown != true { toggleMenu() }
        quick?.showTools()
    }

    @objc func customizeQuickPanel() {
        guard quick?.editing != true, NSApp.modalWindow == nil else { return }
        if popover?.isShown != true { toggleMenu() }
        quick?.showLayoutEditor()
    }

    func refreshRoutineGroup() {
        toolbox.replaceRoutines(workbench.routineGroup)
        saveQuickLayout(QuickLayout(toolIDs: toolbox.items.map(\.id), stored: quickLayout.stored))
        var settings = pet.settings
        let valid = Set(toolbox.items.map(\.id))
        if settings.single.hasPrefix("routine.") && !valid.contains(settings.single) { settings.single = "none" }
        if settings.double.hasPrefix("routine.") && !valid.contains(settings.double) { settings.double = "none" }
        if settings != pet.settings { pet.apply(settings) }
    }

    func saveQuickLayout(_ layout: QuickLayout) {
        quickLayout = layout
        layoutDefaults?.set(layout.stored, forKey: layoutKey)
    }

    func showWelcome(firstRun: Bool = false, practice: Bool = false) {
        guard !deskGuard.active, !pet.capturing, quick?.editing != true, NSApp.modalWindow == nil else { return }
        popover?.performClose(nil)
        if let welcome {
            NSApp.activate()
            welcome.makeKeyAndOrderFront(nil)
            return
        }
        let content = WelcomeView(self, firstRun: firstRun, practice: practice)
        let panel = DeskPanel(
            contentRect: content.bounds,
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = preview ? "Life Partner 5 · 临时预览" : "欢迎使用 Life Partner"
        panel.titleVisibility = .hidden
        panel.appearance = NSAppearance(named: .aqua)
        panel.titlebarAppearsTransparent = true
        panel.hidesOnDeactivate = false
        panel.level = workbench.windows["modules"] == nil ? .normal : .floating
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.contentView = content
        panel.delegate = self
        panel.center()
        welcome = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    @objc func toggleMenu() {
        guard !deskGuard.active else { return }
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button else { return }
        let panel = NSPopover()
        panel.animates = false
        panel.behavior = .transient
        panel.delegate = self
        let vc = NSViewController()
        let content = QuickView(self)
        quick = content
        vc.view = content
        panel.contentViewController = vc
        panel.contentSize = content.frame.size
        popover = panel
        do { try content.refresh() } catch { showError(error) }
        NSApp.activate()
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        content.window?.makeKey()
        content.updateStatusSampling()
    }

    func popoverDidClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPopover, panel === popover else { return }
        quick?.statusButton?.stop()
        popover = nil
        quick = nil
        if pendingCount?.card.compact == true { finishPendingCount() }
    }

    @objc func openStatistics() {
        guard !deskGuard.active else { return }
        popover?.performClose(nil)
        if window == nil {
            NSApp.setActivationPolicy(.regular)
            let content = Dashboard(self)
            let window = NSWindow(
                contentRect: content.bounds,
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "Life Partner"
            // Avoid retaining a full-window transition surface for every reopen while the display is locked.
            window.animationBehavior = .none
            window.appearance = content.appearance
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.isMovableByWindowBackground = true
            window.backgroundColor = .paper
            window.contentMinSize = NSSize(width: 880, height: 590)
            window.contentView = content
            window.delegate = self
            window.center()
            self.window = window
            dashboard = content
        }
        refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow else { return }
        if closed === welcome {
            if let view = closed.contentView as? WelcomeView {
                view.stop()
                if view.firstRun && !preview { layoutDefaults?.set(true, forKey: FirstLaunch.key) }
            }
            closed.delegate = nil
            welcome = nil
            DispatchQueue.main.async { [weak closed] in closed?.contentView = nil }
            return
        }
        guard closed === window else { return }
        window = nil
        dashboard = nil
        if pendingCount?.card.compact == false { finishPendingCount() }
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationWillTerminate(_ notification: Notification) {
        welcome?.close()
        workbench?.shutdown()
        handRemote?.stop()
        deskGuard.disarm()
        clipboard?.suspended = true
        clipboard?.close()
        capture?.live.stopAll()
        toolbox?.stop()
        finishPendingCount()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first, url.scheme == "lifepartner", let destination = url.host,
            ["quick", "stats", "tools"].contains(destination)
        else { return }
        if statusItem == nil { initialDestination = destination } else { navigate(to: destination) }
    }

    // Widget links only navigate. No external URL can add, edit or delete a record.
    private func navigate(to destination: String) {
        if quick?.editing == true { return }
        if destination == "tools" {
            openToolbox()
        } else if destination == "quick" {
            if popover?.isShown != true { toggleMenu() }
            quick?.hideTools()
            quick?.hideMacStatus()
        } else {
            openStatistics()
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let welcome {
            welcome.makeKeyAndOrderFront(nil)
        } else if preview {
            showWelcome()
        } else if ledger != nil {
            openStatistics()
        }
        return true
    }

    @objc func refresh() {
        workbench?.growth?.refresh()
        widgetSync?.publish(ledger)
        do {
            try desktop?.refresh()
            smokingGoal.observe(try ledger.latestSmokingDate())
            try quick?.refresh()
            try dashboard?.refresh()
        } catch { showError(error) }
    }

    @discardableResult
    func choosePack(_ pack: SmokePack?, replacing old: SmokePack? = nil) -> Bool {
        finishPendingCount()
        do {
            try ledger.selectPack(pack, replacing: old)
            packs = try ledger.packs()
            refresh()
            return true
        } catch {
            showError(error)
            return false
        }
    }
    // Mouse clicks need a short decision window. Keyboard and accessibility actions are unambiguous.
    func recordCount(_ card: RecordCard, on pastDay: Date? = nil) {
        guard card.kind != .expense else { return }
        let date = pastDay ?? Date()
        if card.mouseClicks > 1, let pendingCount, pendingCount.card === card,
            Calendar.current.isDate(pendingCount.date, inSameDayAs: date)
        {
            clearPendingCount()
            do {
                if let removed = try ledger.decrement(card.kind, on: date) {
                    refresh()
                    animate(removed, decreasing: true)
                }
            } catch { showError(error) }
            return
        }

        finishPendingCount()
        pendingCount = (card, date, pastDay != nil, card.kind == .smoking ? packs.selected : nil)
        if card.mouseClicks == 0 {
            finishPendingCount()
        } else {
            perform(#selector(finishPendingCount), with: nil, afterDelay: NSEvent.doubleClickInterval)
        }
    }

    private func clearPendingCount() {
        NSObject.cancelPreviousPerformRequests(
            withTarget: self, selector: #selector(finishPendingCount), object: nil)
        pendingCount = nil
    }

    @objc func finishPendingCount() {
        guard let click = pendingCount else { return }
        clearPendingCount()
        if click.backfill {
            if let dashboard, Calendar.current.isDate(dashboard.day, inSameDayAs: click.date) {
                dashboard.openEditor(kind: click.card.kind)
            }
        } else {
            save(Entry(kind: click.card.kind, date: click.date, pack: click.pack))
        }
    }

    private func animate(_ entry: Entry, decreasing: Bool) {
        if Calendar.current.isDateInToday(entry.date) {
            quick?.cards[entry.kind.rawValue].celebrate(decreasing: decreasing)
        }
        if let dashboard, Calendar.current.isDate(entry.date, inSameDayAs: dashboard.day) {
            dashboard.cards[entry.kind.rawValue].celebrate(decreasing: decreasing)
        }
    }

    func save(_ entry: Entry, editing: Bool = false) {
        do { try storeRecord(entry, editing: editing) } catch { showError(error) }
    }
    func storeRecord(_ entry: Entry, editing: Bool = false) throws {
        try ledger.save(entry)
        recorded([entry], changed: editing ? [entry.id] : [])
    }
    func storeDrafts(_ batch: [Entry], retimed: [Entry]) throws {
        try ledger.saveDrafts(batch, replacing: retimed)
        recorded(batch, changed: Set(retimed.map(\.id)))
    }
    private func recorded(_ entries: [Entry], changed: Set<UUID>) {
        if entries.contains(where: { $0.kind != .smoking }) { workbench.growth?.refresh(force: true) }
        if let latest = entries.filter({ $0.kind == .water }).map(\.date).max() { reminders.didDrink(at: latest) }
        refresh()
        var animated = Set<Kind>()
        for entry in entries where !changed.contains(entry.id) && animated.insert(entry.kind).inserted {
            animate(entry, decreasing: false)
        }
    }
    func editLastSmoke(on day: Date, action: (Entry) -> Void) {
        finishPendingCount()
        do {
            if let entry = try ledger.entries(on: day).first(where: { $0.kind == .smoking }) {
                action(entry)
            } else {
                refresh()
            }
        } catch { showError(error) }
    }
    func delete(_ entry: Entry) {
        do {
            try ledger.delete(entry.id)
            workbench.growth?.refresh(force: true)
            refresh()
        } catch { showError(error) }
    }
    @objc func undo(_ sender: Any?) {
        guard !deskGuard.active, clipboard?.panel == nil else { return }
        if NSApp.keyWindow is LanguagePanel || NSApp.keyWindow is DeskPanel {
            NSApp.keyWindow?.firstResponder?.undoManager?.undo()
            return
        }
        if let panel = (NSApp.keyWindow as? ShotPanel) ?? (NSApp.keyWindow?.parent as? ShotPanel) {
            panel.canvas.undoMark()
            return
        }
        if window?.attachedSheet == nil, quick?.editing != true { undoRecord() }
    }
    func undoRecord() {
        finishPendingCount()
        do {
            try ledger.undo()
            workbench.growth?.refresh(force: true)
            refresh()
        } catch { showError(error) }
    }

    func options(from button: NSView) {
        let menu = NSMenu()
        if preview {
            menu.addItem(withTitle: "5.0 临时预览 · 退出即清空", action: nil, keyEquivalent: "")
        }
        menu.addItem(withTitle: "自定义快记面板…", action: #selector(customizeQuickPanel), keyEquivalent: "").target =
            self
        menu.addItem(.separator())
        menu.addItem(CommandItem("5.0 新功能…") { [weak self] in self?.modules.showNew() })
        menu.addItem(CommandItem("模块管理与资源占用…") { [weak self] in self?.modules.show() })
        menu.addItem(CommandItem("选择预设与上手练习…") { [weak self] in self?.showWelcome() })
        if modules.allows(.pet) {
            menu.addItem(withTitle: "桌宠", action: nil, keyEquivalent: "").submenu = pet.menu()
        }
        menu.addItem(withTitle: "今日记录小组件", action: nil, keyEquivalent: "").submenu = desktop.menu()
        menu.addItem(withTitle: "工具箱小组件", action: nil, keyEquivalent: "").submenu = toolDesktop.menu()
        menu.addItem(.separator())
        menu.addItem(withTitle: "工具箱", action: #selector(openToolbox), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "喝水提醒", action: nil, keyEquivalent: "").submenu = reminders.menu()
        menu.addItem(withTitle: "吸烟间隔", action: nil, keyEquivalent: "").submenu = smokingGoal.menu()
        let login = menu.addItem(withTitle: "登录时启动", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.isHidden = preview
        switch SMAppService.mainApp.status {
        case .enabled: login.state = .on
        case .requiresApproval: login.title = "登录时启动（前往系统设置允许）…"
        default: break
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "导出全部记录为 CSV…", action: #selector(exportAll), keyEquivalent: "").target = self
        menu.addItem(withTitle: "关于 Life Partner", action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(.separator())
        if modules.allows(.carryOver) {
            let title = workbench.plus[.carryOver]?.activity == nil ? "退出前打包…" : "取回临时行李…"
            menu.addItem(CommandItem(title) { [weak self] in self?.workbench.plus.open(.carryOver) })
        }
        menu.addItem(
            withTitle: "退出 Life Partner", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 3), in: button)
    }
    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { showError(error) }
    }

    @objc private func exportAll() {
        popover?.performClose(nil)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Life Partner.csv"
        panel.title = "导出全部记录"
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url {
            do { try ledger.exportCSV(to: url) } catch { showError(error) }
        }
    }
    @objc private func about() {
        popover?.performClose(nil)
        let alert = NSAlert()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        alert.messageText = version.map { "Life Partner " + $0 } ?? "Life Partner"
        alert.informativeText = """
            点菜单栏的小青随手记。长按桌宠选工具，拖入文件选择操作。
            计数卡片单击加一，双击减一。点铃铛设置喝水提醒。
            ⌘1 喝水   ⌘2 尿尿   ⌘3 拉屎   ⌘4 花钱   ⌘5 吸烟
            ⌘Z 撤销上一次操作，点击明细可编辑或删除。

            在「工具箱 → 模块管理」可按需关闭功能、查看内存占用。
            关闭统计窗口后，Life Partner 会留在菜单栏。
            """
        alert.addButton(withTitle: "知道了")
        alert.addButton(withTitle: "模块管理")
        let privacy = Bundle.main.url(forResource: "PRIVACY", withExtension: "md")
        if privacy != nil { alert.addButton(withTitle: "隐私说明") }
        switch alert.runModal() {
        case .alertSecondButtonReturn: modules.show()
        case .alertThirdButtonReturn:
            if let privacy, !NSWorkspace.shared.open(privacy) {
                NSWorkspace.shared.activateFileViewerSelecting([privacy])
            }
        default: break
        }
    }
    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Life Partner 无法完成操作"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }
}
