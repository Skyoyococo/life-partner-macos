#if DEBUG
    import AppKit
    import BuddyCore

    /// Use only synthetic input delivered to our own views and a private pasteboard.
    @MainActor func testWelcome(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        @MainActor func wait(_ ms: Int = 160) async {
            try! await Task.sleep(for: .milliseconds(ms))
        }
        let m = app.modules!
        let w = app.workbench!
        if ProcessInfo.processInfo.environment["LP_WELCOME"] == "macStatus" {
            await testMacStatus(app, snapshot: snapshot)
            return
        }
        precondition(w.defaults == nil && w.board.name != .general)
        if ProcessInfo.processInfo.environment["LP_CATALOG"] == "1" {
            precondition(m.use(.office, replaceTiles: true, firstRun: true))
            app.pet.apply(PetSettings())
            m.show()
            // Include the manager's first refresh after rendering the actual window.
            await wait(3650)
            let view = w.windows["modules"]!.contentView!
            snapshot(view, "Catalog")
            precondition(m.use(.light, replaceTiles: true, firstRun: true) { _ in true })
            m.showNew()
            await wait(450)
            precondition(m.matches() == Set(PartnerModule.additions))
            precondition(PartnerModule.additions.allSatisfy { !m.allows($0) })
            snapshot(view, "NewTools")
            w.windows.close("modules")
            print("PASS standalone module manager snapshot")
            return
        }
        app.pet.apply(PetSettings())
        precondition(m.use(.light, replaceTiles: true, firstRun: true))
        await wait(300)
        if let pet = app.pet.view, pet.animating {
            func sprite() -> CALayer? {
                pet.layer?.sublayers?.first { $0.name == "Idle sprite" }
            }
            let frame = sprite()!.contents as! CGImage
            precondition(frame.width == 212 && frame.height == 188)
            weak let previous = sprite()
            snapshot(pet, "QingIdle")
            pet.reminding = true
            precondition(sprite() == nil)
            snapshot(pet, "QingReminder")
            pet.reminding = false
            precondition(sprite() != nil)
            pet.job = .working
            precondition(sprite() == nil)
            pet.job = nil
            pet.bagCount = 1
            precondition(sprite() == nil)
            pet.bagCount = 0
            precondition(sprite() != nil)
            pet.react()
            precondition(sprite() == nil)
            pet.sleeping = true
            precondition(!pet.animating && sprite() == nil)
            pet.sleeping = false
            precondition(pet.animating && sprite() != nil)
            app.pet.setCapturing(true)
            precondition(!pet.animating && sprite() == nil)
            app.pet.setCapturing(false)
            await wait(320)
            precondition(previous == nil)
            if pet.animating { precondition(sprite() != nil) }
            print("PASS idle sprite, reminder, job, backpack, reaction, sleep and hidden state")
        }
        let custom = QuickLayout(toolIDs: app.toolbox.items.map(\.id), stored: ["record.water"])
        app.saveQuickLayout(custom)
        precondition(
            !m.use(.full, replaceTiles: true) { alert in
                precondition(alert.informativeText.contains("侧键") && alert.informativeText.contains("快记"))
                return false
            })
        precondition(app.quickLayout == custom && m.policy == WorkspacePreset.light.policy)
        for preset in [WorkspacePreset.full, .office, .life, .light] {
            app.saveQuickLayout(custom)
            precondition(m.use(preset, replaceTiles: false) { _ in true })
            precondition(app.quickLayout == custom && m.policy == preset.policy)
            precondition(m.use(preset, replaceTiles: true) { _ in true })
            precondition(app.quickLayout.visible == preset.tiles)
            precondition(app.toolbox.activeItems.contains(where: { $0.id == "modules" }))
            precondition(app.pet.settings.character == "qing" && !w.phone.running && w.quota.idle)
            precondition(!app.clipboard.monitoring && app.handRemote.mode == nil && !w.ring.sideButton.listening)
            print("Workspace", preset.title, preset.modules.count, app.toolbox.activeItems.count)
        }
        let old = app.pet.settings
        app.showWelcome(firstRun: true)
        await wait(260)
        weak var guide: WelcomeView?
        guide = app.welcome?.contentView as? WelcomeView
        precondition(guide?.selected == .light)
        let film = PracticeRecording()
        func frame(_ x: CGFloat, _ y: CGFloat, _ seconds: Double, down: Bool = false, editor: ShotPanel? = nil) {
            film?.capture(guide!, editor: editor, at: NSPoint(x: x, y: y), down: down, seconds: seconds)
        }
        snapshot(guide!, "Welcome")
        frame(679, 140, 1.7)
        frame(678, 195, 0.28, down: true)
        guide!.choices[.office]!.performClick(nil)
        precondition(guide!.selected == .office && m.policy == WorkspacePreset.light.policy)
        snapshot(guide!, "Office")
        frame(678, 195, 1.05)
        frame(659, 434, 0.42, down: true)
        guide!.next.performClick(nil)
        await wait()
        precondition(guide!.practicing && m.policy == WorkspacePreset.office.policy)
        precondition(app.pet.settings == old)
        snapshot(guide!, "Practice")
        frame(659, 434, 1.5)
        @MainActor func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ count: Int = 1) {
            let field = guide!.field
            let window = field.window!
            let point = field.convert(NSPoint(x: x, y: y), to: nil)
            let e = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1)!
            switch type {
            case .leftMouseDown: field.mouseDown(with: e)
            case .leftMouseDragged: field.mouseDragged(with: e)
            default: field.mouseUp(with: e)
            }
        }
        event(.leftMouseDown, 161, 225)
        frame(161, 225, 0.5, down: true)
        await wait(465)
        frame(161, 225, 0.64, down: true)
        event(.leftMouseDragged, 208, 210)
        frame(208, 210, 0.18, down: true)
        event(.leftMouseDragged, 259, 192)
        await wait()
        precondition(guide!.field.ring?.selection == 1)
        snapshot(guide!, "Wheel")
        frame(259, 192, 1.55, down: true)
        event(.leftMouseUp, 259, 192)
        precondition(guide!.completed == [.hold] && guide!.field.idle && app.language.translation == nil)
        frame(259, 192, 1.1)
        event(.leftMouseDown, 60, 406)
        frame(60, 406, 0.64, down: true)
        event(.leftMouseDragged, 115, 353)
        snapshot(guide!, "Drag")
        frame(115, 353, 0.42, down: true)
        event(.leftMouseDragged, 139, 301)
        frame(139, 301, 0.44, down: true)
        event(.leftMouseDragged, 160, 218)
        await wait(450)
        precondition(guide!.field.ring != nil)
        frame(160, 218, 0.74, down: true)
        event(.leftMouseDragged, 85, 180)
        await wait()
        precondition(guide!.field.ring?.selection == 6)
        snapshot(guide!, "Drop")
        frame(85, 180, 1.48, down: true)
        event(.leftMouseUp, 85, 180)
        precondition(w.bag.items.isEmpty && w.fileUse.targets.isEmpty && guide!.field.idle)
        frame(85, 180, 1.1)
        event(.leftMouseDown, 167, 220)
        frame(167, 220, 0.18, down: true)
        event(.leftMouseUp, 167, 220)
        frame(167, 220, 0.12)
        event(.leftMouseDown, 167, 220, 2)
        event(.leftMouseUp, 167, 220, 2)
        await wait()
        precondition(guide!.completed.count == 3 && app.capture.editors.count == 1)
        let editor = app.capture.editors[0]
        snapshot(editor.contentView!, "DemoShot")
        frame(167, 220, 1.0, editor: editor)
        editor.select(.box)
        frame(199, 72, 0.62, down: true, editor: editor)
        let origin = editor.frame
        let canvas = editor.canvas
        func annotate(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            let p = canvas.convert(.init(x: x, y: canvas.bounds.height - y), to: nil)
            let e = NSEvent.mouseEvent(
                with: type, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            editor.sendEvent(e)
        }
        annotate(.leftMouseDown, 47, 105)
        frame(153, 255, 0.28, down: true, editor: editor)
        annotate(.leftMouseDragged, 176, 134)
        frame(282, 284, 0.32, down: true, editor: editor)
        annotate(.leftMouseDragged, 296, 149)
        annotate(.leftMouseUp, 296, 149)
        precondition(editor.frame == origin && canvas.marks.count == 1 && canvas.marks[0].tool == .box)
        frame(402, 299, 1.65, editor: editor)
        snapshot(editor.contentView!, "Annotated")
        editor.close()
        precondition(app.capture.editors.isEmpty)
        snapshot(guide!, "Practiced")
        frame(647, 440, 1.85)
        film?.finish()
        event(.leftMouseDown, 60, 406)
        event(.leftMouseDragged, 161, 222)
        event(.leftMouseUp, 161, 222)
        precondition(guide!.field.idle && w.bag.items.isEmpty)
        event(.leftMouseDown, 161, 225)
        event(.leftMouseDragged, 202, 251)
        event(.leftMouseUp, 202, 251)
        precondition(guide!.field.idle)
        guide!.lessons[.hold]!.performClick(nil)
        precondition(guide!.field.ring != nil)
        app.welcome!.close()
        await wait(450)
        precondition(app.welcome == nil && guide == nil)
        let quick = QuickView(app)
        try! quick.refresh()
        let window = NSPanel(contentRect: quick.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = quick
        quick.statusButton?.start(page: nil)
        await wait(575)
        snapshot(quick, "WorkQuick")
        quick.showTools()
        snapshot(quick.toolboxView!, "Toolbox")
        window.contentView = nil
        window.close()
        m.show()
        await wait(650)
        weak var modulePanel: DeskPanel?
        modulePanel = w.windows["modules"]
        snapshot(modulePanel!.contentView!, "Modules")
        m.area = .work
        await wait(260)
        precondition(m.matches() == Set(ModuleArea.work.modules))
        snapshot(modulePanel!.contentView!, "Files")
        m.filter = "拖放轮盘"
        precondition(m.matches().isSuperset(of: [.wheel, .dropWheel, .pet, .pocket]))
        m.filter = ""
        m.area = nil
        app.showWelcome()
        await wait()
        snapshot(app.welcome!.contentView!, "Presets")
        app.welcome!.close()
        w.windows.close("modules")
        await wait(420)
        precondition(modulePanel == nil && app.welcome == nil && w.windows.panels.isEmpty)
        print("PASS 4.2 starter profiles, opt-in confirmation, preset migration, ring, mock drag, editor, cleanup")
        await testMacStatus(app, snapshot: snapshot)
    }
#endif
