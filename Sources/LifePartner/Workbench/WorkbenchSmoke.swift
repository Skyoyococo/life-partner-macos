#if DEBUG
    import AppKit
    import BuddyCore
    @MainActor func testWorkbench(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let work = app.workbench!
        let box = app.toolbox!
        precondition(work.root == nil && work.board.name != .general)
        func snap(_ id: String) async {
            try! await Task.sleep(for: .milliseconds(360))
            snapshot(work.windows[id]!.contentView!, "v2-" + id)
        }
        app.openToolbox()
        try! await Task.sleep(for: .milliseconds(220))
        if let tools = app.quick?.toolboxView {
            precondition(tools.commands.count == box.items.count)
            snapshot(app.quick!, "v2-toolbox")
            var visible = Set<String>()
            for scope in ToolScope.allCases where scope != .all {
                tools.tabs[scope]?.performClick(nil)
                precondition(!tools.commands.isEmpty && visible.isDisjoint(with: tools.commands.keys))
                visible.formUnion(tools.commands.keys)
                if scope == .pet { snapshot(app.quick!, "v2-toolbox-pet") }
                if scope == .routines { snapshot(app.quick!, "v2-toolbox-routines") }
            }
            precondition(visible == Set(box.items.map(\.id)))
            tools.search.stringValue = "窗口"
            tools.reload()
            precondition(Set(tools.commands.keys) == ["window", "drawer", "windowMagic", "magicSettings"])
            for (term, key) in [("文件占用", "fileUse"), ("额度管家", "quota")] {
                tools.search.stringValue = term
                tools.reload()
                precondition(Set(tools.commands.keys) == [key])
            }
        } else {
            preconditionFailure("Missing toolbox")
        }
        app.popover?.performClose(nil)
        let menu = app.pet.menu()
        for name in ["单击", "双击"] {
            let commands = menu.items.first { $0.title.hasPrefix(name + " ·") }!.submenu!
            let actions = commands.items.compactMap(\.submenu).flatMap(\.items).compactMap {
                $0.representedObject as? String
            }
            precondition(Set(actions) == Set(box.items.map(\.id)))
        }
        let editor = QuickLayoutEditor(layout: app.quickLayout, model: box)
        editor.search.stringValue = "双语字幕"
        editor.searchNow()
        precondition(editor.toggles.count == 1)
        editor.toggles[.tool("subtitle")]?.performClick(nil)
        precondition(editor.draft.visible.contains(.tool("subtitle")))
        editor.search.stringValue = ""
        editor.searchNow()
        precondition(editor.toggles.count == box.items.count + Kind.allCases.count)
        print("PASS toolbox", box.items.count, "items, all categories and cross-category search")
        let original = app.language.selection
        app.language.selection.frontmost = { 12345 }
        app.language.selection.inspect = { _, _ in .empty }
        let originalRelease = box.releasePeek
        box.releasePeek = { id, pos in work.release(id, from: pos, at: pos) }
        for id in ["translate", "clipboard", "note", "peekShot", "receipt"] {
            box.beginPress(id, at: 1)
            box.finishPress(id, at: 1.2)
            try! await Task.sleep(for: .milliseconds(100))
            func opened() -> Bool {
                switch id {
                case "translate": return app.language.translation != nil
                case "clipboard": return app.clipboard.panel != nil
                default: return work.windows[id] != nil
                }
            }
            precondition(opened(), id)
            box.beginPress(id, at: 2)
            box.finishPress(id, at: 2.2)
            precondition(!opened())
            box.beginPress(id, at: 3)
            try! await Task.sleep(for: .milliseconds(100))
            precondition(opened())
            box.finishPress(id, at: 3.8)
            precondition(!opened(), id)
        }
        box.run("note")
        let frame = work.windows["note"]!.frame
        work.release("note", from: .zero, at: NSPoint(x: frame.midX, y: frame.midY))
        precondition(work.windows["note"] != nil)
        work.windows.close("note")
        box.releasePeek = originalRelease
        app.language.selection = original
        app.save(.init(kind: .water))
        work.activity.count(.screenshot)
        do {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                UUID().uuidString, isDirectory: true)
            let manager = FileManager.default
            try! manager.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? manager.removeItem(at: root) }
            let logs = Activity(root: root, defaults: nil)
            for _ in 0..<35 { logs.count(.translation) }
            let one = Activity(root: root, defaults: nil).log.total(.translation, days: [Date()])
            precondition(one == 1)
            logs.stop()
            let total = Activity(root: root, defaults: nil).log.total(.translation, days: [Date()])
            precondition(total == 35)
            let corrupt = Data([0, 0, 1, 7])
            try! corrupt.write(to: logs.file!)
            let recovered = Activity(root: root, defaults: nil)
            recovered.count(.favorite)
            recovered.stop()
            let protected = try! Data(contentsOf: logs.file!)
            precondition(recovered.error != nil && protected == corrupt)
            print("PASS coalesced usage writes, termination flush and unreadable file protection")
        }
        box.run("receipt")
        await snap("receipt")
        work.windows.close("receipt")
        app.clipboard.setEnabled(true)
        for text in ["start", "https://example.org/", "1700000000", "#15B86A", "{\"hi\":3}"] {
            copyText(text, to: work.board)
            app.clipboard.checkNow()
        }
        box.run("clipboard")
        if let body = app.clipboard.panel?.body {
            snapshot(body, "v2-clipboard")
            let controls = body.rows.first?.superview?.subviews.compactMap { $0 as? ActionButton } ?? []
            let smart = controls.first { $0.accessibilityLabel() == "格式化" }
            precondition(smart != nil)
            smart?.performClick(nil)
            precondition(app.clipboard.panel == nil && work.windows["dev"] != nil)
            work.windows.close("dev")
        } else {
            preconditionFailure("Clipboard didn't open")
        }
        app.clipboard.setEnabled(false)
        box.run(DevTool.json.id)
        await snap("dev")
        work.windows.close("dev")
        work.qr("Life Partner")
        await snap("makeQR")
        work.windows.close("makeQR")
        let qr = ImageIOKit.qr("你好小青 123")!
        let decoded = try! await ShotScanner.shared.read(.qr, image: qr)
        precondition(decoded.text == "你好小青 123")
        let matched = try! LocalProcess.transform(.regex, "test 42", "[0-9]+", 0)
        precondition(matched.contains("42"))
        print("PASS tap, hold and release, developer window, isolated regex and QR round trip")
        let bag = work.bag
        var petSettings = app.pet.settings
        petSettings.enabled = true
        petSettings.character = "qing"
        app.pet.apply(petSettings)
        precondition(app.pet.view?.pack?.manifest.name == "小青")
        let board = work.board
        board.clearContents()
        board.setString("https://example.org/test", forType: .string)
        precondition(app.pet.view!.receive!(board))
        bag.toggleReading(URL(string: "https://example.org/test")!)
        board.clearContents()
        board.writeObjects([
            URL(fileURLWithPath: "/tmp/demo1.png") as NSURL, URL(fileURLWithPath: "/tmp/demo2.pdf") as NSURL,
        ])
        precondition(app.pet.view!.receive!(board))
        precondition(bag.items.count == 3 && app.pet.view?.bagCount == 3)
        bag.store(.text("把今天的 API 文档看完"))
        work.openBag()
        await snap("bag")
        snapshot(app.pet.view!, "v2-snake-bag")
        work.windows.close("bag")
        bag.store(.text("https://example.org/test"))
        bag.clearTemporary()
        precondition(bag.items.count == 1)
        work.rest.sleep(manual: true)
        precondition(app.pet.view?.animating == false && app.pet.view?.sleeping == true)
        snapshot(app.pet.view!, "v2-snake-sleep")
        app.pet.watchAlert("任务完成", image: nil)
        precondition(app.pet.watcher.panel == nil)
        work.rest.wake()
        precondition(app.pet.watcher.panel != nil && work.rest.summary == ["任务完成"])
        app.pet.watcher.dismiss()
        print(
            "PASS backpack, batched file references, reading list, sleep, deferred notification and wake summary")
        work.windows.closeAll()
        for period in ReportRange.allCases {
            let data = try! ReportData(
                period: period, anchor: Date(), ledger: app.ledger, log: work.activity.snapshot())
            let full = Ticket(data: data, hidden: []).render()!
            let privateImage = Ticket(data: data, hidden: TicketRow.personal).render()!
            precondition(full.height > privateImage.height && full.width == privateImage.width)
        }
        work.pins.pins = [
            ReadingPin(
                window: 0, owner: .current, point: .zero, preview: qr, text: "Today I want to", note: "这一段留到下午")
        ]
        box.run("pins")
        await snap("pins")
        work.windows.close("pins")
        work.pins.remove(work.pins.pins[0])
        precondition(work.pins.pins.isEmpty)
        let workflows = work.routines
        box.run("routines")
        await snap("routines")
        work.windows.close("routines")
        let originalCount = box.items.count
        let custom = Routine(title: "临时隐藏", steps: [.conceal, .clipboardOff])
        precondition(workflows.save(custom) == nil)
        precondition(workflows.save(Routine(title: "临时隐藏", steps: [.rest])) != nil)
        precondition(box.items.count == originalCount + 1 && app.quickLayout.hidden.contains(.tool(custom.id)))
        let testKey = ToolKey("Y", 16)
        precondition(box.assign(testKey, to: custom.id) == nil)
        app.clipboard.setEnabled(true)
        box.run("note")
        let note = work.windows["note"]!
        precondition(note.isVisible)
        box.run(custom.id)
        precondition(!note.isVisible && app.clipboard.suspended && !app.clipboard.monitoring)
        precondition(!workflows.run(custom.id, via: .phone) && !workflows.run(custom.id, via: .monitor))
        box.run("resumeDesk")
        precondition(note.isVisible && !app.clipboard.suspended && app.clipboard.monitoring)
        work.windows.close("note")
        app.clipboard.setEnabled(false)
        let meeting = "routine.meeting"
        work.showNote()
        precondition(workflows.run(meeting, via: .user))
        precondition(
            app.pet.temporarilyHidden && app.pet.panel?.isVisible == false && work.rest.sleeping
                && app.clipboard.suspended)
        app.pet.setCapturing(true)
        app.pet.setCapturing(false)
        precondition(app.pet.panel?.isVisible == false)
        work.windows.close("note")
        workflows.restore()
        precondition(
            !app.pet.temporarilyHidden && app.pet.panel?.isVisible == true && !work.rest.sleeping
                && work.windows["note"] == nil)
        let match = Routine(title: "监测问好", steps: [.greet], message: "完成啦", onMatch: true, phone: true)
        precondition(workflows.save(match) == nil && box.available(custom.id))
        precondition(workflows.run(match.id, via: .monitor))
        precondition(workflows.run(match.id, via: .phone))
        app.pet.greeting.dismiss()
        workflows.remove(custom.id)
        workflows.remove(match.id)
        precondition(
            box.items.count == originalCount && !box.available(custom.id)
                && !app.quickLayout.hidden.contains(.tool(custom.id)))
        precondition(workflows.matchList.contains { $0.0 == "routine.finished" })
        print("PASS routines, binding refresh, manual and allowed triggers, hide and restore")
        print("PASS book, receipt rendering, private omissions, workbench")
    }
#endif
