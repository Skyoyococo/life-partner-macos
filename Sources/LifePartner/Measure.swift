#if LIFEPARTNER_PROFILE
    import AppKit
    import BuddyCore

    @MainActor
    func measure(_ app: AppDelegate) {
        func report(_ stage: String) {
            var info = task_vm_info_data_t()
            var length = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(length)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &length)
                }
            }
            precondition(status == KERN_SUCCESS)
            print(stage, String(format: "%.1f MiB", Double(info.phys_footprint) / 1_048_576))
        }
        Task { @MainActor in
            try! await Task.sleep(for: .seconds(1))
            report("Status item")
            let stages = [
                "modules", "duty", "audio", "wheelSettings", "adaptive", "downloads", "desk", "queue", "replay",
                "interruptions", "games", "earnings", "memory", "drawer", "inputRules", "quickLog",
                "countdown", "readingSettings", "player",
            ]
            if let sample = ProcessInfo.processInfo.environment["LIFEPARTNER_COLD"] {
                func wakes() -> (UInt64, UInt64)? {
                    var info = rusage_info_v4()
                    let result = withUnsafeMutablePointer(to: &info) {
                        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { ptr in
                            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, ptr)
                        }
                    }
                    guard result == 0 else { return nil }
                    return (info.ri_interrupt_wkups, info.ri_pkg_idle_wkups)
                }
                func sampleIdle() async {
                    let before = wakes()
                    let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                    let start = ProcessInfo.processInfo.systemUptime
                    try! await Task.sleep(for: .seconds(5))
                    if let before, let after = wakes() {
                        print(
                            "Interrupt wakeups / package idle wakeups (5s)", after.0 - before.0, after.1 - before.1
                        )
                    }
                    let used = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu) / 1_000_000_000
                    print(
                        "Idle CPU for 5s",
                        String(format: "%.2f%%", 100 * used / (ProcessInfo.processInfo.systemUptime - start)))
                }
                if sample == "idle" || sample == "minimal" || sample == "enabled" {
                    if sample == "enabled" {
                        for module in PartnerModule.allCases { app.modules.set(module, enabled: true) }
                    }
                    if sample == "minimal" {
                        for module in PartnerModule.allCases { app.modules.set(module, enabled: false) }
                        precondition(app.toolbox.activeItems.map(\.id) == ["modules"])
                    }
                    await sampleIdle()
                    report(sample)
                } else if let preset = WorkspacePreset(rawValue: sample) {
                    precondition(app.modules.use(preset, replaceTiles: true, firstRun: true) { _ in true })
                    app.pet.apply(PetSettings())
                    precondition(app.pet.view?.pack?.manifest.name == "小青")
                    precondition(
                        !app.workbench.phone.running && !app.clipboard.monitoring && app.workbench.quota.idle)
                    await sampleIdle()
                    report("Preset " + sample)
                } else if sample == "macStatus" || sample == "macStatusOff" {
                    precondition(app.modules.use(.light, replaceTiles: true, firstRun: true))
                    let enabled = sample == "macStatus"
                    app.modules.set(.macStatus, enabled: enabled)
                    precondition(app.pet.panel == nil && app.quick == nil)
                    for pass in 1...12 {
                        app.toggleMenu()
                        app.popover?.behavior = .applicationDefined
                        weak var quick: QuickView?
                        weak var button: MacStatusButton?
                        weak var page: MacStatusPage?
                        quick = app.quick
                        button = quick?.statusButton
                        precondition(quick != nil && (button?.sampling == true) == enabled)
                        try! await Task.sleep(for: .milliseconds(pass == 1 ? 710 : 95))
                        if pass == 1 {
                            report("Quick panel " + sample)
                            await sampleIdle()
                        }
                        if enabled {
                            quick?.showMacStatus()
                            page = quick?.statusPage
                            precondition(page != nil)
                            try! await Task.sleep(for: .milliseconds(pass == 1 ? 380 : 90))
                            if pass == 1 {
                                report("Mac status details")
                                await sampleIdle()
                                report("Details after 5s")
                                precondition(button?.data.latest?.memory != nil)
                            }
                        }
                        app.popover?.performClose(nil)
                        for _ in 0..<24 where quick != nil || button != nil || page != nil {
                            try! await Task.sleep(for: .milliseconds(40))
                        }
                        precondition(quick == nil && button == nil && page == nil && app.quick == nil)
                        if pass == 1 || pass.isMultiple(of: 3) { report("Quick closed #\(pass)") }
                    }
                    await sampleIdle()
                    report("After 12 cycles " + sample)
                } else if sample == "guide" {
                    precondition(app.modules.use(.light, replaceTiles: true, firstRun: true))
                    app.pet.apply(PetSettings())
                    for i in 1...12 {
                        app.showWelcome(firstRun: true)
                        weak let panel = app.welcome
                        weak let content = panel?.contentView as? WelcomeView
                        try! await Task.sleep(for: .milliseconds(165))
                        if i == 1 {
                            report("Welcome open")
                            try! await Task.sleep(for: .milliseconds(550))
                            report("Welcome settled")
                        }
                        content?.next.performClick(nil)
                        if i == 1 {
                            try! await Task.sleep(for: .milliseconds(400))
                            report("Practice before wheel")
                        }
                        content?.lessons[i.isMultiple(of: 2) ? .file : .hold]?.performClick(nil)
                        weak let ring = content?.field.ring
                        precondition(panel != nil && content != nil && ring != nil)
                        try! await Task.sleep(for: .milliseconds(130))
                        if i == 1 { report("Guide with wheel") }
                        app.welcome?.close()
                        for _ in 1...25 where panel != nil || content != nil || ring != nil {
                            try! await Task.sleep(for: .milliseconds(35))
                        }
                        precondition(panel == nil && content == nil && ring == nil && app.welcome == nil)
                        if i == 1 || i.isMultiple(of: 3) { report("Guide closed #\(i)") }
                    }
                    await sampleIdle()
                    report("With pet after 12 guide cycles")
                } else if sample == "guideExport" {
                    // Same editor, image encoder and export path as a real 24-step tutorial.
                    // Only locally drawn sample frames, never the user's screen.
                    let work = app.workbench!
                    precondition(work.root == nil && work.defaults == nil)
                    app.modules.set(.tutorial, enabled: true)
                    let fm = FileManager.default
                    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try! fm.createDirectory(at: root, withIntermediateDirectories: false)
                    defer { try? fm.removeItem(at: root) }
                    weak var owner: BriefStudio?
                    weak var panel: DeskPanel?
                    do {
                        let studio = work.plus.resolve(.tutorial) as! BriefStudio
                        owner = studio
                        for i in 1...25 {
                            autoreleasepool {
                                let bitmap = ImageOps.context(2048, 1280)!
                                bitmap.setFillColor(ImageOps.color(0xEDF5FC))
                                bitmap.fill(CGRect(x: 0, y: 0, width: 2048, height: 1280))
                                for row in 0..<16 {
                                    bitmap.setFillColor(ImageOps.color(row == i % 16 ? 0x25A782 : 0x8BA9AD))
                                    bitmap.fill(CGRect(x: 65, y: 90 + 70 * row, width: 1340 + 17 * i, height: 38))
                                }
                                studio.accept(bitmap.makeImage()!, source: nil)
                                if i <= BriefExport.maxSteps {
                                    studio.add(
                                        PictureNote(
                                            from: .init(x: 70, y: 210), to: .init(x: 400, y: 280),
                                            in: .init(width: 2048, height: 1280), text: "点击示例按钮 \(i)"))
                                }
                            }
                            try! await Task.sleep(for: .milliseconds(85))
                            if [1, 8, 16, 24].contains(i) { report("Tutorial step \(i)") }
                        }
                        panel = studio.window
                        precondition(
                            panel != nil && studio.ready && studio.pages.count == 24 && studio.current == 23)
                        print("Compressed tutorial bytes", studio.pages.reduce(0) { $0 + $1.png.count })
                        try! autoreleasepool {
                            let dir = try BriefExport.write(studio.pages, name: "示例", tutorial: true, to: root)
                            let pdf = CGPDFDocument(dir.appendingPathComponent("Guide.pdf") as CFURL)
                            precondition(pdf?.numberOfPages == 24)
                            let contents = try fm.contentsOfDirectory(atPath: dir.path)
                            precondition(contents.filter { $0.hasSuffix(".png") }.count == 24)
                        }
                        report("Tutorial after export")
                        work.windows.close("tutorial")
                        precondition(studio.image == nil && studio.pages.isEmpty && work.plus[.tutorial] == nil)
                    }
                    await sampleIdle()
                    precondition(owner == nil && panel == nil)
                    report("Tutorial after closing")
                    var info = rusage_info_v4()
                    let result = withUnsafeMutablePointer(to: &info) {
                        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { ptr in
                            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, ptr)
                        }
                    }
                    precondition(result == 0)
                    print(
                        "Tutorial lifetime peak",
                        String(format: "%.1f MiB", Double(info.ri_lifetime_max_phys_footprint) / 1_048_576))
                    print("PASS 24-step image cap, pagination, export and editor release")
                } else if sample == "companion" {
                    let work = app.workbench!
                    let catalog = PartnerModule.additions
                    precondition(work.defaults == nil && work.board.name != .general && !work.phone.running)
                    print(
                        "Catalog", catalog.count, "new modules,", app.toolbox.items.count,
                        "tool entries including", work.routines.items.count, "routines")
                    precondition(catalog.count == 14 && app.toolbox.items.count == 96)
                    precondition(
                        app.toolbox.staticTools.count + work.routines.items.count == app.toolbox.items.count)
                    precondition(app.modules.use(.full, replaceTiles: false, firstRun: true) { _ in true })
                    report("Full preset without active pet")
                    for round in 1...10 {
                        for feature in catalog {
                            let id = feature.rawValue
                            app.modules.set(feature, enabled: true)
                            autoreleasepool { app.toolbox.run(id) }
                            weak let panel = work.windows[id]
                            weak let content = panel?.contentView
                            weak let owner: AnyObject? = work.plus[feature]
                            precondition(panel != nil && content != nil && owner != nil, "Missing panel " + id)
                            try! await Task.sleep(for: .milliseconds(108))
                            if round == 1 { report("Using " + id) }
                            if round.isMultiple(of: 2) { work.windows.close(id) }
                            app.modules.set(feature, enabled: false)
                            for _ in 0..<35 where panel != nil || content != nil || owner != nil {
                                try! await Task.sleep(for: .milliseconds(40))
                            }
                            if panel != nil || content != nil || owner != nil {
                                print("Retained", id, round, panel != nil, content != nil, owner != nil)
                            }
                            precondition(
                                panel == nil && content == nil && owner == nil && work.plus[feature] == nil,
                                "Retained \(id) #\(round), panel=\(panel != nil), content=\(content != nil), session=\(owner != nil)"
                            )
                            precondition(
                                work.windows.panels.isEmpty && !work.phone.running && !app.clipboard.monitoring
                                    && work.quota.idle)
                        }
                        try! await Task.sleep(for: .milliseconds(350))
                        report("After closing #\(round*catalog.count)")
                    }
                    await sampleIdle()
                    report("Settled after 140 panel releases")
                    print("PASS 14 switches · 140 panel, hosting view and session releases")
                } else if sample == "switches" {
                    app.pet.apply(PetSettings())
                    for i in 1...20 {
                        for preset in [WorkspacePreset.full, .office, .life, .light] {
                            precondition(
                                app.modules.use(preset, replaceTiles: true, firstRun: false) { _ in true })
                            precondition(
                                app.modules.policy == preset.policy && app.quickLayout.visible == preset.tiles)
                            try! await Task.sleep(for: .milliseconds(32))
                        }
                        precondition(
                            !app.workbench.phone.running && !app.clipboard.monitoring && app.workbench.quota.idle)
                        if i == 1 || i.isMultiple(of: 5) { report("Profile switches #\(i * 4)") }
                    }
                    await sampleIdle()
                    report("With pet after 80 changes")
                } else if sample == "edition" || sample == "control" || sample == "tools32" {
                    let work = app.workbench!
                    precondition(work.defaults == nil && work.board.name != .general)
                    let keys =
                        sample == "tools32"
                        ? ["magicSettings", "fileUse", "quota"]
                        : sample == "control"
                            ? ["wheelSettings", "adaptive", "queue", "duty", "audio", "downloads"]
                            : ["drawer", "inputRules", "quickLog", "countdown", "readingSettings", "player"]
                    for round in 1...20 {
                        for key in keys {
                            if key == "quickLog" {
                                work.quickLog.show("早上九点一支，午饭26元")
                            } else {
                                app.toolbox.run(key)
                            }
                            weak let win = work.windows[key]
                            weak let content = win?.contentView
                            precondition(win != nil && content != nil, "Missing " + key)
                            try! await Task.sleep(for: .milliseconds(135))
                            if round == 1 { report("Using " + key) }
                            work.windows.close(key)
                            for _ in 1...25 where win != nil || content != nil {
                                try! await Task.sleep(for: .milliseconds(40))
                            }
                            precondition(
                                win == nil && content == nil && work.windows.panels.isEmpty, "Retained " + key)
                        }
                        precondition(
                            !work.inputRules.observing && work.quickLog.voice.idle && work.quickLog.drafts.isEmpty
                                && work.reader.idle && !work.countdown.running && work.duty.power.idle
                                && !work.ring.sideButton.listening && work.drawer.tabs.isEmpty
                                && app.capture.attachments.idle && !work.phone.running
                                && work.quota.idle && !work.magic.active && !work.fileUse.busy
                                && work.fileUse.targets.isEmpty && work.fileUse.results.isEmpty)
                        if round == 1 || round % 5 == 0 { report("Panels closed #\(round)") }
                    }
                    await sampleIdle()
                    report("After \(keys.count * 20) releases")
                } else if sample == "petWheel" || sample == "magicWheel" {
                    var prefs = PetSettings()
                    prefs.character = "qing"
                    prefs.animate = false
                    app.pet.apply(prefs)
                    let wheel = app.workbench.ring
                    var layout = wheel.layout
                    layout.delay = 200
                    wheel.update(layout)
                    let pet = app.pet.panel!
                    let p = NSPoint(x: pet.frame.width / 2, y: pet.frame.height / 2)
                    @MainActor func press(_ type: NSEvent.EventType, at point: NSPoint) {
                        let e = NSEvent.mouseEvent(
                            with: type, location: point, modifierFlags: sample == "magicWheel" ? [.option] : [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pet.windowNumber,
                            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
                        pet.sendEvent(e)
                    }
                    try! await Task.sleep(for: .milliseconds(350))
                    report("Static pet")
                    for i in 1...12 {
                        press(.leftMouseDown, at: p)
                        try! await Task.sleep(for: .milliseconds(310))
                        weak let window = wheel.panel
                        weak let glass = window?.contentView
                        precondition(glass is NSVisualEffectView)
                        let frame = window!.frame
                        let count = sample == "magicWheel" ? 8 : 6
                        precondition(app.workbench.magic.previewing == (count == 8))
                        for index in 0..<count {
                            let a = Double(index) * .pi * 2 / Double(count)
                            let target = NSPoint(x: frame.midX + 102 * sin(a), y: frame.midY + 102 * cos(a))
                            press(.leftMouseDragged, at: pet.convertPoint(fromScreen: target))
                            try! await Task.sleep(for: .milliseconds(24))
                        }
                        if i == 1 || i == 12 { report("Wheel open #\(i)") }
                        press(.leftMouseUp, at: p)
                        try! await Task.sleep(for: .milliseconds(180))
                        precondition(wheel.isIdle && window == nil && glass == nil && !app.workbench.magic.active)
                        if i % 3 == 0 { report("Wheel closed #\(i)") }
                    }
                    await sampleIdle()
                    report("Static pet after 12 cycles")
                    prefs.enabled = false
                    app.pet.apply(prefs)
                } else if sample == "pet" || sample == "loop" {
                    var prefs = PetSettings()
                    prefs.character = "qing"
                    app.pet.apply(prefs)
                    precondition(app.pet.view?.pack != nil)
                    await sampleIdle()
                    report("Pet active")
                    if sample == "loop", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                        print("Skipped animation loop because Reduce Motion is enabled")
                        precondition(!app.pet.view!.animating)
                    } else if sample == "loop" {
                        precondition(app.pet.view!.animating)
                        for _ in 1...3 {
                            await sampleIdle()
                            report("Long idle")
                        }
                        for _ in 1...10 {
                            app.pet.view!.react()
                            try! await Task.sleep(for: .milliseconds(100))
                            app.pet.view!.sleeping = true
                            precondition(!app.pet.view!.animating)
                            app.pet.view!.sleeping = false
                            precondition(app.pet.view!.animating)
                        }
                        await sampleIdle()
                        report("Rested with motion")
                    }
                    prefs.enabled = false
                    app.pet.apply(prefs)
                } else {
                    precondition(stages.contains(sample))
                    for pass in 1...3 {
                        app.toolbox.run(sample)
                        let work = app.workbench!
                        weak let window = work.windows[sample]
                        weak let content = window?.contentView
                        precondition(window != nil && content != nil)
                        if sample == "games" {
                            try! await Task.sleep(for: .milliseconds(350))
                            report("Waiting at game menu")
                            work.arcade.run?.play()
                        }
                        try! await Task.sleep(for: .milliseconds(650))
                        report(sample + " open #\(pass)")
                        if sample == "games", pass == 1 {
                            let before = work.arcade.run?.snake.body
                            for second in 1...5 {
                                try! await Task.sleep(for: .seconds(1))
                                report("Snake active \(second)s")
                                if second == 1 {
                                    precondition(
                                        work.arcade.run?.snake.body != before && work.arcade.run?.hasTimer == true)
                                }
                            }
                        }
                        work.windows.close(sample)
                        try! await Task.sleep(for: .milliseconds(750))
                        precondition(window == nil && content == nil)
                        report(sample + " closed #\(pass)")
                    }
                    await sampleIdle()
                    report(sample + " rested")
                }
                print("PASS cold", sample)
                app.clipboard.board.releaseGlobally()
                NSApp.terminate(nil)
                return
            }
            var prefs = PetSettings()
            app.pet.apply(prefs)
            try! await Task.sleep(for: .seconds(2))
            precondition(app.pet.view?.pack != nil)
            if let view = app.pet.view, !view.animating {
                // In a locked/occluded session there is no on-screen animation. Exercise every tile offscreen.
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = graphics
                for i in 0..<40 { view.render(elapsed: Double(i) / 5) }
                NSGraphicsContext.restoreGraphicsState()
                report("Pet (offscreen render)")
            } else {
                report("Animated pet")
            }
            weak let pet = app.pet.view
            prefs.enabled = false
            app.pet.apply(prefs)
            try! await Task.sleep(for: .seconds(1))
            precondition(pet == nil)
            report("After hiding pet")
            prefs.enabled = true
            prefs.character = "qing"
            app.pet.apply(prefs)
            try! await Task.sleep(for: .seconds(7))
            precondition(app.pet.view?.pack?.manifest.name == "小青")
            report("Little Qing (one full cycle)")
            weak let animated = app.pet.view
            prefs.enabled = false
            app.pet.apply(prefs)
            try! await Task.sleep(for: .seconds(1))
            precondition(animated == nil)
            report("After hiding Little Qing")
            app.toggleMenu()
            try! await Task.sleep(for: .milliseconds(500))
            precondition(app.popover?.isShown == true)
            app.quick?.cards[0].performClick(nil)
            try! await Task.sleep(for: .seconds(1))
            report("Quick entry")
            weak let quick = app.quick
            app.popover?.performClose(nil)
            try! await Task.sleep(for: .seconds(1))
            precondition(quick == nil)
            report("After quick entry")
            app.openToolbox()
            try! await Task.sleep(for: .milliseconds(500))
            weak let tools = app.quick?.toolboxView
            precondition(tools != nil)
            report("Toolbox")
            app.popover?.performClose(nil)
            app.toolDesktop.show(.medium)
            try! await Task.sleep(for: .seconds(1))
            weak let card = app.toolDesktop.panel?.contentView
            precondition(tools == nil && card != nil)
            report("Toolbox widget")
            app.toolDesktop.show(.hidden)
            try! await Task.sleep(for: .seconds(1))
            precondition(card == nil)
            report("After hiding widget")
            let clips = app.clipboard!
            precondition(clips.board.name != .general)
            clips.setEnabled(true)
            for i in 0..<ClipboardHistory.limit {
                clips.board.clearContents()
                clips.board.setString("Example \(i) " + String(repeating: "x", count: 32700), forType: .string)
                clips.checkNow()
            }
            precondition(clips.items.count == ClipboardHistory.limit)
            try! await Task.sleep(for: .milliseconds(550))
            report("Clipboard in background, 40 x 32 KiB")
            clips.toggle()
            weak let clipPanel = clips.panel
            try! await Task.sleep(for: .milliseconds(450))
            report("Clipboard open")
            clips.close()
            clips.clear()
            clips.setEnabled(false)
            // The paste queue uses the same private board later in this run.
            try! await Task.sleep(for: .milliseconds(500))
            precondition(clipPanel == nil && !clips.monitoring)
            report("After closing and clearing clipboard")
            for loop in 1...3 {
                app.openStatistics()
                try! await Task.sleep(for: .seconds(1))
                report("Dashboard #\(loop)")
                weak let board = app.dashboard
                weak let statsWindow = app.window
                app.window?.performClose(nil)
                try! await Task.sleep(for: .seconds(2))
                precondition(app.dashboard == nil && board == nil)
                print("Stats window released", statsWindow == nil)
                report("After close #\(loop)")
            }
            for pass in 1...2 {
                for (tool, key) in [
                    ("note", "note"), ("receipt", "receipt"), ("bag", "bag"), ("routines", "routines"),
                    ("rest", "rest"), (DevTool.json.id, "dev"), ("phone", "phone"),
                ] {
                    app.toolbox.run(tool)
                    try! await Task.sleep(for: .milliseconds(270))
                    weak let opened = app.workbench.windows[key]
                    weak let hierarchy = opened?.contentView
                    precondition(opened != nil && !app.workbench.phone.running, "missing panel " + key)
                    if pass == 1 { report("Using " + tool) }
                    app.workbench.windows.close(key)
                    try! await Task.sleep(for: .milliseconds(460))
                    print("Released", key, opened == nil, hierarchy == nil)
                    precondition(app.workbench.windows.panels.isEmpty && opened == nil && hierarchy == nil)
                }
                report("New panels closed #" + String(pass))
            }
            let work = app.workbench!
            for pass in 1...3 {
                for key in stages {
                    app.toolbox.run(key)
                    weak let opened = work.windows[key]
                    weak let view = opened?.contentView
                    precondition(opened != nil, key)
                    if key == "games" {
                        work.arcade.run?.choose(.snake)
                        work.arcade.run?.play()
                    }
                    try! await Task.sleep(for: .milliseconds(280))
                    if pass == 1 { report("Partner using " + key) }
                    weak var editorSession: JournalSession?
                    if key == "memory" {
                        editorSession = work.memory.session
                        precondition(editorSession != nil)
                        editorSession?.editor = MemoryNote("草稿", body: "仅用于测试")
                        for _ in 0..<60 where opened?.attachedSheet == nil {
                            try! await Task.sleep(for: .milliseconds(50))
                        }
                        precondition(opened?.attachedSheet != nil)
                        editorSession?.editor = nil
                        for _ in 0..<60 where opened?.attachedSheet != nil {
                            try! await Task.sleep(for: .milliseconds(50))
                        }
                        precondition(opened?.attachedSheet == nil)
                    }
                    work.windows.close(key)
                    try! await Task.sleep(for: .milliseconds(415))
                    precondition(
                        opened == nil && view == nil && editorSession == nil && work.windows.panels.isEmpty,
                        "Retained " + key)
                }
                report("Partner panels closed #" + String(pass))
                precondition(
                    work.arcade.run == nil && work.memory.session == nil && work.interruptions.timer == nil)
                precondition(
                    !work.phone.running && !work.downloads.running && !work.duty.running && !work.sound.observing)
            }
            for module in PartnerModule.allCases { app.modules.set(module, enabled: false) }
            try! await Task.sleep(for: .seconds(1))
            precondition(app.toolbox.activeItems.map(\.id) == ["modules"])
            report("After disabling every optional module")
            clips.board.releaseGlobally()
            print("PASS release profile · 57 panel releases")
            NSApp.terminate(nil)
        }
    }
#endif
