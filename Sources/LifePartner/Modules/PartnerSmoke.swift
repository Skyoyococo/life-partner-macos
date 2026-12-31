#if DEBUG
    import AppKit
    import BuddyCore

    // Send events only to the temporary pet panel. Never move the user's pointer or send a global click.
    @MainActor private func testPetWheel(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let w = app.workbench!
        let pet = app.pet!
        let window = pet.panel!
        let view = pet.view!
        let previous = w.ring.layout
        let click = view.clicked
        let original = pet.settings
        var taps: [Int] = []
        view.clicked = { taps.append($0) }
        defer {
            view.clicked = click
            pet.apply(original)
            w.ring.update(previous)
        }
        var layout = previous
        layout.hold = false
        layout.delay = 200
        w.ring.update(layout)
        let initial = window.frame
        let start = NSPoint(x: initial.midX, y: initial.midY)
        func mouse(_ type: NSEvent.EventType, at point: NSPoint) {
            let event = NSEvent.mouseEvent(
                with: type, location: window.convertPoint(fromScreen: point), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            window.sendEvent(event)
        }
        func waitForHold() async { try! await Task.sleep(for: .milliseconds(295)) }
        func hold() async -> NSPoint {
            mouse(.leftMouseDown, at: start)
            mouse(.leftMouseDragged, at: NSPoint(x: start.x + 2, y: start.y))
            precondition(w.ring.panel == nil)
            await waitForHold()
            guard let panel = w.ring.panel else { preconditionFailure("Missing pet wheel") }
            precondition(panel.isVisible && panel.ignoresMouseEvents && window.frame == initial)
            let glass = panel.contentView as! NSVisualEffectView
            precondition(glass.maskImage != nil && glass.blendingMode == .behindWindow && glass.state == .active)
            return NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        }
        precondition(view.toolTip?.contains("长按打开轮盘") == true)
        let center = await hold()
        weak let released = w.ring.panel
        let note = NSPoint(x: center.x - 88, y: center.y - 51)
        mouse(.leftMouseDragged, at: note)
        snapshot(w.ring.panel!.contentView!, "v3-wheelPet")
        mouse(.leftMouseUp, at: note)
        precondition(w.windows["note"] != nil && w.ring.panel == nil && window.frame == initial)
        w.windows.close("note")
        await waitForHold()
        precondition(released == nil && w.ring.isIdle)

        // At the default lower-right position the wheel shifts into the visible screen.
        layout.slots = Array(repeating: "note", count: 6)
        w.ring.update(layout)
        _ = await hold()
        mouse(.leftMouseUp, at: start)
        precondition(w.ring.panel == nil && w.windows["note"] == nil)
        let cancel = await hold()
        mouse(.leftMouseDragged, at: note)
        mouse(.leftMouseDragged, at: cancel)
        mouse(.leftMouseUp, at: cancel)
        precondition(w.ring.panel == nil && w.windows["note"] == nil)
        _ = await hold()
        mouse(.leftMouseUp, at: NSPoint(x: center.x - 185, y: center.y))
        precondition(w.ring.isIdle && w.windows["note"] == nil)
        _ = await hold()
        pet.setCapturing(true)
        pet.setCapturing(false)
        mouse(.leftMouseUp, at: note)
        precondition(w.ring.panel == nil && w.windows["note"] == nil)
        _ = await hold()
        app.modules.set(.wheel, enabled: false)
        mouse(.leftMouseUp, at: note)
        precondition(w.ring.panel == nil && view.toolTip?.contains("长按打开轮盘") == false)
        mouse(.leftMouseDown, at: start)
        await waitForHold()
        precondition(w.ring.panel == nil)
        mouse(.leftMouseUp, at: start)
        try! await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.15))
        precondition(taps == [1])
        taps.removeAll()
        app.modules.set(.wheel, enabled: true)
        mouse(.leftMouseDown, at: start)
        pet.setTemporarilyHidden(true)
        pet.setTemporarilyHidden(false)
        await waitForHold()
        precondition(w.ring.panel == nil && w.windows["note"] == nil && taps.isEmpty)
        let offset = NSPoint(x: start.x - 24, y: start.y)
        mouse(.leftMouseDown, at: start)
        mouse(.leftMouseDragged, at: offset)
        await waitForHold()
        mouse(.leftMouseUp, at: offset)
        precondition(w.ring.panel == nil && window.frame.minX == initial.minX - 24)
        layout.petHold = false
        layout.hold = true
        w.ring.update(layout)
        mouse(.leftMouseDown, at: offset)
        await waitForHold()
        precondition(w.ring.panel == nil)
        mouse(.leftMouseUp, at: offset)
        try! await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.15))
        precondition(taps == [1] && w.windows["note"] == nil)
        app.toolbox.beginPress("summon")
        await waitForHold()
        precondition(w.ring.panel?.ignoresMouseEvents == false)
        w.ring.cancel()
        app.toolbox.finishPress("summon")
        w.ring.toggle()
        let direct = w.ring.panel!
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            direct.sendEvent(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: direct.frame.width / 2, y: direct.frame.height / 2 + 102),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: direct.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        precondition(w.ring.isIdle && w.windows["note"] != nil)
        w.windows.close("note")
        print(
            "PASS AppKit pet hold, slide to note, edge and center cancel, early drag, interrupts and independent switches"
        )
    }

    @MainActor func testPartner(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let w = app.workbench!
        let box = app.toolbox!
        let modules = app.modules!
        precondition(w.root == nil && app.clipboard.board.name != .general)
        func wait(_ ms: Int = 270) async { try! await Task.sleep(for: .milliseconds(ms)) }
        func snap(_ key: String, as title: String? = nil) async {
            await wait()
            guard let view = w.windows[key]?.contentView else { preconditionFailure("No panel " + key) }
            snapshot(view, "v3-" + (title ?? key))
        }
        for t in box.items where t.id != "modules" { precondition(PartnerModule.owner(of: t.id) != nil, t.id) }
        var s = PetSettings()
        s.character = "qing"
        s.animate = false
        app.pet.apply(s)
        app.clipboard.setEnabled(true)
        precondition(app.clipboard.monitoring && box.available("clipboard"))
        box.run("modules")
        await snap("modules")
        modules.filter = "连续粘贴"
        precondition(modules.matches().isSuperset(of: [.clipboard, .queue]))
        modules.filter = "翻译"
        precondition(modules.matches().contains(.language))
        modules.filter = ""
        modules.set(.clipboard, enabled: false)
        precondition(
            !app.clipboard.monitoring && !box.available("clipboard")
                && !box.snapshot.items.contains(where: { $0.id == "clipboard" }))
        precondition(!box.allowed("rememberClip"))
        modules.set(.clipboard, enabled: true)
        precondition(app.clipboard.monitoring && box.available("clipboard"))
        app.clipboard.setEnabled(false)
        weak let pet = app.pet.view
        modules.set(.pet, enabled: false)
        await wait()
        precondition(app.pet.panel == nil && pet == nil)
        modules.set(.pet, enabled: true)
        precondition(app.pet.view != nil)
        w.windows.close("modules")
        for id in ["wheelSettings", "audio", "duty", "adaptive"] {
            box.run(id)
            await snap(id)
            w.windows.close(id)
        }
        box.beginPress("summon")
        await wait(420)
        precondition(w.ring.panel != nil)
        weak let ring = w.ring.panel
        snapshot(w.ring.panel!.contentView!, "v3-wheel")
        w.ring.finish(4)
        box.finishPress("summon")
        precondition(w.windows["note"] != nil && w.ring.panel == nil)
        w.windows.close("note")
        await wait()
        precondition(ring == nil)
        await testPetWheel(app, snapshot: snapshot)
        for phase in DutyPhase.allCases {
            w.duty.demo(phase)
            precondition(app.pet.view?.job == (phase == .ended ? nil : phase))
            await wait(55)
            snapshot(app.pet.view!, "v3-qing-" + phase.rawValue)
            if phase == .waiting {
                precondition(app.pet.assignment.panel != nil)
                snapshot(app.pet.assignment.body!, "v3-bubble")
            }
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(atPath: file.path + ".lock") }
        let reader = DutyPipe()
        let pulse = DutyPulse(agent: .codex, session: UUID().uuidString, phase: .waiting)
        try! reader.start(file) { w.duty.receive($0) }
        do {
            try DutyPipe().start(file) { _ in }
            preconditionFailure("Second listener")
        } catch {}
        let sender = open(file.path, O_WRONLY | O_NONBLOCK)
        precondition(sender >= 0)
        let data = try! JSONEncoder().encode(pulse) + Data([10])
        _ = data.withUnsafeBytes { Darwin.write(sender, $0.baseAddress, $0.count) }
        close(sender)
        await wait()
        precondition(w.duty.board.waiting.first?.pulse == pulse)
        reader.stop()
        precondition(!FileManager.default.fileExists(atPath: file.path))
        modules.set(.duty, enabled: false)
        precondition(w.duty.board.items.isEmpty && app.pet.view?.job == nil && app.pet.assignment.panel == nil)
        modules.set(.duty, enabled: true)
        precondition(!w.sound.observing && !w.phone.running && app.handRemote.mode == nil)
        w.sound.exerciseReadOnlyListener()
        modules.set(.audio, enabled: false)
        precondition(!w.sound.observing)
        modules.set(.audio, enabled: true)
        print("PASS real output listener registration and removal (read only)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = w.downloads
        try! Data([0]).write(to: folder.appendingPathComponent("旧文件"))
        inbox.start(folder)
        for _ in 0..<50 where !inbox.ready { await wait(100) }
        precondition(inbox.ready && inbox.arrivals.isEmpty)
        for name in ["草图.part", "周报.pdf", "发给同事.zip", "灵感.png", "sample.txt"] {
            try! Data(repeating: 5, count: 8614).write(to: folder.appendingPathComponent(name))
        }
        for _ in 0..<90 where inbox.arrivals.count != 4 { await wait(100) }
        precondition(inbox.arrivals.count == 4 && app.pet.delivery.panel != nil)
        box.run("downloads")
        await snap("downloads")
        let example = inbox.arrivals.first(where: { $0.url.pathExtension == "txt" })!
        inbox.act(.bag, example)
        precondition(w.bag.items.first?.fileURL == example.url)
        modules.set(.downloads, enabled: false)
        precondition(!inbox.running && inbox.arrivals.isEmpty && w.windows["downloads"] == nil)
        precondition(FileManager.default.fileExists(atPath: example.url.path))
        modules.set(.downloads, enabled: true)
        w.bag.clearTemporary()
        print("PASS folder baseline, temporary file ignored, batched arrivals, bag and stop")
        let desk = w.desk
        w.showNote()
        let note = w.windows["note"]!
        let saved = note.frame
        w.openBag()
        box.run("desk")
        desk.name = "周一 · 阅读和写代码"
        desk.note = "接着整理下午的评审意见"
        desk.links = "https://developer.apple.com/"
        desk.save()
        while desk.busy { await wait(40) }
        precondition(desk.rows.count == 1 && desk.rows.first?.slots.count == 2)
        await snap("desk")
        note.setFrameOrigin(CGPoint(x: saved.minX + 45, y: saved.minY - 45))
        let moved = note.frame
        desk.restore(desk.rows[0])
        while desk.busy { await wait(40) }
        precondition(abs(note.frame.minX - saved.minX) < 2 && abs(note.frame.minY - saved.minY) < 2)
        desk.undoChanges()
        while desk.busy { await wait(40) }
        precondition(abs(note.frame.minX - moved.minX) < 2)
        w.windows.close("desk")
        precondition(desk.rows.isEmpty)
        w.windows.close("note")
        w.windows.close("bag")
        box.run("desk")
        precondition(desk.rows.count == 1)
        desk.restore(desk.rows[0])
        while desk.busy { await wait(40) }
        precondition(w.windows["bag"] != nil && w.windows["note"] != nil)
        desk.remove(desk.rows[0])
        w.windows.close("desk")
        w.windows.close("note")
        w.windows.close("bag")
        print("PASS desk round-trip, restore, undo, reopen local panels")
        // Reopen an archived pin from disk, then make sure deleting its preset
        // removes the archived copy without touching other files.
        let archive = DeskShelf(app, root: folder)
        archive.includeApps = false
        let pin = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 175, pixelsHigh: 88, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)!
        memset(pin.bitmapData!, 0xff, pin.bytesPerRow * pin.pixelsHigh)
        app.capture.edit(pin, pinned: true)
        archive.show()
        archive.saveImages = true
        archive.save()
        while archive.busy { await wait(30) }
        precondition(archive.rows.count == 1 && archive.rows[0].pins.count == 1)
        let pins = folder.appendingPathComponent("DeskPins")
        let savedPins = try! FileManager.default.contentsOfDirectory(at: pins, includingPropertiesForKeys: nil)
        precondition(savedPins.count == 1)
        app.capture.editors.last?.close()
        w.windows.close("desk")
        archive.show()
        archive.restore(archive.rows[0])
        while archive.busy { await wait(30) }
        precondition(app.capture.editors.count == 1 && app.capture.editors.last?.canvas.pinned == true)
        archive.remove(archive.rows[0])
        precondition(!FileManager.default.fileExists(atPath: savedPins[0].path))
        app.capture.editors.last?.close()
        w.windows.close("desk")
        print("PASS private on-disk pinned image, reopen, restore and removal")
        let q = w.queue
        let h = app.clipboard!
        let pb = w.board
        h.setEnabled(true)
        h.clear()
        for value in ["周一交付", "联系方式", "分组 B"] {
            copyText(value, to: pb)
            h.checkNow()
        }
        q.add("周一交付")
        q.add("联系方式")
        q.add("分组 B")
        q.move(1, 1)
        precondition(q.items == ["周一交付", "分组 B", "联系方式"])
        q.show()
        await snap("queue")
        w.windows.close("queue")
        q.advance {
            precondition(pb.string(forType: .string) == "周一交付" && h.allowedPhoneText() == nil)
            return true
        }
        precondition(h.pasting && q.items.count == 2)
        await wait(520)
        precondition(pb.string(forType: .string) == "分组 B" && !h.pasting)
        q.putBack()
        precondition(q.items.first == "周一交付")
        q.advance { return false }
        precondition(q.items.count == 3 && pb.string(forType: .string) == "分组 B")
        q.advance { return true }
        copyText("新的用户复制", to: pb)
        await wait(550)
        precondition(pb.string(forType: .string) == "新的用户复制")
        h.delete("联系方式")
        precondition(q.items == ["分组 B"])
        q.toggleCollect()
        copyText("新入队", to: pb)
        h.checkNow()
        precondition(q.items.last == "新入队")
        h.setEnabled(false)
        precondition(!q.collect)
        h.setEnabled(true)
        pb.clearContents()
        pb.setData(Data([1, 2, 3]), forType: .png)
        let beforeImage = pb.changeCount
        q.advance { preconditionFailure("an image should not be staged") }
        precondition(beforeImage == pb.changeCount)
        copyText("原有内容", to: pb)
        q.advance { return true }
        h.suspended = true
        precondition(!h.pasting && pb.string(forType: .string) == "原有内容")
        h.suspended = false
        h.clear()
        precondition(q.items.isEmpty && !q.collect)
        copyText("模拟", to: pb)
        h.checkNow()
        q.add("模拟")
        modules.set(.queue, enabled: false)
        precondition(q.items.isEmpty && h.openQueue == nil && !box.available("pasteNext") && h.monitoring)
        modules.set(.queue, enabled: true)
        precondition(box.available("pasteNext"))
        h.clear()
        h.setEnabled(false)
        print("PASS queue, reorder, restore, intervening copy, clear, revoke")
        let replay = w.replay
        _ = replay.accept("One step at a time.", "一步一步来。", stream: "test", toChinese: true)
        let token = replay.accept("We have a deal.", "", stream: "test", toChinese: true)
        replay.translated("一言为定。", for: token)
        _ = replay.accept("Double-check the details.", "再核对一下细节。", stream: "test", toChinese: true)
        box.run("replay")
        await snap("replay")
        precondition(replay.tape.rows.count == 3)
        let sentence = replay.tape.rows[1]
        replay.star(sentence)
        precondition(app.language.library.deck.find(sentence.english)?.favorite == true)
        modules.set(.subtitles, enabled: false)
        precondition(!modules.allows(.replay) && replay.tape.rows.isEmpty && w.windows["replay"] == nil)
        modules.set(.subtitles, enabled: true)
        precondition(modules.allows(.replay))
        print("PASS replay, translations, star and subtitle shutdown")
        let pauses = w.interruptions
        box.run("interruptions")
        let point = BreakPoint(
            "test", label: "预览", position: CGPoint(x: 0.7, y: 0.51), selection: "看完第三章", note: "对照一下插图里的颜色",
            minutes: 5)
        precondition(pauses.append(point))
        precondition(pauses.append(BreakPoint("test2", label: "编辑器", note: "接着写自动化测试")))
        await snap("interruptions")
        precondition(pauses.timer != nil && pauses.entries.count == 2)
        modules.set(.interruption, enabled: false)
        precondition(pauses.entries.isEmpty && pauses.timer == nil)
        modules.set(.interruption, enabled: true)
        precondition(pauses.entries.isEmpty && pauses.timer != nil)
        pauses.show()
        pauses.change(point) { $0.until = Date().addingTimeInterval(-3) }
        await wait(700)
        precondition(pauses.timer == nil && app.pet.checkpoint.panel != nil)
        pauses.stop()
        w.windows.close("interruptions")
        print("PASS interruptions: unload, re-arm, one-shot checkpoint")
        weak let gamePanel: DeskPanel? = {
            box.run("games")
            return w.windows["games"]
        }()
        weak let game = w.arcade.run
        precondition(game != nil)
        game?.play()
        await snap("games", as: "game-snake")
        precondition(game?.hasTimer == true)
        w.duty.demo(.waiting)
        precondition(game?.playing == false && game?.hasTimer == false)
        w.duty.demo(.ended)
        for mode in [ArcadeGame.merge, .flash, .pairs, .guess] {
            game?.choose(mode)
            game?.play()
            switch mode {
            case .merge:
                game?.move(.right)
                game?.move(.up)
                game?.move(.left)
            case .flash: game?.react()
            case .pairs: game?.pick(1)
            case .guess:
                for c in "LIGHT" { game?.letter(String(c)) }
                game?.letter("↩")
            default: break
            }
            await snap("games", as: "game-" + mode.id)
            w.taskCompleted()
            precondition(game?.hasTimer == false && game?.playing == false)
        }
        modules.set(.games, enabled: false)
        await wait(650)
        precondition(gamePanel == nil && game == nil && w.arcade.run == nil)
        modules.set(.games, enabled: true)
        print("PASS all five games, task pause, timer and view release")
        let earnings = w.earnings
        box.run("earnings")
        await snap("earnings", as: "salary")
        w.windows.close("earnings")
        var sample = PaySettings()
        sample.plan.amount = 1_200_000
        sample.plan.weekdays = Set(1...7)
        sample.goals = [WishGoal(title: "降噪耳机", price: 158000, saved: 67900)]
        try! earnings.save(sample)
        try! app.ledger.save(Entry(kind: .expense, cents: 2980))
        box.run("earnings")
        await snap("earnings")
        let view = try! ReportData(
            period: .day, anchor: Date(), ledger: app.ledger, log: w.activity.snapshot(), pay: sample)
        let plain = try! ReportData(period: .day, anchor: Date(), ledger: app.ledger, log: w.activity.snapshot())
        precondition(!plain.rows.contains { $0.id.hasPrefix("pay.") } && view.rows.count == plain.rows.count + 4)
        box.run("receipt")
        await snap("receipt")
        modules.set(.receipt, enabled: false)
        precondition(w.windows["earnings"] == nil && !modules.allows(.earnings))
        modules.set(.receipt, enabled: true)
        let persisted = try! earnings.load()
        precondition(persisted == sample)
        print("PASS earnings profile restoration, opt-in ticket, module dependency")
        await testJournal(app, snapshot: snapshot)
        let allIDs = Set(box.activeItems.map(\.id))
        let storedKeys = box.snapshot.items.map(\.shortcut)
        for mode in PartnerModule.allCases { modules.set(mode, enabled: false) }
        await wait()
        precondition(box.activeItems.map(\.id) == ["modules"] && box.snapshot.items.count == 1)
        precondition(!h.monitoring && !w.activity.enabled && w.ring.panel == nil && w.interruptions.timer == nil)
        precondition(app.pet.panel == nil && app.capture.live.count == 0 && app.capture.editors.isEmpty)
        precondition(
            app.smokingGoal.menu().items.first?.isEnabled == false
                && app.reminders.menu().items.first?.isEnabled == false)
        precondition(w.windows.panels.isEmpty && !w.duty.running && !w.phone.running && !w.sound.observing)
        precondition(
            w.downloads.running == false && w.arcade.run == nil && w.memory.session == nil && !w.queue.collect)
        box.run("pasteNext")
        precondition(w.windows["modules"] != nil && w.windows["queue"] == nil)
        w.windows.close("modules")
        for mode in PartnerModule.allCases.reversed() { modules.set(mode, enabled: true) }
        await wait()
        precondition(allIDs == Set(box.activeItems.map(\.id)) && storedKeys == box.snapshot.items.map(\.shortcut))
        print("PASS all module off/on, no background listeners and original bindings")
        print("PASS modules, shortcut restoration, wheel, pet status, bounded event pipe and audio defaults")
    }
    @MainActor func testJournal(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let w = app.workbench!
        let box = app.toolbox!
        let modules = app.modules!
        let h = app.clipboard!
        let pb = w.board
        precondition(w.root == nil && pb.name != .general)
        func wait(_ ms: Int = 270) async { try! await Task.sleep(for: .milliseconds(ms)) }
        box.run("memory")
        weak let search = w.memory.session
        weak let searchPanel = w.windows["memory"]
        weak let searchView = searchPanel?.contentView
        let reader = search!.db
        await wait()
        precondition(search != nil)
        let idea = MemoryNote(
            "周一的交付清单", body: "检查工作现场存档与截图取字，下午把结果整理好。", tags: "计划 小青", origin: .note, pinned: true)
        search?.update(.save(idea))
        await wait()
        search?.update(.save(.init("灵感", body: "One step at a time.\n一步一步来。", tags: "中英", origin: .caption)))
        await wait()
        precondition(search?.hits.count == 2 && search?.fts == true)
        let connected = await reader.isConnected
        precondition(connected)
        await wait()
        snapshot(searchPanel!.contentView!, "v3-memory")
        search?.request.query = "工作现场"
        await wait(460)
        precondition(search?.hits.count == 1 && search?.hits.first?.id == idea.id)
        _ = w.replay.accept("Plan a break", "休息一会儿", stream: "demo", toChinese: true)
        search?.request = MemorySearch(query: "休息", source: .caption, temporary: true)
        await wait(480)
        precondition(search?.hits.count == 1 && search?.selected?.origin == .caption)
        modules.set(.replay, enabled: false)
        await wait()
        precondition(search?.hits.isEmpty == true)
        modules.set(.replay, enabled: true)
        search?.request = MemorySearch()
        await wait(400)
        precondition(search?.hits.count == 2)
        h.setEnabled(true)
        copyText("临时示例内容", to: pb)
        h.checkNow()
        search?.request = MemorySearch(source: .clip, temporary: true)
        await wait(400)
        precondition(search?.hits.count == 1)
        h.clear()
        precondition(search?.hits.isEmpty == true && search?.selected == nil)
        copyText("需要确认后再保存", to: pb)
        h.checkNow()
        box.run("rememberClip")
        await wait(450)
        precondition(search?.editor?.body == "需要确认后再保存" && w.windows["memory"]?.attachedSheet != nil)
        search?.editor = nil
        for _ in 0..<80 where searchPanel?.attachedSheet != nil { await wait(50) }
        precondition(searchPanel?.attachedSheet == nil, "Journal editor failed to dismiss")
        h.clear()
        h.setEnabled(false)
        modules.set(.memory, enabled: false)
        precondition(!modules.allows(.memory) && w.windows["memory"] == nil && w.memory.session == nil)
        // Check release of data and views *before* another app event. On a
        // sleeping display a task-driven test has no subsequent user event
        // to drain AppKit's pool for the previous key window.
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<60 where searchView != nil { await wait(50) }
        let stillConnected = await reader.isConnected
        precondition(!stillConnected && searchView == nil)
        precondition(search?.hits.isEmpty != false && search?.selected == nil && search?.editor == nil)
        if let event = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)
        {
            NSApp.postEvent(event, atStart: false)
        }
        for _ in 0..<60 {
            if search == nil && searchPanel == nil { break }
            await wait(50)
        }
        print(
            "Journal released", search == nil, searchPanel == nil, searchView == nil,
            "after", ProcessInfo.processInfo.systemUptime - start)
        precondition(search == nil && searchPanel == nil && searchView == nil)
        modules.set(.memory, enabled: true)
        print("PASS journal: FTS + live lookup, privacy, disconnect and release")
    }
#endif
