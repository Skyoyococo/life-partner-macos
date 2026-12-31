#if DEBUG
    import AppKit
    import BuddyCore
    import Vision

    @MainActor
    func testHandRemote(_ app: AppDelegate, snapshot: (NSView, String) -> Void) {
        var blank: CVPixelBuffer?
        precondition(
            CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, nil, &blank) == kCVReturnSuccess)
        let frame = blank!
        CVPixelBufferLockBaseAddress(frame, [])
        memset(CVPixelBufferGetBaseAddress(frame), 0, CVPixelBufferGetDataSize(frame))
        CVPixelBufferUnlockBaseAddress(frame, [])
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        let result = try! HandCamera.detect(in: frame, using: request)
        precondition(result == nil)
        let remote = app.handRemote!
        app.toolbox.run("gestures")
        let panel = remote.panel!
        precondition(remote.mode == nil && panel.start.isEnabled)
        snapshot(panel, "hand-remote")
        let row = panel.rows.last!
        row.shape.selectItem(withTitle: HandShape.fist.title)
        row.action.selectItem(withTitle: RemoteAction.mute.rawValue)
        panel.edit()
        precondition(!panel.start.isEnabled && !panel.practice.isEnabled)
        row.shape.selectItem(withTitle: HandShape.three.title)
        panel.edit()
        precondition(panel.start.isEnabled && remote.settings.bindings.last == HandBinding(.three, .hold, .mute))
        panel.practice.performClick(nil)
        precondition(remote.mode == .practice && !row.action.isEnabled)
        for i in 0...14 {
            remote.simulate(.init(i < 8 ? .palm : .three, y: 0.5), at: Double(i) / 10)
        }
        snapshot(panel, "hand-practice")
        precondition(panel.accessibilityLabel()?.contains("练习 · 切换静音") == true)
        panel.start.performClick(nil)
        panel.reset.performClick(nil)
        precondition(remote.settings == HandSettings())
        panel.start.performClick(nil)
        precondition(remote.mode == .control)
        app.toolbox.run("guard")
        precondition(remote.mode == nil && app.deskGuard.active)
        app.toolbox.run("guard")
        panel.practice.performClick(nil)
        panel.window?.close()
        precondition(remote.mode == nil && remote.panel == nil)
        // Build the real events but never post them to this Mac.
        for (action, code) in [(RemoteAction.toggle, 16), (.louder, 0), (.quieter, 1), (.mute, 7)] {
            let pair = RemoteEvents.make(action).compactMap { NSEvent(cgEvent: $0) }
            precondition(
                pair.count == 2 && pair.allSatisfy { $0.type == .systemDefined && $0.subtype.rawValue == 8 })
            precondition(pair.map(\.data1) == [(code << 16) | 0xA00, (code << 16) | 0xB00])
        }
        for action in [RemoteAction.scrollDown, .scrollUp] {
            let wheel = RemoteEvents.make(action).first!
            precondition(wheel.type == .scrollWheel)
            precondition(
                wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
                    == (action == .scrollDown ? -280 : 280))
        }
        print("PASS hand remote, conflicting mappings, practice mode, guard, close and media events (not posted)")
    }

    @MainActor
    func testQuickLayouts(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let recordValues = app.quick!.cards.map(\.value)
        app.quick!.customize.performClick(nil)
        do {
            let page = app.quick!.layoutEditor!
            snapshot(app.quick!, "layout-editor")
            let row = page.toggles[.record(.water)]!.superview!
            let target = row.convert(NSPoint(x: 14, y: 117), to: nil)
            for type in [NSEvent.EventType.leftMouseDragged, .leftMouseUp] {
                let event = NSEvent.mouseEvent(
                    with: type, location: target, modifierFlags: [], timestamp: 0,
                    windowNumber: row.window!.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                    pressure: 1)!
                if type == .leftMouseDragged { row.mouseDragged(with: event) } else { row.mouseUp(with: event) }
            }
            precondition(page.draft.visible[2] == .record(.water))
            page.toggles[.record(.pee)]!.performClick(nil)
            page.cancel.performClick(nil)
            precondition(app.quickLayout.visible == QuickLayout.standard)
        }
        app.customizeQuickPanel()
        app.quick!.layoutEditor!.work.performClick(nil)
        app.quick!.layoutEditor!.done.performClick(nil)
        precondition(app.quickLayout.visible == QuickLayout.work)
        let home = app.popover!.contentSize
        precondition(home.height == 442 + (app.quick!.statusButton == nil ? 0 : 46))
        let panel = app.quick!
        precondition(panel.packButton.isHidden && panel.lastSmoke.isHidden && panel.goalButton.isHidden)
        precondition(panel.cards[4].isHidden && panel.toolButtons.count == 4)
        try! await Task.sleep(for: .milliseconds(180))
        snapshot(panel, "layout-work")
        var requests = 0
        let saved = app.toolbox.prepare
        app.toolbox.prepare = {
            requests += 1
            return false
        }
        panel.toolButtons["area"]?.performClick(nil)
        app.toolbox.prepare = saved
        precondition(requests == 1)
        panel.tools.performClick(nil)
        precondition(app.popover!.contentSize.height == QuickView.panelHeight)
        panel.toolboxView?.back.performClick(nil)
        precondition(app.popover!.contentSize == home)
        panel.cards[3].performClick(nil)
        panel.editor!.onCancel()
        precondition(app.popover!.contentSize == home)
        app.popover!.performClose(nil)
        try! await Task.sleep(for: .milliseconds(120))
        app.toggleMenu()
        try! await Task.sleep(for: .milliseconds(180))
        precondition(app.quick!.toolButtons.count == 4 && app.popover!.contentSize == home)
        let q = app.quick!
        q.showLayoutEditor()
        q.layoutEditor!.standard.performClick(nil)
        q.layoutEditor!.move(.record(.smoking), to: 0)
        q.layoutEditor!.toggles[.record(.pee)]!.performClick(nil)
        q.layoutEditor!.done.performClick(nil)
        precondition(q.lastSmoke.frame.minY == q.cards[4].frame.minY + 9)
        precondition(q.cards[3].frame.width == 332 && q.cards[1].isHidden)
        snapshot(q, "layout-mixed")
        q.lastSmoke.performClick(nil)
        q.timeEditor!.onCancel()
        q.showLayoutEditor()
        for tile in q.layoutEditor!.draft.visible { q.layoutEditor!.toggles[tile]!.performClick(nil) }
        q.layoutEditor!.done.performClick(nil)
        precondition(app.quickLayout.visible.isEmpty && q.cards.allSatisfy(\.isHidden))
        q.customize.performClick(nil)
        for tile in q.layoutEditor!.draft.hidden { q.layoutEditor!.toggles[tile]!.actionBlock() }
        q.layoutEditor!.done.performClick(nil)
        precondition(q.toolButtons.count == app.toolbox.items.count && q.frame.height == 550)
        q.showLayoutEditor()
        q.layoutEditor!.standard.performClick(nil)
        q.layoutEditor!.done.performClick(nil)
        precondition(
            q.cards.map(\.value) == recordValues
                && q.frame.height == QuickView.panelHeight + (q.statusButton == nil ? 0 : 46))
        print("PASS quick layout drag, cancel, presets, reopen, controls, empty and full panels")
    }

    @MainActor
    func testOffice(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let clips = app.clipboard!
        precondition(!clips.monitoring && clips.board.name != NSPasteboard.Name.general)
        let board = clips.board
        defer { board.releaseGlobally() }
        func put(_ value: String) {
            board.clearContents()
            board.setString(value, forType: .string)
            clips.checkNow()
        }
        put("before opt-in")
        // The previous test closes the dashboard, leaving a background menu-bar app.
        // Use a key panel to test text focus independently of foreground activation.
        let host = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 44), styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        host.isReleasedWhenClosed = false
        host.hidesOnDeactivate = false
        let field = NSTextField(frame: NSRect(x: 14, y: 8, width: 252, height: 28))
        field.placeholderString = "测试输入框"
        host.contentView!.addSubview(field)
        host.center()
        host.makeKeyAndOrderFront(nil)
        if SmokeFrames.offscreen {
            print("OFFSCREEN: verify the test window's local first responder, no system key-window assertion")
        } else {
            for _ in 0..<40 where !host.isKeyWindow { try! await Task.sleep(for: .milliseconds(25)) }
        }
        host.makeFirstResponder(field)
        func editorFocused() -> Bool {
            guard let editor = field.currentEditor(), host.firstResponder === editor else { return false }
            return SmokeFrames.offscreen || host.isKeyWindow
        }
        guard editorFocused() else {
            print(
                "FAIL clipboard test window unavailable", NSApp.isActive, host.isKeyWindow,
                field.currentEditor() != nil)
            exit(2)
        }
        precondition(
            app.toolbox.title("clipboard") == "⌃⌥B" && app.toolbox.title("guard") == "⌃⌥L"
                && app.toolbox.title("summon") == "⌃⌥P")
        app.toolbox.run("clipboard")
        snapshot(clips.panel!.body, "clipboard-start")
        clips.panel!.body.toggle.performClick(nil)
        clips.checkNow()
        precondition(clips.items.isEmpty && clips.monitoring)
        for marker in [
            "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
            "org.nspasteboard.AutoGeneratedType",
        ] {
            board.clearContents()
            board.setString("not stored", forType: .string)
            board.setString("true", forType: .init(marker))
            clips.checkNow()
        }
        put(" 123456 ")
        put(String(repeating: "abc", count: 11000))
        precondition(clips.items.isEmpty)
        for index in 0...42 { put("test \(index)") }
        precondition(clips.items.count == 40 && clips.items.last == "test 3")
        put("test 22")
        precondition(clips.items.first == "test 22" && clips.items.count == 40 && clips.items.last == "test 3")
        clips.clear()
        clips.checkNow()
        precondition(clips.items.isEmpty)
        clips.setEnabled(false)
        put("during pause")
        clips.setEnabled(true)
        clips.checkNow()
        precondition(clips.items.isEmpty)
        let examples = [
            "周五记得带伞 ☔️", "https://example.com/design", "评审前，先跑一遍新手流程。", "周会纪要\n1. 设计联调\n2. 整理反馈",
            "https://example.com/docs", "下午三点，在小会议室碰一下。",
        ]
        for value in examples.dropLast() { put(value) }
        board.clearContents()
        board.setString(examples.last!, forType: .string)
        try! await Task.sleep(for: .milliseconds(850))
        precondition(clips.items.first == examples.last!)
        weak let old = clips.panel
        snapshot(old!.body, "clipboard")
        old!.body.search.stringValue = "周"
        old!.body.reload()
        precondition(old!.body.rows.count == 2)
        for (code, chars) in [(125, "\u{F701}"), (36, "\r")] {
            let keyWindow = old!
            let key = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: keyWindow.windowNumber, context: nil, characters: chars,
                charactersIgnoringModifiers: chars, isARepeat: false, keyCode: UInt16(code))!
            keyWindow.sendEvent(key)
        }
        precondition(clips.panel == nil && board.string(forType: .string) == examples.first)
        try! await Task.sleep(for: .milliseconds(140))
        precondition(editorFocused())
        precondition(old == nil)
        host.close()
        app.toolbox.run("clipboard")
        clips.panel!.body.rows[3].performClick(nil)
        precondition(clips.panel == nil && board.string(forType: .string) == examples[3])
        clips.delete(examples[3])
        precondition(!clips.items.contains(examples[3]))
        app.toolbox.run("clipboard")
        clips.panel!.body.clear.performClick(nil)
        precondition(clips.items.count == 5)
        clips.panel!.body.clear.performClick(nil)
        precondition(clips.items.isEmpty && board.string(forType: .string) == examples[3])
        app.toolbox.run("clipboard")
        precondition(clips.panel == nil)
        print(
            "PASS clipboard explicit opt-in, timer, exclusion, dedup, limits, pause, search, arrows/Return, copy, clear"
        )
        let pet = app.pet!
        let area = NSScreen.main!.visibleFrame
        let destination = NSPoint(x: area.minX + 20, y: area.midY)
        pet.summon(at: destination)
        try! await Task.sleep(for: .milliseconds(900))
        precondition(abs(pet.panel!.frame.minX - destination.x - 8) < 1.1)
        precondition(!pet.panel!.frame.contains(destination))
        var prefs = pet.settings
        prefs.animate = false
        pet.apply(prefs)
        pet.summon(at: NSPoint(x: area.maxX - 1, y: area.maxY - 1))
        precondition(area.contains(pet.panel!.frame))
        let guardMode = app.deskGuard
        let startingFrame = pet.panel!.frame
        let options = NSApp.presentationOptions
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        }
        func send(_ type: NSEvent.EventType, to panel: GuardPanel, at point: NSPoint) {
            let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            panel.sendEvent(event)
        }
        for kind in [NSEvent.EventType.mouseMoved, .leftMouseDown, .rightMouseDown] {
            app.toolbox.run("guard")
            precondition(
                guardMode.active && !guardMode.following && guardMode.shields.count == 2 && !clips.monitoring)
            precondition(
                guardMode.shields.allSatisfy { !$0.isOpaque && !$0.ignoresMouseEvents && $0.petFrame == nil })
            precondition(guardMode.shields.allSatisfy { $0.styleMask.contains(.nonactivatingPanel) })
            put("during guard")
            app.toolbox.run("clipboard")
            precondition(clips.panel == nil && app.toolbox.assign(nil, to: "guard") != nil)
            let right = guardMode.shields[0]
            let left = guardMode.shields[1]
            send(kind, to: left, at: NSPoint(x: 205, y: 256))
            precondition(guardMode.following && !pet.panel!.isVisible && right.petFrame == nil)
            precondition(abs(left.petFrame!.midX - 205) <= 1 && abs(left.petFrame!.midY - 256) <= 1)
            precondition(left.petFrame!.width > pet.panel!.frame.width)
            send(.leftMouseDragged, to: left, at: NSPoint(x: 533, y: 34))
            precondition(left.petFrame!.contains(NSPoint(x: 533, y: 34)))
            send(.mouseMoved, to: right, at: NSPoint(x: 500, y: 270))
            precondition(left.petFrame == nil && right.petFrame!.contains(NSPoint(x: 500, y: 270)))
            precondition(guardMode.shields.allSatisfy { !$0.isOpaque && $0.backgroundColor.alphaComponent < 0.02 })
            if kind == .mouseMoved {
                let surface = right.contentView!
                snapshot(surface, "guard")
                let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)!
                surface.cacheDisplay(in: surface.bounds, to: bitmap)
                precondition(bitmap.colorAt(x: 10, y: 10)!.alphaComponent < 0.03)
                precondition(
                    bitmap.colorAt(x: bitmap.pixelsWide * 500 / 780, y: bitmap.pixelsHigh / 2)!.alphaComponent
                        > 0.7)
            }
            for point in [
                NSPoint(x: 0, y: 1), NSPoint(x: 779, y: 539), NSPoint(x: 1, y: 539), NSPoint(x: 779, y: 1),
            ] {
                send(.mouseMoved, to: right, at: point)
                precondition(right.petFrame!.contains(point))
            }
            let scroll = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 10, wheel2: 0, wheel3: 0)!
            right.sendEvent(NSEvent(cgEvent: scroll)!)
            precondition(guardMode.shields.filter { $0.petFrame != nil }.count == 1)
            precondition(guardMode.handleKey(key(48, .command)))  // Cmd-Tab
            precondition(guardMode.handleKey(key(124, .control)))  // Ctrl-Right
            precondition(!guardMode.handleKey(key(53, [.command, .option])))
            precondition(!guardMode.handleKey(key(12, [.command, .control])))
            precondition(guardMode.handleKey(key(37, .option)) && guardMode.active)
            if kind == .leftMouseDown {
                precondition(guardMode.handleKey(key(37, [.control, .option])))
            } else {
                app.toolbox.run("guard")
            }
            clips.checkNow()
            precondition(guardMode.shields.isEmpty && !guardMode.active && clips.monitoring && clips.items.isEmpty)
            precondition(
                pet.panel!.isVisible && pet.panel!.frame == startingFrame && NSApp.presentationOptions == options)
        }
        precondition(app.toolbox.assign(ToolKey("G", 5), to: "guard") == nil)
        app.toolbox.run("guard")
        precondition(guardMode.handleKey(key(37, [.control, .option])) && guardMode.active)
        precondition(guardMode.handleKey(key(5, [.control, .option])) && !guardMode.active)
        clips.setEnabled(false)
        prefs.enabled = false
        pet.apply(prefs)
        print(
            "PASS summon & edge placement, transparent shields, pet tracking, edges, switching, shortcut restore, suspended clipboard"
        )
    }
#endif
