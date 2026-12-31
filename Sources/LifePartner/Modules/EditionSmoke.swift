#if DEBUG
    import AppKit
    import BuddyCore

    @MainActor private final class LocalDrop: NSObject, NSDraggingInfo {
        weak var draggingDestinationWindow: NSWindow?
        let draggingSourceOperationMask = NSDragOperation.copy
        var draggingLocation = NSPoint.zero
        var draggedImageLocation: NSPoint { draggingLocation }
        nonisolated var draggedImage: NSImage? { nil }
        let draggingPasteboard: NSPasteboard
        var draggingSource: Any? { nil }
        let draggingSequenceNumber = 1
        var draggingFormation: NSDraggingFormation = .none
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        init(_ board: NSPasteboard) { draggingPasteboard = board }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func enumerateDraggingItems(
            options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
            searchOptions: [NSPasteboard.ReadingOptionKey: Any],
            using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
        ) {}
        func resetSpringLoading() {}
        func move(to point: NSPoint, in window: NSWindow) {
            draggingDestinationWindow = window
            draggingLocation = window.convertPoint(fromScreen: point)
        }
    }

    @MainActor private func testDragHandoff(
        _ app: AppDelegate, board: NSPasteboard, snapshot: (NSView, String) -> Void
    ) async {
        let ring = app.workbench.ring
        let bag = app.workbench.bag
        let prefs = app.pet.settings
        var qing = prefs
        qing.enabled = true
        qing.animate = false
        qing.character = "qing"
        app.pet.apply(qing)
        defer {
            app.pet.apply(prefs)
            bag.clearTemporary()
        }
        let panel = app.pet.panel!
        let pet = app.pet.view!
        let p = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        let drag = LocalDrop(board)
        drag.move(to: p, in: panel)
        precondition(pet.draggingEntered(drag) == .copy && pet.performDragOperation(drag))
        precondition(bag.items.count == 1 && ring.isIdle)
        bag.clearTemporary()
        for cancel in [true, false] {
            drag.move(to: p, in: panel)
            precondition(pet.draggingEntered(drag) == .copy)
            try! await Task.sleep(for: .milliseconds(280))
            precondition(ring.showingDrop)
            let wheel = ring.panel!
            let surface = wheel.contentView!.subviews.compactMap { $0 as? RingDropSurface }.first!
            pet.draggingExited(drag)
            drag.move(to: p, in: wheel)
            precondition(surface.draggingEntered(drag) == .copy)
            let destination = NSPoint(x: wheel.frame.midX, y: wheel.frame.midY - 108)
            drag.move(to: destination, in: wheel)
            precondition(surface.draggingUpdated(drag) == .copy)
            if cancel { drag.move(to: p, in: wheel) } else { snapshot(wheel.contentView!, "31-qing-drag") }
            precondition(surface.performDragOperation(drag) == !cancel)
            surface.draggingEnded(drag)
            pet.draggingEnded(drag)
            precondition(bag.items.count == (cancel ? 0 : 1) && ring.isIdle)
        }
        print("PASS AppKit destination callbacks from pet to wheel, quick release, center cancel, selected drop")
    }

    @MainActor func testEdition(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let w = app.workbench!
        let modules = app.modules!
        let board = w.board
        precondition(w.defaults == nil && board.name != .general)
        let water = app.reminders!
        var schedule = WaterSchedule()
        schedule.start = 0
        schedule.end = 0
        schedule.minutes = 5
        water.apply(schedule)
        w.rest.sleep(manual: true)
        w.rest.deferMessage("保留这条")
        water.fire()
        let now = Date()
        let request = PhoneInstruction(.record, choice: Kind.water.rawValue)
        try! app.storeRecord(request.record(packs: app.packs, now: now))
        precondition(water.due == now.addingTimeInterval(300))
        w.rest.wake()
        precondition(w.rest.summary == ["保留这条"])
        w.rest.sleep(manual: true)
        water.fire()
        water.fire()
        water.didDrink(at: now.addingTimeInterval(-400))
        water.didDrink(at: now.addingTimeInterval(-15))
        w.rest.wake()
        precondition(w.rest.summary == ["喝水提醒"])
        app.pet.watcher.dismiss()
        app.pet.setCapturing(true)
        water.fire()
        water.fire()
        precondition(water.pendingPresentation && water.notice.panel == nil)
        app.pet.setCapturing(false)
        precondition(!water.pendingPresentation && water.notice.panel != nil)
        app.pet.setCapturing(true)
        water.didDrink(at: Date())
        app.pet.setCapturing(false)
        precondition(!water.pendingPresentation && water.notice.panel == nil)
        print("PASS water defer, phone record, backfill and long selection")
        let ring = w.ring
        var config = ring.layout
        config.delay = 200
        ring.update(config)
        ring.modify { rules in
            var rule = RingOverrides.Rule(name: "示例应用")
            rule.tools[0] = "note"
            rules.rules["org.example"] = rule
        }
        precondition(!ring.sideButton.listening && !modules.allows(.mouseWheel))
        ring.showSettings()
        try! await Task.sleep(for: .milliseconds(220))
        snapshot(w.windows["wheelSettings"]!.contentView!, "31-wheel-settings")
        w.windows.close("wheelSettings")
        ring.preview("org.example")
        ring.finish(0)
        precondition(w.windows["note"] != nil)
        w.windows.close("note")
        let origin = NSScreen.main!.visibleFrame
        let point = NSPoint(x: origin.midX, y: origin.midY)
        let below = NSPoint(x: point.x, y: point.y - 110)
        board.clearContents()
        board.setString("example", forType: .string)
        precondition(DropKind.detect(board) == .text)
        ring.beginDrop(.text, at: point)
        ring.withdrawPendingDrop()
        precondition(ring.isIdle)
        for release in [point, NSPoint(x: point.x + 200, y: point.y), below] {
            ring.beginDrop(.text, at: point)
            try! await Task.sleep(for: .milliseconds(265))
            precondition(ring.showingDrop)
            if release == below {
                precondition(ring.dragSelection(at: release, board: board, release: false))
                snapshot(ring.panel!.contentView!, "31-wheel-drop")
            }
            let saved = ring.dragSelection(at: release, board: board, release: true)
            precondition(ring.isIdle && saved == (release == below))
            precondition(w.bag.items.count == (saved ? 1 : 0))
        }
        w.bag.clearTemporary()
        await testDragHandoff(app, board: board, snapshot: snapshot)
        modules.set(.mouseWheel, enabled: true)
        precondition(ring.beginSide(at: point) && ring.sidePending)
        ring.cancelSide()
        precondition(ring.isIdle && !ring.sideButton.listening)
        precondition(ring.beginSide(at: point))
        try! await Task.sleep(for: .milliseconds(265))
        ring.releaseSide(at: point)
        try! await Task.sleep(for: .milliseconds(75))
        precondition(ring.isIdle)
        ring.showSettings(gestures: true)
        try! await Task.sleep(for: .milliseconds(200))
        snapshot(w.windows["wheelSettings"]!.contentView!, "31-gestures")
        w.windows.close("wheelSettings")
        modules.set(.mouseWheel, enabled: false)
        modules.filter = "拖放轮盘"
        precondition(modules.matches().isSuperset(of: [.dropWheel, .wheel, .pet, .pocket]))
        modules.filter = ""
        modules.set(.wheel, enabled: false)
        modules.set(.volume, enabled: true)
        ring.showVolumeSettings()
        precondition(w.windows["volumeOptions"] != nil)
        modules.set(.volume, enabled: false)
        precondition(w.windows["volumeOptions"] == nil)
        ring.beginDrop(.text, at: point)
        precondition(ring.isIdle && w.bag.accept(board))
        modules.set(.wheel, enabled: true)
        precondition(w.bag.items.count == 1)
        w.bag.clearTemporary()
        board.setString("sensitive", forType: .init(ClipboardHistory.privateTypes.first!))
        precondition(DropKind.detect(board) == nil && !w.handleDrop(.store, board: board))
        print("PASS app overrides, drop cancel, store, protected content, legacy backpack")

        let card = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 240, pixelsHigh: 120, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: card)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: card.size).fill()
        NSGraphicsContext.restoreGraphicsState()
        board.clearContents()
        board.setData(card.representation(using: .png, properties: [:]), forType: .png)
        precondition(w.handleDrop(.mask, board: board))
        let editor = app.capture.editors.last!
        precondition(editor.canvas.tool == .mask && w.bag.items.isEmpty)
        editor.canvas.append(
            .init(tool: .mask, color: .red, thickness: 2, points: [.init(x: 70, y: 20), .init(x: 170, y: 85)]))
        snapshot(editor.contentView!, "31-file-drag")
        let cache = app.capture.attachments
        let output = try! editor.dragHandle.picture!()!
        let file = try! cache.stage(output)
        let check = NSBitmapImageRep(data: try! Data(contentsOf: file))!
        precondition(check.colorAt(x: 115, y: 65)!.usingColorSpace(.deviceRGB)!.redComponent < 0.01)
        precondition(check.colorAt(x: 15, y: 65)!.usingColorSpace(.deviceRGB)!.redComponent > 0.99)
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.writeObjects([PocketItem(payload: .file(file)).writer])
        precondition(pb.string(forType: .fileURL) != nil && pb.data(forType: .png) == nil)
        precondition(w.bag.accept(pb) && w.bag.items.first?.fileURL == nil)
        modules.set(.attachment, enabled: false)
        precondition(cache.idle && !FileManager.default.fileExists(atPath: file.path))
        precondition((try! w.pocketImage(w.bag.items[0])).pixelsWide == 240)
        w.bag.clearTemporary()
        precondition(editor.dragHandle.isHidden && (try! editor.dragHandle.picture!()) == nil)
        modules.set(.attachment, enabled: true)
        let studio = StudioModel(w, .compress, image: check.cgImage)
        studio.target = "8"
        await studio.process()
        let jpeg = try! studio.attachment()!
        let compressed = try! cache.stage(jpeg)
        precondition(compressed.pathExtension == "jpg" && jpeg.bytes.count <= 8192)
        precondition((try! Data(contentsOf: compressed)) == jpeg.bytes)
        precondition(w.bag.store(.file(compressed)) && w.bag.items.first?.fileURL == nil)
        cache.sweep(now: Date().addingTimeInterval(960))
        precondition((try! w.pocketImage(w.bag.items[0])).pixelsWide > 0)
        w.bag.clearTemporary()
        precondition(cache.idle && !FileManager.default.fileExists(atPath: file.path))
        editor.close()
        print("PASS actual file URL, PNG opaque mask pixels, compressed JPEG bytes and cleanup")
        let rules = w.inputRules
        let sample = "org.example.writer"
        rules.put(sample, .init(name: "写作工具", source: "", last: "abc"))
        rules.remember("pinyin", for: sample)
        precondition(rules.desired(sample) == "pinyin" && rules.desired("other") == nil)
        rules.put("org.example.code", .init(name: "代码编辑器", source: "com.apple.keylayout.ABC"))
        rules.remember("pinyin", for: "org.example.code")
        precondition(rules.desired("org.example.code") == "com.apple.keylayout.ABC")
        modules.set(.inputRules, enabled: false)
        precondition(rules.desired(sample) == nil && !rules.observing)
        modules.set(.inputRules, enabled: true)
        precondition(rules.desired(sample) == "pinyin")
        rules.show()
        try! await Task.sleep(for: .milliseconds(180))
        snapshot(w.windows["inputRules"]!.contentView!, "31-input")
        w.windows.close("inputRules")
        print("PASS input rules, manual memory, fixed rule and module suspend")
        modules.set(.awake, enabled: true)
        w.duty.quiet = true
        w.duty.demo(.working)
        precondition(w.duty.power.idle)
        w.duty.receive(.init(agent: .build, session: "compile-test", phase: .working))
        w.duty.receive(.init(agent: .codex, session: "task-test", phase: .thinking))
        precondition(w.duty.power.jobs == 2)
        w.duty.show()
        try! await Task.sleep(for: .milliseconds(190))
        snapshot(w.windows["duty"]!.contentView!, "31-awake")
        w.duty.receive(.init(agent: .build, session: "compile-test", phase: .waiting))
        precondition(w.duty.power.jobs == 1)
        w.duty.receive(.init(agent: .codex, session: "task-test", phase: .failed))
        precondition(w.duty.power.idle)
        w.duty.receive(.init(agent: .codex, session: "task-test", phase: .working))
        modules.set(.duty, enabled: false)
        precondition(!modules.allows(.awake) && w.duty.power.idle)
        modules.set(.duty, enabled: true)
        precondition(modules.allows(.awake))
        modules.set(.awake, enabled: false)
        print("PASS power leases without system requests, demo ignored, parent module releases")
        if ProcessInfo.processInfo.environment["LP_PROBE_AWAKE"] == "1" {
            let suite = "local.wkbuddy.awake-test." + UUID().uuidString
            let prefs = UserDefaults(suiteName: suite)!
            defer { prefs.removePersistentDomain(forName: suite) }
            let probe = TaskAwake(prefs)
            defer { probe.stop() }
            probe.pluggedOnly = false
            var test = DutyBoard()
            let pulse = DutyPulse(agent: .build, session: "probe", phase: .working)
            test.receive(pulse)
            probe.configure(true, board: test)
            let acquired = probe.status.hasPrefix("保持唤醒")
            probe.cancelCurrent()
            precondition(acquired && probe.idle)
            print("PASS IOKit idle system sleep assertion acquired and released in process")
        }
        let drawer = w.drawer
        w.showNote()
        let note = w.windows["note"]
        let oldFrame = note!.frame
        let option = drawer.candidates.first(where: { $0.window === note })!
        drawer.park(option, side: .right)
        let tab = drawer.tabs.first!
        precondition(!note!.isVisible && tab.panel.isVisible)
        tab.unfold(fixed: false)
        precondition(note!.isVisible && !tab.latched)
        tab.toggle()
        precondition(tab.latched)
        tab.toggle()
        precondition(!note!.isVisible && !tab.latched)
        drawer.show()
        try! await Task.sleep(for: .milliseconds(180))
        snapshot(w.windows["drawer"]!.contentView!, "31-drawer")
        app.pet.setCapturing(true)
        precondition(!tab.panel.isVisible)
        app.pet.setCapturing(false)
        precondition(tab.panel.isVisible)
        modules.set(.drawer, enabled: false)
        precondition(note!.isVisible && !tab.panel.isVisible && drawer.tabs.isEmpty && note!.frame == oldFrame)
        modules.set(.drawer, enabled: true)
        drawer.park(option, side: .left)
        drawer.tabs.first!.unfold(fixed: true)
        drawer.visibility(conceal: true)
        modules.set(.drawer, enabled: false)
        precondition(!note!.isVisible && drawer.tabs.isEmpty)
        drawer.visibility(conceal: false)
        precondition(note!.isVisible && note!.frame == oldFrame)
        modules.set(.drawer, enabled: true)
        drawer.park(option, side: .left)
        w.windows.close("note")
        precondition(drawer.tabs.isEmpty)
        print("PASS edge park/peek/latch, capture hide, restoration, window cleanup")
        print("Topology", PartnerModule.allCases.count, "modules,", app.toolbox.items.count, "tool IDs")
        precondition(w.reader.idle && w.player.target == nil && w.quickLog.voice.idle)
        precondition(!w.player.selectFromPhone("arbitrary") && !w.player.toggle())
        precondition(!w.reader.command("start"))
        w.reader.afterDelay()
        precondition(!w.reader.idle)
        modules.set(.reading, enabled: false)
        precondition(w.reader.idle)
        modules.set(.reading, enabled: true)
        for kind in PlaybackApp.allCases {
            let script = kind.script(pauseOnly: true)
            precondition(!script.contains("playpause") && script.contains("is not running"))
        }
        for id in ["player", "readingSettings", "countdown", "quickLog", "modules"] {
            app.toolbox.run(id)
            try! await Task.sleep(for: .milliseconds(220))
            snapshot(w.windows[id]!.contentView!, "31-" + id)
            w.windows.close(id)
        }
        let job = w.countdown
        precondition(!job.begin("restore", minutes: 0) && !job.begin("bogus", minutes: 15))
        precondition(job.begin("pauseScreen", minutes: 5))
        precondition(!job.begin("restore", minutes: 1))
        modules.set(.live, enabled: false)
        precondition(!job.running && job.deadline == nil)
        modules.set(.live, enabled: true)
        let safe = Routine(title: "组合计时测试", steps: [.greet])
        precondition(w.routines.save(safe) == nil)
        precondition(job.begin(safe.id, minutes: 3))
        job.fire()
        precondition(job.message.contains("已到时") && !job.running)
        precondition(job.begin(safe.id, minutes: 3))
        w.routines.remove(safe.id)
        precondition(!job.running)
        job.saveQuick("stopReading")
        var timerLayout = w.ring.layout
        timerLayout.slots[0] = "countdown"
        timerLayout.petHold = true
        w.ring.update(timerLayout)
        w.ring.pressPet(at: point)
        try! await Task.sleep(for: .milliseconds(265))
        let up = NSPoint(x: point.x, y: point.y + 100)
        precondition(w.ring.panel?.ignoresMouseEvents == true)
        precondition(w.ring.selectFromPet(at: up, release: false))
        precondition(w.ring.panel?.ignoresMouseEvents == false)
        precondition(w.ring.selectFromPet(at: point, release: false) && w.ring.panel?.ignoresMouseEvents == true)
        precondition(w.ring.selectFromPet(at: up, release: false))
        let wheelEvent = CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)!
        NSApp.sendEvent(NSEvent(cgEvent: wheelEvent)!)
        snapshot(w.ring.panel!.contentView!, "31-wheel-timer")
        let originalMinutes = job.minutes
        precondition(w.ring.selectFromPet(at: up, release: true) && job.running)
        precondition(job.minutes != originalMinutes && Countdown.durations.contains(job.minutes))
        job.show()
        try! await Task.sleep(for: .milliseconds(200))
        snapshot(w.windows["countdown"]!.contentView!, "31-timer-active")
        modules.set(.routines, enabled: false)
        precondition(!job.running && w.windows["countdown"] == nil)
        modules.set(.routines, enabled: true)
        print("PASS timer scope, snapshot revalidation, wheel and dependent module shutdown")
        let day = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let initial = try! app.ledger.entries(on: day)
        let log = w.quickLog
        board.clearContents()
        board.setString("午饭 ¥26.50", forType: .string)
        precondition(w.handleDrop(.log, board: board) && log.drafts.first?.amount == "26.50")
        precondition(!log.commit())
        w.windows.close("quickLog")
        precondition((try! app.ledger.entries(on: day)) == initial && log.drafts.isEmpty && log.voice.idle)
        let date = try! RecordTime.resolve("10:52", on: day)
        try! app.storeRecord(Entry(kind: .smoking, date: date, note: "原备注"))
        log.show("早上九点一支，午饭 26 元", day: day)
        precondition(log.drafts.count == 2 && !log.commit())
        let old = log.candidates(log.drafts[0]).first!
        log.drafts[0].retime = old
        try! await Task.sleep(for: .milliseconds(240))
        snapshot(w.windows["quickLog"]!.contentView!, "31-log")
        log.drafts[1].clock = "12:05"
        precondition(log.commit())
        let rows = try! app.ledger.entries(on: day)
        precondition(rows.count == initial.count + 2 && rows[0].cents == 2600)
        precondition(rows[1].id == old.id && Dates.time(rows[1].date) == "09:00" && rows[1].note == "原备注")
        app.undoRecord()
        precondition((try! app.ledger.entries(on: day)) == [old] + initial)
        log.show("午饭 18 元", day: day)
        log.drafts[0].clock = "12:01"
        try! app.storeRecord(Entry(kind: .expense, date: day, cents: 1800))
        precondition(!log.commit() && log.message.contains("变化"))
        modules.set(.quickLog, enabled: false)
        precondition(log.voice.idle && log.history.isEmpty && w.windows["quickLog"] == nil)
        modules.set(.quickLog, enabled: true)
        print("PASS draft preview, retime-not-add, cancel, stale preview, batch undo and microphone idle")
        let extra: [PartnerModule] = [
            .dropWheel, .appWheel, .mouseWheel, .attachment, .inputRules, .drawer, .awake,
            .volume, .player, .reading, .countdown, .quickLog, .dictation,
        ]
        for _ in 0..<20 {
            for m in extra {
                modules.set(m, enabled: false)
                precondition(!modules.allows(m))
                modules.set(m, enabled: true)
                precondition(modules.allows(m))
            }
            precondition(w.reader.idle && w.duty.power.idle && w.ring.isIdle && !w.ring.sideButton.listening)
            precondition(!w.inputRules.observing && !job.running && w.drawer.tabs.isEmpty && w.quickLog.voice.idle)
            precondition(app.capture.attachments.idle && w.windows.panels.isEmpty)
        }
        print("PASS 20 rounds of all 13 new module switches")
    }
#endif
