#if DEBUG
    import AppKit
    import BuddyCore

    // Exercise the actual AppKit controls against an in-memory ledger. No production records are loaded.
    @MainActor func runSmokeTest(app: AppDelegate, directory: String) {
        func click(_ card: RecordCard, twice: Bool = false) {
            let window = card.window!
            let point = card.convert(NSPoint(x: card.bounds.midX, y: card.bounds.midY), to: nil)
            for count in 1...(twice ? 2 : 1) {
                func event(_ type: NSEvent.EventType) -> NSEvent {
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: count, clickCount: count,
                        pressure: type == .leftMouseDown ? 1 : 0)!
                }
                // NSButton tracks its own mouse-up inside mouseDown.
                let down = event(.leftMouseDown)
                NSApp.postEvent(event(.leftMouseUp), atStart: true)
                window.sendEvent(down)
            }
        }
        func waitForClicks() async {
            try! await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.3))
        }
        func snapshot(_ view: NSView, _ name: String) {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            let rect = view.bounds
            let bitmap = view.bitmapImageRepForCachingDisplay(in: rect)!
            view.cacheDisplay(in: rect, to: bitmap)
            let file = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try! bitmap.representation(using: .png, properties: [:])!.write(to: file)
        }
        Task { @MainActor in
            if ProcessInfo.processInfo.environment["LP_COMPANION"] == "1" {
                await testCompanions(app, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if let guide = ProcessInfo.processInfo.environment["LP_WELCOME"], guide == "1" || guide == "macStatus"
            {
                await testWelcome(app, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LP_TOOLS32"] == "companion" {
                await runMagicCompanion()
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LP_TOOLS32"] == "1" {
                await testTools32(app, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LP_EDITION"] == "1" {
                await testEdition(app, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LP_JOURNAL"] == "1" {
                for _ in 0..<3 { await testJournal(app, snapshot: snapshot) }
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LP_PARTNER"] == "1" {
                await testPartner(app, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LP_PHONE"] == "1" {
                await phoneSmoke(app, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LP_STUDIO"] == "1" {
                await studioSmoke(app.workbench, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LP_WORKBENCH"] == "1" {
                await testWorkbench(app, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LIFEPARTNER_LIVE_ONLY"] == "1" {
                await testLive(app, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LIFEPARTNER_LANGUAGE_ONLY"] == "1" {
                await testLanguage(app, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LIFEPARTNER_SHOT_ONLY"] == "1" {
                await testShotAnalysis(app.capture, snapshot: snapshot)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["LIFEPARTNER_FOCUS_ONLY"] == "1" {
                await checkBackgroundGuard(app)
                NSApp.terminate(nil)
                return
            }
            // The scripted test closes its own popovers. Other apps can get focus during the test.
            let popovers = NotificationCenter.default.addObserver(
                forName: NSPopover.willShowNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { app.popover?.behavior = .applicationDefined }
            }
            defer { NotificationCenter.default.removeObserver(popovers) }
            try! await Task.sleep(for: .milliseconds(750))
            let menu = app.reminders.menu()
            let editSettings = Timer(timeInterval: 0.35, repeats: false) { _ in
                MainActor.assumeIsolated {
                    let modal = NSApp.modalWindow!.contentView!
                    @MainActor func findForm(_ view: NSView) -> WaterSettings? {
                        if let form = view as? WaterSettings { return form }
                        for child in view.subviews {
                            if let form = findForm(child) { return form }
                        }
                        return nil
                    }
                    let form = findForm(modal)!
                    form.minutes.stringValue = "73"
                    NSApp.stopModal(withCode: .alertFirstButtonReturn)
                }
            }
            RunLoop.main.add(editSettings, forMode: .modalPanel)
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "自定义间隔…"))
            precondition(app.reminders.schedule.minutes == 73)
            let settings = WaterSettings(WaterSchedule())
            for bad in ["", "-1", "0", "1.5", "1441"] {
                settings.minutes.stringValue = bad
                precondition(settings.value() == nil)
            }
            settings.minutes.stringValue = "７３"
            var schedule = settings.value()!
            precondition(schedule.minutes == 73 && schedule.start == 480 && schedule.end == 1320)
            schedule.minutes = 1
            schedule.end = schedule.start
            app.reminders.apply(schedule)
            let start = Date().addingTimeInterval(-59.5)
            app.reminders.didDrink(at: start)
            app.smokingGoal.apply(minutes: 1, notify: true)
            app.smokingGoal.observe(start)
            try! await Task.sleep(for: .seconds(2))
            let banner = app.reminders.notice.panel!.contentView as! WaterBanner
            precondition(app.reminders.notice.panel?.isKeyWindow == false && app.window == nil)
            snapshot(banner, "water")
            precondition(app.smokingGoal.reached)
            snapshot(app.smokingGoal.notice.panel!.contentView!, "goal")
            app.smokingGoal.observe(nil)
            precondition(app.smokingGoal.deadline == nil && app.smokingGoal.notice.panel == nil)
            app.smokingGoal.apply(minutes: 90, notify: false)
            banner.later.performClick(nil)
            precondition((app.reminders.due?.timeIntervalSinceNow ?? 0) > 595 && app.reminders.notice.panel == nil)
            app.reminders.show()
            (app.reminders.notice.panel!.contentView as! WaterBanner).drink.performClick(nil)
            precondition(app.reminders.notice.panel == nil && (app.reminders.due?.timeIntervalSinceNow ?? 0) < 61)
            let drinks = try! app.ledger.entries(on: Date())
            precondition(drinks.count == 1 && drinks[0].kind == .water)
            app.undoRecord()
            schedule.enabled = false
            app.reminders.apply(schedule)
            precondition(app.reminders.due == nil)
            app.reminders.apply(WaterSchedule())
            app.toggleMenu()
            try! await Task.sleep(for: .milliseconds(280))
            weak let quick = app.quick
            precondition(quick?.window != nil && app.window == nil && app.popover?.isShown == true)
            click(quick!.cards[0], twice: true)
            await waitForClicks()
            precondition(quick?.cards[0].value == 0 && !app.ledger.canUndo)
            click(quick!.cards[0])
            await waitForClicks()
            precondition(quick?.cards[0].value == 1)
            click(quick!.cards[0], twice: true)
            precondition(quick?.cards[0].value == 0)
            await waitForClicks()
            precondition(quick?.cards[0].value == 0)
            quick?.undoButton.performClick(nil)
            precondition(quick?.cards[0].value == 1)
            click(quick!.cards[0], twice: true)
            for i in [0, 1, 2, 0] { quick?.cards[i].performClick(nil) }
            precondition(quick?.cards.map(\.value) == [2, 1, 1, 0, 0])
            quick?.undoButton.performClick(nil)
            precondition(quick?.cards.map(\.value) == [1, 1, 1, 0, 0])
            quick?.packButton.performClick(nil)
            precondition(quick?.packEditor != nil)
            quick?.packEditor?.commit()
            precondition(quick?.packEditor != nil && app.packs.selected == nil)
            quick?.packEditor?.fields.brand.stringValue = "示例 A"
            quick?.packEditor?.fields.price.stringValue = "25.00"
            quick?.packEditor?.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            snapshot(quick!, "packform")
            quick?.packEditor?.commit()
            let pack = app.packs.selected!
            precondition(pack.price == 2500 && pack.sticks == 20 && quick?.cards[4].value == 0)
            click(quick!.cards[4])
            await waitForClicks()
            precondition(quick?.cards[4].value == 1 && app.smokingGoal.deadline != nil)
            let original = app.smokingGoal.last!
            precondition(!quick!.lastSmoke.isHidden)
            quick?.lastSmoke.performClick(nil)
            weak let timeForm = quick?.timeEditor
            precondition(timeForm?.input.time.currentEditor() != nil && timeForm?.entry.pack == pack)
            timeForm?.input.time.stringValue = "25:00"
            timeForm?.commit()
            precondition(quick?.timeEditor != nil && app.smokingGoal.last == original)
            let calendar = Calendar.current
            let day =
                calendar.component(.hour, from: original) >= 9
                ? original : calendar.date(byAdding: .day, value: -1, to: original)!
            timeForm?.input.datePicker.dateValue = day
            timeForm?.input.time.stringValue = "09:00"
            timeForm?.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            snapshot(quick!, "time")
            timeForm?.input.time.stringValue = "0900"
            timeForm?.commit()
            let shifted = try! app.ledger.entries(on: day).filter { $0.kind == .smoking }
            precondition(shifted.count == 1 && shifted[0].pack == pack && Dates.time(shifted[0].date) == "09:00")
            precondition(quick?.timeEditor == nil && app.smokingGoal.last == shifted[0].date)
            quick?.undoButton.performClick(nil)
            precondition(quick?.cards[4].value == 1 && app.smokingGoal.last == original)
            click(quick!.cards[4], twice: true)
            precondition(quick?.cards[4].value == 0 && app.smokingGoal.deadline == nil)
            quick?.undoButton.performClick(nil)
            precondition(quick?.cards[4].value == 1 && app.smokingGoal.deadline != nil)
            click(quick!.cards[4], twice: true)
            quick?.cards[3].performClick(nil)
            precondition(quick?.editor?.amount.currentEditor() != nil)
            quick?.editor?.amount.stringValue = "2.334"
            quick?.editor?.commit()
            precondition(quick?.editor != nil)
            quick?.editor?.amount.stringValue = "26.80"
            quick?.editor?.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            quick?.editor?.category.selectItem(at: 1)
            quick?.editor?.note.stringValue = "晚饭"
            snapshot(quick!, "expense")
            quick?.editor?.commit()
            precondition(quick?.cards[3].value == 2680)
            try! await Task.sleep(for: .milliseconds(650))
            snapshot(quick!, "quick")
            quick?.stats.performClick(nil)
            try! await Task.sleep(for: .milliseconds(450))
            weak let board = app.dashboard
            precondition(board?.history.entries.count == 4)
            click(board!.cards[1], twice: true)
            await waitForClicks()
            precondition(board?.cards.map(\.value) == [1, 0, 1, 2680, 0] && board?.history.entries.count == 3)
            board?.undoButton.performClick(nil)
            precondition(board?.history.entries.count == 4)
            snapshot(board!, "board")
            board?.back.performClick(nil)
            snapshot(board!, "empty")
            board?.history.add.performClick(nil)
            try! await Task.sleep(for: .milliseconds(300))
            let sheet = app.window!.attachedSheet!
            let form = sheet.contentView as! EntryEditor
            snapshot(form, "form")
            form.type.selectItem(at: 3)
            form.type.sendAction(form.type.action, to: form.type.target)
            precondition(!form.amount.isHidden && form.bounds.height == 452)
            snapshot(form, "fullform")
            form.type.selectItem(at: 4)
            form.type.sendAction(form.type.action, to: form.type.target)
            precondition(form.packPicker.selectedItem?.representedObject as? SmokePack == pack)
            form.packPicker.selectItem(at: form.packPicker.numberOfItems - 1)
            form.packPicker.sendAction(form.packPicker.action, to: form.packPicker.target)
            precondition(!form.packFields.isHidden)
            snapshot(form, "packdetail")
            form.type.selectItem(at: 0)
            form.type.sendAction(form.type.action, to: form.type.target)
            precondition(form.amount.isHidden && form.bounds.height == 328)
            form.commit()
            try! await Task.sleep(for: .milliseconds(350))
            precondition(board?.history.entries.count == 1)
            click(board!.cards[0], twice: true)
            await waitForClicks()
            precondition(board?.history.entries.isEmpty == true && app.window?.attachedSheet == nil)
            board?.undoButton.performClick(nil)
            board?.toToday.performClick(nil)
            let table = board!.history.scroll.documentView as! NSTableView
            let row = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as! ActionButton
            row.performClick(nil)
            try! await Task.sleep(for: .milliseconds(350))
            let editing = app.window!.attachedSheet!.contentView as! EntryEditor
            precondition(editing.amount.stringValue == "26.80")
            editing.amount.stringValue = "133.04"
            editing.commit()
            try! await Task.sleep(for: .milliseconds(350))
            precondition(board?.cards[3].value == 13304 && board?.history.entries.count == 4)
            board?.undoButton.performClick(nil)
            precondition(board?.cards[3].value == 2680)
            for i in 0...6 {
                let day = Calendar.current.date(byAdding: .day, value: -i, to: Date())!
                for k in [Kind.water, .pee, .poop] {
                    for _ in 0..<(8 - 3 * k.rawValue - (i % 3)) { try! app.ledger.save(Entry(kind: k, date: day)) }
                }
                try! app.ledger.save(Entry(kind: .expense, date: day, cents: 5000 - 315 * i, category: "购物"))
                for _ in 0..<(i % 4 + 2) { try! app.ledger.save(Entry(kind: .smoking, date: day, pack: pack)) }
            }
            app.refresh()
            app.window?.setContentSize(NSSize(width: 880, height: 590))
            try! await Task.sleep(for: .milliseconds(150))
            snapshot(board!, "week")
            board?.trend.smoking.performClick(nil)
            snapshot(board!, "smoking")
            let previous = board!.history.entries[0]
            precondition(previous.pack == pack)
            board?.lastSmoke.performClick(nil)
            try! await Task.sleep(for: .milliseconds(350))
            let detail = app.window!.attachedSheet!.contentView as! EntryEditor
            precondition(
                detail.when.time.currentEditor() != nil
                    && detail.when.time.stringValue == Dates.time(previous.date))
            detail.packPicker.selectItem(at: 0)
            detail.commit()
            try! await Task.sleep(for: .milliseconds(350))
            precondition(board?.history.entries[0].pack == nil && app.packs.selected == pack)
            app.undoRecord()
            precondition(board?.history.entries[0].pack == pack)
            board?.trend.cost.performClick(nil)
            let item = NSMenuItem()
            item.tag = 30
            board?.trend.changeRange(item)
            snapshot(board!, "month")
            app.window?.close()
            try! await Task.sleep(for: .milliseconds(600))
            print("Dashboard released: \(board == nil), popover released: \(quick == nil)")
            precondition(app.window == nil && app.quick == nil && quick == nil && board == nil)
            app.toggleMenu()
            try! await Task.sleep(for: .milliseconds(200))
            precondition(app.quick?.cards[0].value == 9 && app.dashboard == nil)
            snapshot(app.quick!, "quick")
            await testQuickLayouts(app, snapshot: snapshot)
            click(app.quick!.cards[2])
            app.popover?.performClose(nil)
            await waitForClicks()
            let total = try! app.ledger.days(ending: Date(), count: 1)[0]
            precondition(total[.water] == 9 && total[.poop] == 4)
            // Exercise editor and pasteboard paths on a synthetic screenshot, never the user's desktop.
            let output = URL(fileURLWithPath: directory)
            let source = NSBitmapImageRep(
                data: try! Data(contentsOf: output.appendingPathComponent("smoking.png")))!
            app.capture.edit(source)
            weak let shot = app.capture.editors.first!
            try! await Task.sleep(for: .milliseconds(250))
            let canvas = shot!.canvas
            let customKey = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.control, .option],
                timestamp: 0, windowNumber: 0, context: nil, characters: "s", charactersIgnoringModifiers: "s",
                isARepeat: false, keyCode: 1)!
            precondition(ToolKey(event: customKey) == ToolKey() && ToolKey().title == "⌃⌥S")
            // A synthetic sendEvent can bypass the system window drag. Also check AppKit's drag policy.
            precondition(!shot!.isMovableByWindowBackground && !canvas.mouseDownCanMoveWindow)
            @MainActor func dragMark(_ tool: MarkTool, from start: NSPoint, to end: NSPoint) {
                let window = canvas.window!
                let original = window.frame
                canvas.tool = tool
                for (type, pos) in [
                    (NSEvent.EventType.leftMouseDown, start),
                    (.leftMouseDragged, NSPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)),
                    (.leftMouseUp, end),
                ] {
                    let point = canvas.convert(pos, to: nil)
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                    window.sendEvent(event)
                    precondition(window.frame == original)
                }
                precondition(canvas.marks.count == 1)
                let mark = canvas.marks[0]
                let scale = min(
                    canvas.bounds.width / canvas.image.size.width, canvas.bounds.height / canvas.image.size.height)
                precondition(mark.tool == tool && mark.points.count == (tool == .pen ? 3 : 2))
                precondition(abs((mark.points.last!.x - mark.points[0].x) * scale - (end.x - start.x)) < 1)
                precondition(abs((mark.points.last!.y - mark.points[0].y) * scale - (end.y - start.y)) < 1)
                canvas.undoMark()
            }
            let a = NSPoint(x: canvas.bounds.midX - 45, y: canvas.bounds.midY - 35)
            let b = NSPoint(x: canvas.bounds.midX + 45, y: canvas.bounds.midY + 35)
            dragMark(.arrow, from: a, to: b)
            dragMark(.pen, from: a, to: b)
            dragMark(.box, from: a, to: b)
            dragMark(.mask, from: b, to: a)
            shot!.togglePin()
            shot!.togglePin()
            dragMark(.box, from: b, to: a)
            let startPoint = NSPoint(x: 1120, y: 440)
            canvas.append(
                ShotMark(
                    tool: .arrow, color: .systemRed, thickness: 6, points: [startPoint, NSPoint(x: 1330, y: 532)]))
            canvas.append(
                ShotMark(
                    tool: .box, color: .systemRed, thickness: 5,
                    points: [NSPoint(x: 1390, y: 594), NSPoint(x: 1700, y: 957)]))
            canvas.append(
                ShotMark(tool: .text, color: .systemRed, thickness: 5, points: [startPoint], label: "测试"))
            canvas.undoMark()
            precondition(canvas.marks.count == 2)
            snapshot(shot!.contentView!, "editor")
            shot!.togglePin()
            precondition(canvas.pinned && shot!.level == .floating && canvas.frame.minY == 0)
            let clipboard = NSPasteboard.withUniqueName()
            try! shot!.copy(to: clipboard)
            let data = clipboard.data(forType: .png)!
            clipboard.releaseGlobally()
            let exported = NSBitmapImageRep(data: data)!
            precondition(exported.pixelsWide == source.pixelsWide && exported.pixelsHigh == source.pixelsHigh)
            try! data.write(to: output.appendingPathComponent("marked.png"))
            shot!.togglePin()
            precondition(!canvas.pinned && canvas.frame.minY > 0)
            shot!.close()
            try! await Task.sleep(for: .milliseconds(250))
            precondition(app.capture.editors.isEmpty && shot == nil)
            let scratch = NSPasteboard.withUniqueName()
            precondition(!app.capture.pinClipboard(scratch))
            scratch.setData(data, forType: .png)
            precondition(app.capture.pinClipboard(scratch))
            scratch.releaseGlobally()
            precondition(app.capture.editors.first?.canvas.pinned == true)
            let manage = app.capture.groups[1].menu!
            manage().performActionForItem(at: 2)
            precondition(app.capture.editors.first?.isVisible == false)
            manage().performActionForItem(at: 2)
            precondition(app.capture.editors.first?.isVisible == true)
            app.capture.editors.first?.close()
            let opened = try! Capture.readImage(output.appendingPathComponent("marked.png"))
            precondition(opened.pixelsWide == source.pixelsWide)
            await testLanguage(app, snapshot: snapshot)
            await testLive(app, snapshot: snapshot)
            await testShotAnalysis(app.capture, snapshot: snapshot)
            app.application(NSApp, open: [URL(string: "lifepartner://quick")!])
            try! await Task.sleep(for: .milliseconds(200))
            precondition(app.popover?.isShown == true && app.window == nil)
            app.quick?.tools.performClick(nil)
            weak let tools = app.quick?.toolboxView
            precondition(
                tools?.commands.count == app.toolbox.items.count
                    && tools?.keyButtons.count == app.toolbox.items.count)
            precondition(
                ["gestures", "words", "translate", "watch", "live"].allSatisfy { tools?.commands[$0] != nil })
            snapshot(app.quick!, "toolbox")
            tools?.search.stringValue = "窗口截图"
            tools?.reload()
            precondition(tools?.commands.count == 1 && tools?.commands["window"] != nil)
            tools?.back.performClick(nil)
            try! await Task.sleep(for: .milliseconds(200))
            precondition(app.quick?.toolboxView == nil && tools == nil)
            app.application(NSApp, open: [URL(string: "lifepartner://tools")!])
            precondition(app.quick?.toolboxView != nil)
            precondition(app.toolbox.assign(ToolKey(), to: "paste") != nil)
            precondition(app.toolbox.title("paste") == "未设置")
            precondition(app.toolbox.assign(ToolKey("V", 9), to: "paste") != nil)
            let record = Timer(timeInterval: 0.25, repeats: false) { _ in
                MainActor.assumeIsolated {
                    let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [.control, .option, .shift], timestamp: 0,
                        windowNumber: NSApp.modalWindow!.windowNumber, context: nil, characters: "v",
                        charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9)!
                    NSApp.postEvent(event, atStart: true)
                    let save = Timer(timeInterval: 0.2, repeats: false) { _ in
                        MainActor.assumeIsolated { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
                    }
                    RunLoop.main.add(save, forMode: .modalPanel)
                }
            }
            RunLoop.main.add(record, forMode: .modalPanel)
            app.quick?.toolboxView?.keyButtons["paste"]?.performClick(nil)
            try! await Task.sleep(for: .milliseconds(250))
            precondition(app.quick?.toolboxView != nil)
            precondition(app.toolbox.snapshot.items.first { $0.id == "paste" }?.shortcut == "⌃⌥⇧V")
            app.quick?.toolboxView?.search.stringValue = "⌃⌥⇧V"
            app.quick?.toolboxView?.reload()
            precondition(app.quick?.toolboxView?.commands.count == 1)
            app.popover?.performClose(nil)
            for size in [DesktopWidget.Size.small, .medium] {
                app.desktop.show(size)
                let panel = app.desktop.panel!
                precondition(panel.isVisible && panel.level.rawValue < NSWindow.Level.normal.rawValue)
                snapshot(panel.contentView!, size == .small ? "desktop-small" : "desktop-medium")
                precondition(panel.frame.width == (size == .small ? 158 : 338))
                app.toolDesktop.show(size)
                let toolsPanel = app.toolDesktop.panel!
                precondition(
                    toolsPanel.isVisible && toolsPanel.frame.size == panel.frame.size
                        && !toolsPanel.frame.intersects(panel.frame))
                snapshot(toolsPanel.contentView!, size == .small ? "tools-small" : "tools-medium")
                precondition(toolsPanel.contentView!.accessibilityLabel()!.contains("⌃⌥⇧V"))
            }
            precondition(app.toolbox.assign(nil, to: "paste") == nil)
            precondition(!app.toolDesktop.panel!.contentView!.accessibilityLabel()!.contains("⌃⌥⇧V"))
            app.toolDesktop.show(.hidden)
            precondition(app.toolDesktop.panel == nil && app.desktop.panel?.isVisible == true)
            app.desktop.show(.hidden)
            precondition(app.desktop.panel == nil)
            let pet = app.pet!
            var prefs = PetSettings()
            precondition(prefs.character == "qing")
            prefs.character = "ember"
            pet.apply(prefs)
            try! await Task.sleep(for: .milliseconds(250))
            weak let character = pet.view
            precondition(character?.pack?.manifest.name == "小烟卷")
            precondition(pet.panel?.isVisible == true && pet.panel?.isKeyWindow == false)
            snapshot(character!, "pet")
            let originalWater = try! app.ledger.days(ending: Date(), count: 1)[0][.water]
            // This exercise also runs during the default quiet hours.
            schedule.enabled = true
            schedule.minutes = 60
            app.reminders.apply(schedule)
            app.reminders.show()
            let popup = app.reminders.notice
            precondition(character?.reminding == true && popup.body is WaterBanner)
            precondition(!popup.panel!.frame.intersects(pet.panel!.frame))
            snapshot(popup.panel!.contentView!, "pet-water")
            app.capture.activity(true)
            precondition(
                !pet.panel!.isVisible && popup.panel == nil && app.reminders.pendingPresentation
                    && !character!.animating)
            app.capture.activity(false)
            precondition(
                pet.panel!.isVisible && popup.panel?.isVisible == true && !app.reminders.pendingPresentation)
            prefs.water = false
            pet.apply(prefs)
            precondition(
                popup.panel!.contentView === popup.body && !character!.reminding,
                "Standalone banner \(popup.panel!.contentView === popup.body), visible watcher \(pet.watcher.panel != nil), companion \(pet.companion.panel != nil), guest \(pet.guest.panel != nil), greeting \(pet.greeting.panel != nil)"
            )
            prefs.water = true
            pet.apply(prefs)
            (popup.body as! WaterBanner).drink.performClick(nil)
            precondition(popup.panel == nil && !character!.reminding)
            let afterWater = try! app.ledger.days(ending: Date(), count: 1)[0][.water]
            precondition(afterWater == originalWater + 1)
            // Intercept the command before capture. No access to the desktop or user's clipboard.
            let prepare = app.toolbox.prepare
            var requests = 0
            app.toolbox.prepare = {
                requests += 1
                return false
            }
            @MainActor func petEvent(_ type: NSEvent.EventType, _ count: Int, dx: CGFloat = 0) {
                let window = pet.panel!
                let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: window.frame.width / 2 + dx, y: window.frame.height / 2),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: count, clickCount: count,
                    pressure: 1)!
                window.sendEvent(event)
            }
            for count in 1...2 {
                petEvent(.leftMouseDown, count)
                petEvent(.leftMouseUp, count)
            }
            await waitForClicks()
            precondition(requests == 1 && pet.greeting.panel == nil)
            let origin = pet.panel!.frame.origin
            petEvent(.leftMouseDown, 1)
            petEvent(.leftMouseDragged, 1, dx: -25)
            petEvent(.leftMouseUp, 1)
            precondition(pet.panel!.frame.minX == origin.x - 25 && requests == 1)
            petEvent(.leftMouseDown, 1)
            petEvent(.leftMouseUp, 1)
            await waitForClicks()
            precondition(pet.greeting.panel?.isVisible == true)
            pet.greeting.dismiss()
            prefs.double = "none"
            prefs.animate = false
            prefs.period = 30
            pet.apply(prefs)
            precondition(!character!.animating && character!.cycleSeconds == 30)
            pet.activate(2)
            precondition(requests == 1)
            app.toolbox.prepare = prepare
            prefs.character = "duck"
            pet.apply(prefs)
            precondition(pet.view?.buddy == .duck && pet.view?.pack == nil)
            prefs.enabled = false
            pet.apply(prefs)
            try! await Task.sleep(for: .milliseconds(350))
            precondition(pet.panel == nil && character == nil)
            testHandRemote(app, snapshot: snapshot)
            await testOffice(app, snapshot: snapshot)
            print("PASS drawing, pet gestures, water reminders, hiding during capture and release")
            print("PASS")
            NSApp.terminate(nil)
        }
    }
#endif
