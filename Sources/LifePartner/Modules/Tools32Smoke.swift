#if DEBUG
    import AppKit
    import BuddyCore

    @MainActor private func wait32(_ ms: Int) async {
        try! await Task.sleep(for: .milliseconds(ms))
    }

    @MainActor func runMagicCompanion() async {
        let area = NSScreen.screens.first!.visibleFrame
        let panel = NSWindow(
            contentRect: NSRect(x: area.midX + 25, y: area.midY - 90, width: 260, height: 190),
            styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        panel.title = "Life Partner · 临时搭档"
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.makeKeyAndOrderFront(nil)
        panel.makeMain()
        await wait32(12_000)
        panel.close()
    }

    /// Exercise the AX service exclusively against our own test windows.
    @MainActor private func ownWindowTest(_ w: Workbench) async {
        let main = NSScreen.screens.first!
        let rect = main.visibleFrame
        let window = NSWindow(
            contentRect: NSRect(x: rect.midX - 155, y: rect.midY - 121, width: 310, height: 242),
            styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Life Partner · 临时窗口"
        window.makeKeyAndOrderFront(nil)
        window.makeMain()
        defer { window.close() }
        await wait32(150)
        func state() -> DeskProcess {
            let r = window.frame
            return DeskProcess(
                pid: getpid(), app: "local.tools32.fixture", label: "Fixture",
                bounds: [NSRect(x: r.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height)])
        }
        let service = w.desk.service
        let initial = state()
        guard let remembered = await service.focused(initial) else {
            print(
                "SKIP AX native placement · system did not expose own test window, trusted =", AXIsProcessTrusted()
            )
            return
        }
        let before = window.frame
        let screens = DeskShelf.screens
        let result = await service.position(
            .left, target: remembered, screens: screens, visible: [initial], layout: MagicLayout())
        precondition(result == nil, "AX left: " + (result ?? ""))
        await wait32(150)
        precondition(abs(window.frame.width - floor(rect.width / 2)) <= 2)
        let moved = state()
        let stale = await service.position(
            .right, target: remembered, screens: screens, visible: [moved], layout: MagicLayout())
        precondition(stale != nil)
        let next = await service.focused(moved)!
        let restore = await service.position(
            .restore, target: next, screens: screens, visible: [moved], layout: MagicLayout())
        precondition(restore == nil && before == window.frame, "AX restore: " + (restore ?? ""))
        await service.clearMagic()
        print("PASS AX native placement · private window moved, stale request rejected, restore verified")
        guard AXIsProcessTrusted(), rect.width >= 900 else {
            print("SKIP dual-window AX · needs accessibility permission & 900 pt display")
            return
        }
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.environment = ProcessInfo.processInfo.environment.merging(["LP_TOOLS32": "companion"]) { _, new in
            new
        }
        try! child.run()
        defer { if child.isRunning { child.terminate() } }
        func companion() -> DeskProcess? {
            guard child.isRunning,
                let list = CGWindowListCopyWindowInfo(
                    [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
            else { return nil }
            for info in list {
                guard info[kCGWindowOwnerPID as String] as? pid_t == child.processIdentifier,
                    info[kCGWindowLayer as String] as? Int == 0,
                    let raw = info[kCGWindowBounds as String] as? NSDictionary,
                    let bounds = CGRect(dictionaryRepresentation: raw), bounds.width > 120, bounds.height > 100
                else { continue }
                return DeskProcess(
                    pid: child.processIdentifier, app: "local.magic.companion", label: "Fixture", bounds: [bounds])
            }
            return nil
        }
        for _ in 0..<60 where companion() == nil { await wait32(50) }
        await wait32(160)
        guard let second = companion() else { preconditionFailure("Missing fixture window") }
        let original = state()
        var pair = MagicLayout()
        pair.gap = 8
        pair.partner = second.app
        let first = await service.focused(original)!
        let failed = await service.position(
            .pair, target: first, screens: screens, visible: [original], layout: pair)
        precondition(failed != nil && window.frame == before)
        let result2 = await service.position(
            .pair, target: first, screens: screens, visible: [original, second], layout: pair)
        precondition(result2 == nil, "AX pair: " + (result2 ?? ""))
        await wait32(160)
        let left = state()
        let right = companion()!
        precondition(
            abs(right.bounds[0].minX - left.bounds[0].maxX - 8) <= 2
                && abs(left.bounds[0].width - 2 * right.bounds[0].width) <= 2)
        let final = await service.focused(left)!
        let restored = await service.position(
            .restore, target: final, screens: screens, visible: [left, right], layout: pair)
        await wait32(160)
        let firstBounds = state().bounds
        let secondBounds = companion()?.bounds ?? []
        precondition(
            restored == nil && firstBounds == original.bounds && secondBounds == second.bounds,
            "Pair \(restored ?? "ok") · main \(original.bounds) → \(firstBounds) · other \(second.bounds) → \(secondBounds)"
        )
        print("PASS AX dual window · private companion process, missing partner no-op, 2:1 split and restore")
    }

    @MainActor func testTools32(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let w = app.workbench!
        let modules = app.modules!
        let ring = w.ring
        let board = w.board
        precondition(w.defaults == nil && board.name != .general)
        let ids = app.toolbox.items.map(\.id)
        precondition(
            Set(ids).count == ids.count
                && Set(ids).isSuperset(of: ["windowMagic", "magicSettings", "fileUse", "quota"]))
        print("Topology", PartnerModule.allCases.count, "modules,", ids.count, "tool IDs")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var prefs = app.pet.settings
        prefs.enabled = true
        prefs.animate = false
        prefs.character = "qing"
        app.pet.apply(prefs)
        var config = ring.layout
        config.delay = 200
        ring.update(config)
        let frame = NSScreen.main!.visibleFrame
        let anchor = NSPoint(x: frame.midX, y: frame.midY)
        func point(_ slot: Int, _ count: Int) -> NSPoint {
            let a = Double(slot) * 2 * Double.pi / Double(count)
            return NSPoint(x: anchor.x + 105 * sin(a), y: anchor.y + 105 * cos(a))
        }
        for placement in MagicPlacement.allCases {
            precondition(
                NSImage(systemSymbolName: placement.symbol, accessibilityDescription: nil) != nil, placement.symbol
            )
        }
        for tool in app.toolbox.items where ["windowMagic", "magicSettings", "fileUse", "quota"].contains(tool.id)
        {
            precondition(NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) != nil, tool.symbol)
        }
        app.toolbox.run("magicSettings")
        await wait32(250)
        snapshot(w.windows["magicSettings"]!.contentView!, "32-settings")
        func choices(_ view: NSView) -> [MagicChoiceButton] {
            if let choice = view as? MagicChoiceButton { return [choice] }
            return view.subviews.flatMap { choices($0) }
        }
        let menus = choices(w.windows["magicSettings"]!.contentView!)
        precondition(menus.count == 8 && menus.allSatisfy { $0.numberOfItems == 1 })
        let top = menus.first { $0.slot == 0 }!
        NotificationCenter.default.post(name: NSPopUpButton.willPopUpNotification, object: top)
        precondition(
            top.numberOfItems == MagicPlacement.allCases.count
                && menus.allSatisfy { $0 === top || $0.numberOfItems == 1 })
        top.selectItem(withTitle: MagicPlacement.pair.title)
        _ = top.sendAction(top.action, to: top.target)
        precondition(w.magic.layout.slots[0] == .pair)
        w.magic.modify { $0.slots = MagicLayout().slots }
        await wait32(75)
        precondition(top.title == MagicPlacement.fill.title)
        print(
            "PASS window settings · 8 single-item buttons, native menu loads 16 choices on demand, selection and reset"
        )
        w.windows.close("magicSettings")
        modules.set(.desk, enabled: false)
        modules.set(.wheel, enabled: false)
        ring.pressPet(at: anchor, option: true)
        await wait32(325)
        precondition(w.magic.previewing && ring.panel?.contentView is NSVisualEffectView)
        for i in 0..<8 {
            precondition(ring.selectFromPet(at: point(i, 8), release: false))
            let face = ring.panel!.contentView!.subviews.compactMap { $0 as? RingCanvas }.first!
            precondition(face.selection == i)
        }
        snapshot(ring.panel!.contentView!, "32-wheel")
        precondition(ring.selectFromPet(at: point(6, 8), release: true))
        precondition(!w.magic.active && ring.isIdle && w.magic.message.contains("左半屏"))
        w.magic.modify {
            $0.preferMagic = true
            $0.slots[0] = .center
            $0.gap = 8
        }
        ring.pressPet(at: anchor)
        await wait32(285)
        precondition(w.magic.previewing)
        precondition(ring.selectFromPet(at: point(0, 8), release: true) && w.magic.message.contains("居中"))
        ring.toggleMagic()
        modules.set(.windowMagic, enabled: false)
        precondition(ring.isIdle && !w.magic.active && !modules.permits("magicSettings"))
        modules.set(.wheel, enabled: true)
        ring.pressPet(at: anchor)
        await wait32(285)
        precondition(!w.magic.previewing && ring.panel != nil && ring.selectFromPet(at: anchor, release: true))
        modules.set(.windowMagic, enabled: true)
        precondition(w.magic.layout.gap == 8 && w.magic.layout.slots[0] == .center)
        app.toolbox.beginPress("windowMagic")
        app.toolbox.beginPress("windowMagic")
        app.toolbox.finishPress("windowMagic")
        precondition(w.magic.previewing && ring.panel != nil)
        app.toolbox.beginPress("windowMagic")
        app.toolbox.finishPress("windowMagic")
        precondition(!w.magic.active && ring.isIdle)
        app.toolbox.beginPress("windowMagic")
        await wait32(300)
        app.toolbox.finishPress("windowMagic")
        precondition(!w.magic.active && ring.isIdle)
        ring.pressPet(at: anchor, option: true)
        await wait32(285)
        precondition(!w.magic.previewing && ring.panel != nil)
        ring.cancel()
        modules.set(.desk, enabled: true)
        print("PASS magic · glass, 8 sectors, custom mapping, inversion, independent toggles, original wheel")
        await ownWindowTest(w)

        let temp = folder.appendingPathComponent("项目计划.txt")
        try! Data("test".utf8).write(to: temp)
        let handle = try! FileHandle(forReadingFrom: temp)
        board.clearContents()
        precondition(board.writeObjects([temp as NSURL]) && DropKind.detect(board) == .files)
        ring.beginDrop(.files, at: anchor)
        await wait32(320)
        precondition(ring.showingDrop)
        precondition(ring.dragSelection(at: point(6, 7), board: board, release: false))
        snapshot(ring.panel!.contentView!, "32-drop")
        precondition(ring.dragSelection(at: point(6, 7), board: board, release: true))
        for _ in 0..<250 where w.fileUse.busy { await wait32(25) }
        precondition(
            w.bag.items.isEmpty
                && w.fileUse.results.first?.users.contains { $0.id == getpid() && $0.current } == true)
        await wait32(245)
        snapshot(w.windows["fileUse"]!.contentView!, "32-file")
        try! handle.close()
        w.fileUse.inspect([temp])
        for _ in 0..<250 where w.fileUse.busy { await wait32(25) }
        precondition(w.fileUse.results.count == 1 && w.fileUse.results[0].users.allSatisfy { $0.id != getpid() })
        w.fileUse.inspect([folder])
        modules.set(.fileUse, enabled: false)
        precondition(!w.handleDrop(.users, board: board))
        precondition(
            DropKind.files.visibleActions(in: modules).count == 6
                && DropKind.imageFile.visibleActions(in: modules) == DropKind.image.actions)
        await wait32(135)
        precondition(
            w.windows["fileUse"] == nil && !w.fileUse.busy && w.fileUse.targets.isEmpty
                && w.fileUse.results.isEmpty)
        modules.set(.fileUse, enabled: true)
        modules.set(.pocket, enabled: false)
        app.toolbox.run("fileUse")
        precondition(w.windows["fileUse"] != nil)
        w.windows.close("fileUse")
        print("PASS occupancy · 7-way file drop, owner PID and release, cancellation, independent of backpack")

        modules.set(.duty, enabled: false)
        let quota = w.quota
        precondition(quota.idle)
        app.toolbox.run("quota")
        await wait32(250)
        snapshot(w.windows["quota"]!.contentView!, "32-quota-empty")
        let now = Int(Date().timeIntervalSince1970)
        func codex(_ value: Int) -> [QuotaReading] {
            let json =
                #"{"rateLimits":{"primary":{"usedPercent":\#(value),"windowDurationMins":300,"resetsAt":\#(now+7200)},"secondary":{"usedPercent":35,"windowDurationMins":10080,"resetsAt":\#(now+300000)}}}"#
            return QuotaReading.codex(Data(json.utf8))
        }
        let json =
            #"{"rate_limits":{"five_hour":{"used_percentage":48,"resets_at":\#(now+3600)},"seven_day":{"used_percentage":18,"resets_at":\#(now+182000)}}}"#
        let claude = ClaudeLimits.status(Data(json.utf8))!
        quota.receive(codex(33))
        quota.receive(codex(90))
        precondition(app.pet.quota.panel != nil)
        app.pet.quota.dismiss()
        quota.receive(codex(91))
        precondition(app.pet.quota.panel == nil)
        quota.receive(QuotaReading.claude(claude))
        quota.receive(QuotaReading.claude(claude))
        precondition(
            quota.history.count == 4 && quota.history.first(where: { $0.label == "Codex · 5 小时" })?.observed == 58)
        await wait32(240)
        snapshot(w.windows["quota"]!.contentView!, "32-quota")
        for (index, name) in [(1, "32-days"), (2, "32-connections")] {
            let panel = w.windows.present("quotaPreview", "预览", 595, 510, replace: true) {
                QuotaPanel(center: quota, tab: index)
            }
            await wait32(230)
            snapshot(panel.contentView!, name)
        }
        w.windows.close("quotaPreview")
        quota.receive(codex(2))
        precondition(app.pet.quota.panel != nil)
        modules.set(.quota, enabled: false)
        precondition(
            app.pet.quota.panel == nil && quota.idle && quota.history.isEmpty && quota.readings.isEmpty
                && w.windows["quota"] == nil)
        quota.receive(codex(1))
        precondition(quota.readings.isEmpty)
        modules.set(.quota, enabled: true)
        quota.show()
        precondition(quota.history.count == 4 && quota.idle)
        quota.clearDays()
        w.windows.close("quota")
        precondition(w.windows.panels.isEmpty)
        print(
            "PASS quota · isolated sources, deduped alerts, daily aggregates, no network on open, independent of duty"
        )
        await testQuotaLifetime(app, folder: folder, claude: claude)
        for _ in 0..<20 {
            for module in [PartnerModule.windowMagic, .fileUse, .quota] {
                modules.set(module, enabled: false)
                precondition(app.toolbox.activeItems.allSatisfy { PartnerModule.owner(of: $0.id) != module })
                modules.set(module, enabled: true)
                precondition(app.toolbox.activeItems.contains { PartnerModule.owner(of: $0.id) == module })
            }
        }
        precondition(w.windows.panels.isEmpty && ring.isIdle && !w.magic.active && w.quota.idle && !w.fileUse.busy)
        print("PASS 20 rounds of all 3 switches and menu visibility")
        print("PASS Life Partner 3.2 modules")
    }

    @MainActor private func testQuotaLifetime(_ app: AppDelegate, folder: URL, claude: ClaudeLimits) async {
        let suite = "local.lifepartner.smoke." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let path = folder.appendingPathComponent("codex")
        let cli = """
            #!/bin/sh
            read -r init
            echo '{"id":1,"result":{}}'
            read -r ready
            read -r request
            echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":42,"windowDurationMins":300}}}}'
            """
        try! Data(cli.utf8).write(to: path)
        try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        defaults.set(path.path, forKey: "quota.executable")
        let center = QuotaCenter(app, root: folder, defaults: defaults)
        center.setAutomatic(true)
        for _ in 0..<100 where center.busy { await wait32(35) }
        precondition(center.nextCheck != nil && center.readings.first?.left == 58)
        center.setListening(true)
        let pipe = folder.appendingPathComponent(ClaudeLimits.pipeName)
        let file = try! FileHandle(forWritingTo: pipe)
        var bytes = try! JSONEncoder().encode(claude)
        bytes.append(10)
        try! file.write(contentsOf: bytes)
        try! file.close()
        for _ in 0..<50 where center.readings.count < 3 { await wait32(25) }
        precondition(center.readings.count == 3)
        let persisted = try! LocalShelf<QuotaDay>(folder, "quota-days-v1.json").read()
        precondition(persisted.count == 3)
        try! Data("#!/bin/sh\nread -r message\necho '{\"id\":1,\"error\":{\"message\":\"PRIVATE\"}}'\n".utf8)
            .write(to: path)
        center.fetch()
        for _ in 0..<100 where center.busy { await wait32(30) }
        precondition(!center.failure.isEmpty && !center.failure.contains("PRIVATE"))
        precondition(center.readings.count == 3 && center.nextCheck != nil)
        center.setAutomatic(false)
        precondition(center.nextCheck == nil && !center.idle)
        center.setListening(false)
        precondition(
            center.idle && center.readings.count == 1 && !FileManager.default.fileExists(atPath: pipe.path))
        center.setListening(true)
        try! Data("#!/bin/sh\nexec /bin/sleep 20\n".utf8).write(to: path)
        try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        center.show()
        center.fetch()
        await wait32(60)
        precondition(center.busy)
        app.workbench.windows.close("quota")
        precondition(!center.busy && center.history.isEmpty)
        center.stop()
        await wait32(480)
        precondition(center.idle && center.readings.isEmpty && !FileManager.default.fileExists(atPath: pipe.path))
        print(
            "PASS quota lifecycle · simulated CLI, one-shot timer, private Claude channel, aggregate file, teardown"
        )
    }
#endif
