#if DEBUG
    import AppKit
    import BuddyCore

    @MainActor private func checkModuleUpgrade(_ app: AppDelegate) {
        let suite = "local.wkbuddy.tests.5." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let newFeatures = Set(PartnerModule.additions)
        let oldChoices = Set(PartnerModule.allCases).subtracting(newFeatures)
        let keys = ["guard": "saved.custom.command", "area": "saved.custom.area"]
        let tiles = ["water", "tool.area", "tool.translate"]
        for disabled in [[], ["clipboard", "volume", "receipt", "pet", "screenshots"]] {
            defaults.removePersistentDomain(forName: suite)
            defaults.set(true, forKey: "modules.configured31")
            defaults.set(true, forKey: FirstLaunch.key)
            defaults.set(disabled, forKey: FirstLaunch.modulesKey)
            defaults.set(keys, forKey: "toolShortcuts")
            defaults.set(tiles, forKey: FirstLaunch.layoutKey)
            let old = ModulePolicy(stored: disabled)
            let migrated = ModuleManager(app, defaults: defaults)
            precondition(migrated.policy.disabled == old.disabled.union(newFeatures))
            precondition(oldChoices.allSatisfy { migrated.allows($0) == old.allows($0) })
            precondition(defaults.dictionary(forKey: "toolShortcuts") as? [String: String] == keys)
            precondition(defaults.stringArray(forKey: FirstLaunch.layoutKey) == tiles)
            var saved = migrated.policy
            saved.set(.groupWait, enabled: true)
            defaults.set(saved.stored, forKey: FirstLaunch.modulesKey)
            let reopened = ModuleManager(app, defaults: defaults)
            precondition(reopened.policy == saved && reopened.allows(.groupWait))
        }
        defaults.removePersistentDomain(forName: suite)
        precondition(FirstLaunch.seedIfNew(hasLedger: false, defaults: defaults))
        let fresh = ModuleManager(app, defaults: defaults)
        precondition(fresh.policy == WorkspacePreset.light.policy)
        print("PASS 5.0 new install, upgrade from full/custom, next launch and unchanged keys / layout")
    }

    @MainActor func testCompanions(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let w = app.workbench!
        let m = app.modules!
        precondition(w.defaults == nil && w.root == nil && w.board.name != .general)
        precondition(Set(w.plus.groups.flatMap(\.items).map(\.id)) == Set(PartnerModule.additions.map(\.id)))
        checkModuleUpgrade(app)
        m.newOnly = true
        precondition(m.matches() == Set(PartnerModule.additions))
        precondition(m.matches(activeOnly: [.pet, .growth, .carryOver]) == [.growth, .carryOver])
        m.filter = "圈图提需求"
        precondition(m.matches() == [.requests])
        m.filter = ""
        m.newOnly = false
        for feature in PartnerModule.additions {
            precondition(m.allows(feature))
            let text = UsageTip.section(feature)!
            precondition(
                text.count > 60 && !text.contains("](Tools") && !text.contains("<img") && !text.contains("## "))
        }
        func shot(_ feature: PartnerModule) async {
            try? await Task.sleep(for: .milliseconds(190))
            guard let panel = w.windows[feature.rawValue], let content = panel.contentView else {
                fatalError(feature.title)
            }
            snapshot(content, "50-" + feature.rawValue)
        }
        func exampleImage(_ lines: [String], code: String? = nil) -> CGImage {
            let stamp = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 888, pixelsHigh: 404, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: stamp)
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 888, height: 404).fill()
            NSColor(0xD7F4E5).setFill()
            NSRect(x: 0, y: 264, width: 888, height: 140).fill()
            for (i, title) in lines.enumerated() {
                (title as NSString).draw(
                    at: NSPoint(x: 75, y: 303 - i * 121),
                    withAttributes: [
                        .font: NSFont.systemFont(ofSize: 50, weight: .bold), .foregroundColor: NSColor.ink,
                    ])
            }
            if let code, let qr = ImageIOKit.qr(code, size: 235) {
                let ctx = NSGraphicsContext.current!.cgContext
                ctx.interpolationQuality = .none
                ctx.draw(qr, in: CGRect(x: 605, y: 18, width: qr.width, height: qr.height))
            }
            NSGraphicsContext.restoreGraphicsState()
            return stamp.cgImage!
        }
        let image = exampleImage(["Life Partner", "视频会员", "¥39.00"])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        for feature in [PartnerModule.requests, .tutorial] {
            let studio = w.plus.resolve(feature) as! BriefStudio
            studio.accept(image, source: nil)
            studio.add(
                PictureNote(
                    from: CGPoint(x: 51, y: 140), to: CGPoint(x: 312, y: 221), in: CGSize(width: 888, height: 404),
                    text: "会员名称旁边显示剩余天数"))
            if feature == .tutorial { studio.accept(image, source: nil) }
            studio.add(
                PictureNote(
                    from: CGPoint(x: 56, y: 291), to: CGPoint(x: 274, y: 363), in: CGSize(width: 888, height: 404),
                    text: "金额旁标注每月或每年"))
            precondition(studio.ready)
            if studio.tutorial {
                let original = studio.pages.map(\.id)
                studio.move(-1)
                precondition(studio.pages.map(\.id) == Array(original.reversed()) && studio.current == 0)
                studio.move(1)
                precondition(studio.pages.map(\.id) == original && studio.current == 1)
            } else {
                studio.pages[0].notes[0].done = true
            }
            await shot(feature)
            studio.copyImage()
            precondition(w.board.data(forType: .png) != nil)
            let output = try! BriefExport.write(studio.pages, name: "A < B", tutorial: studio.tutorial, to: folder)
            let web = try! String(contentsOf: output.appendingPathComponent("index.html"), encoding: .utf8)
            precondition(web.contains("A &lt; B") && web.contains("step-1.png"))
            precondition(
                CGPDFDocument(output.appendingPathComponent("Guide.pdf") as CFURL)!.numberOfPages
                    == studio.pages.count)
            let markdown = try! String(contentsOf: output.appendingPathComponent("README.md"), encoding: .utf8)
            if studio.tutorial {
                precondition(markdown.contains("第 2 步") && markdown.contains("step-2.png"))
            } else {
                precondition(markdown.contains("[x] 1.") && markdown.contains("[ ] 2."))
            }
            m.set(feature, enabled: false)
            precondition(
                w.windows[feature.rawValue] == nil && w.plus[feature] == nil && studio.pages.isEmpty
                    && studio.image == nil)
            m.set(feature, enabled: true)
        }
        var settings = PaySettings()
        settings.plan.amount = 6000
        settings.plan.unit = .hour
        try! w.earnings.save(settings)
        let price = w.plus.resolve(.timePrice) as! TimePrice
        price.show()
        price.product = "视频会员"
        price.monthly = true
        price.amount = "39"
        let tag = price.candidate!
        price.later(tag)
        price.later(price.candidate!)
        precondition(price.saved.count == 1 && price.saved.first?.id == tag.id)
        price.wish(tag)
        precondition((try! w.earnings.load()).goals.first?.price == 3900 && price.activity != nil)
        await shot(.timePrice)
        w.expenseDraft(tag.cents)
        precondition(w.quickLog.drafts.count == 1)
        w.windows.close("quickLog")
        m.set(.receipt, enabled: false)
        precondition(!m.allows(.timePrice) && price.activity == nil)
        m.set(.receipt, enabled: true)
        if ProcessInfo.processInfo.environment["LP_FAST"] != "1" {
            let camera = w.plus.resolve(.cameraScan) as! CameraScan
            let fixture = exampleImage(["示例收据", "视频会员", "¥39.00"], code: "Life Partner 5.0")
            camera.accept(fixture, source: nil)
            for _ in 0..<960 where camera.recognizing { try? await Task.sleep(for: .milliseconds(75)) }
            precondition(
                !camera.running && !camera.recognizing && camera.frame == nil
                    && camera.codes == ["Life Partner 5.0"] && camera.reading.prices.contains(3900),
                camera.message + " / " + camera.output)
            await shot(.cameraScan)
            w.windows.close("cameraScan")
            precondition(camera.output.isEmpty && w.plus[.cameraScan] == nil)
            print("PASS 4.1 screenshots, steps, export, camera-free Vision, price and lifecycle")
        }
        let jobs = w.plus.resolve(.groupWait) as! GroupWait
        w.duty.quiet = true
        func pulse(_ id: String, _ phase: DutyPhase) {
            w.duty.receive(DutyPulse(agent: .demo, session: id, phase: phase))
        }
        pulse("build", .working)
        pulse("tests", .thinking)
        jobs.show()
        jobs.selected = [.job("demo.build"), .job("demo.tests")]
        jobs.start()
        pulse("build", .complete)
        precondition(jobs.group?.succeeded == 1 && jobs.activity != nil)
        await shot(.groupWait)
        pulse("tests", .complete)
        precondition(jobs.group?.outcome == .done && jobs.activity == nil)
        pulse("again", .working)
        jobs.refresh()
        jobs.selected = [.job("demo.again")]
        jobs.start()
        w.duty.forget("demo.again")
        precondition(jobs.group?.outcome == .incomplete)
        func completeDuringCapture() {
            app.pet.companion.dismiss()
            pulse("deferred", .working)
            jobs.refresh()
            jobs.selected = [.job("demo.deferred")]
            jobs.start()
            app.pet.setCapturing(true)
            pulse("deferred", .complete)
            precondition(jobs.group?.outcome == .done && app.pet.companion.panel == nil)
        }
        completeDuringCapture()
        app.pet.setCapturing(false)
        precondition(app.pet.companion.panel != nil)
        completeDuringCapture()
        // Module settings are locked during a region selection. Keep the pet hidden
        // while leaving selection, then disable a module with a pending notice.
        app.pet.setTemporarilyHidden(true)
        app.pet.setCapturing(false)
        precondition(app.pet.companion.panel == nil)
        m.set(.groupWait, enabled: false)
        app.pet.setTemporarilyHidden(false)
        precondition(app.pet.companion.panel == nil)
        precondition(w.plus[.groupWait] == nil && jobs.group == nil)
        m.set(.groupWait, enabled: true)
        w.duty.stop()
        w.duty.quiet = false
        print("PASS combined live duty, removal and cleanup")
        for f in [PartnerModule.episode, .musicFocus, .moveButton] {
            w.plus.open(f)
            await shot(f)
            if let episode = w.plus[f] as? EpisodeStop {
                episode.start()
                precondition(!episode.active)
            }
            if let focus = w.plus[f] as? MusicFocus {
                focus.start()
                precondition(focus.phase == .off)
            }
            if let remote = w.buttons { precondition(remote.published.isEmpty && !remote.invoke(UUID())) }
            m.set(f, enabled: false)
            precondition(w.plus[f] == nil && w.windows[f.rawValue] == nil)
            m.set(f, enabled: true)
        }
        for script in [
            PlaybackApp.quickTime.stateScript, PlaybackApp.music.stateScript,
            PlaybackApp.music.musicScript(resume: true), PlaybackApp.music.musicScript(resume: false),
        ] {
            var issue: NSDictionary?
            let result = NSAppleScript(source: script)?.compileAndReturnError(&issue)
            precondition(result == true, "Template is not valid \(String(describing:issue))")
        }
        print("PASS 4.2 player panels, AppleScript compilation and preview guard")
        let notebook = w.plus.resolve(.solutions) as! Solutions
        notebook.show()
        notebook.draft = Solution(
            "EADDRINUSE 127.0.0.1 8080", fix: "把开发服务切到空闲端口，重新启动。", tags: "端口 开发", title: "本地服务启动失败")
        notebook.photo = ImageOps.data(
            exampleImage(["本地服务启动失败", "Error: EADDRINUSE", "127.0.0.1:8080"]), jpeg: 0.8)
        notebook.savePhoto = true
        notebook.commit()
        for _ in 0..<120 where notebook.hits.isEmpty { try? await Task.sleep(for: .milliseconds(30)) }
        precondition(notebook.hits.count == 1, notebook.message)
        notebook.search = "ERROR EADDRINUSE port 8080"
        notebook.refresh()
        notebook.preview(notebook.hits[0].item)
        for _ in 0..<120 where notebook.selectedImage == nil { try? await Task.sleep(for: .milliseconds(30)) }
        precondition(notebook.selectedImage != nil)
        await shot(.solutions)
        w.memory.show()
        precondition(w.memory.session?.db === notebook.reader)
        m.set(.memory, enabled: false)
        precondition(w.plus[.solutions] == nil && notebook.photo == nil && notebook.selectedImage == nil)
        m.set(.memory, enabled: true)
        print("PASS 4.3 solution search, optional local image, shared journal release")
        let alerts = w.plus.resolve(.contextAlerts) as! ContextAlerts
        alerts.show()
        alerts.appID = "preview.example.app"
        alerts.appName = "日历"
        alerts.note = "确认下周调休"
        alerts.add()
        alerts.kind = .volume
        alerts.target = "test-mount"
        alerts.name = "随身盘"
        alerts.note = "备份本周的摄影素材"
        alerts.repeating = true
        alerts.add()
        precondition(alerts.rules.count == 2 && !alerts.observing)
        await shot(.contextAlerts)
        alerts.signal(app: "preview.example.other")
        precondition(alerts.rules.count == 2)
        alerts.signal(app: "preview.example.app")
        precondition(alerts.rules.count == 1)
        alerts.signal(volume: "test-mount")
        precondition(alerts.rules.count == 1)
        m.set(.contextAlerts, enabled: false)
        precondition(w.plus[.contextAlerts] == nil && alerts.rules.isEmpty)
        m.set(.contextAlerts, enabled: true)
        print("PASS 4.3 event rules, once and repeat")
        let suitcase = w.plus.resolve(.carryOver) as! CarryOver
        app.clipboard.setEnabled(true)
        precondition(app.clipboard.restoreTemporary("仅历史记录"))
        precondition(!app.clipboard.restoreTemporary("123456"))
        precondition(w.bag.store(.text("重启后取回的内容")))
        let localFile = folder.appendingPathComponent("example.txt")
        let fileMarker = Data("example content".utf8)
        try! fileMarker.write(to: localFile)
        precondition(w.bag.store(.file(localFile)))
        w.capture.edit(NSBitmapImageRep(cgImage: image), pinned: true)
        let priorBoard = w.board.changeCount
        let watch = WatchSettings(
            rule: .appears("编译通过"), seconds: 5, preview: false, pastime: .game, flowID: "must-not-restore")
        let recipe = WatchDraft(watch).confirmed!
        precondition(recipe.rule == watch.rule && recipe.flowID == nil)
        let form = WatchForm()
        form.restore(recipe)
        precondition(form.value?.rule == watch.rule && form.value?.pastime == .game)
        suitcase.show()
        precondition(suitcase.selected.isEmpty)
        suitcase.selected = Set(
            suitcase.choices.filter { [.clip, .text, .pin, .file].contains($0.kind) }.map(\.id))
        precondition(suitcase.selected.count == 4)
        await shot(.carryOver)
        suitcase.pack()
        precondition(suitcase.selected.isEmpty && suitcase.manifest?.parts.count == 4, suitcase.message)
        let archivedFile = suitcase.manifest!.parts.first { $0.kind == .file }!
        precondition(try! suitcase.archive.payload(archivedFile) == Data(localFile.path.utf8))
        app.clipboard.clear()
        w.bag.clearTemporary()
        w.capture.editors.last?.close()
        suitcase.selected = Set(suitcase.manifest!.parts.map(\.id))
        suitcase.restore()
        precondition(
            suitcase.selected.isEmpty && app.clipboard.items == ["仅历史记录"] && w.board.changeCount == priorBoard)
        precondition(w.bag.items.count == 2 && w.capture.editors.last?.canvas.pinned == true)
        precondition(
            w.bag.items.contains {
                if case .file(let u) = $0.payload { return localFile.path == u.path }
                return false
            })
        w.capture.editors.last?.close()
        suitcase.clear()
        precondition(suitcase.activity == nil)
        precondition(try! Data(contentsOf: localFile) == fileMarker)
        app.clipboard.clear()
        app.clipboard.setEnabled(false)
        w.bag.clearTemporary()
        m.set(.carryOver, enabled: false)
        precondition(w.plus[.carryOver] == nil && w.windows["carryOver"] == nil)
        m.set(.carryOver, enabled: true)
        print("PASS 4.3 opt-in case, private clip history, flattened pins and watch draft")
        let growth = w.plus.resolve(.growth) as! Growth
        growth.show()
        growth.change { $0.celebrate = false }
        try! app.storeRecord(Entry(kind: .water, date: Date()))
        precondition(growth.state.unlocked(.flower))
        app.language.library.usage(.review, 1)
        precondition(growth.state.unlocked(.book))
        var done = PaySettings()
        done.plan.amount = 10000
        done.goals = [WishGoal(title: "耳机", price: 100, saved: 100)]
        try! w.earnings.save(done)
        precondition(growth.state.unlocked(.star))
        for item in PetLook.allCases where item != .automatic && item != .plain {
            precondition(QingWardrobe.ornament(item)?.width == 312)
        }
        growth.change { $0.choice = .flower }
        await shot(.growth)
        // An expensive decode slows only the following idle frame, then recovers.
        precondition(PetView.idleDelay(drawTime: 0.002, interval: 1.0 / 12) == nil)
        precondition(PetView.idleDelay(drawTime: 0.02, interval: 1.0 / 12) == 0.25)
        precondition(PetView.idleDelay(drawTime: 1.0, interval: 1.0 / 12) == 0.4)
        precondition(PetView.idleDelay(drawTime: 1.0, interval: 0.5) == nil)
        let savedPet = app.pet.settings
        app.pet.apply(PetSettings(animate: false))
        precondition(app.pet.view?.costume == .flower)
        app.pet.setCapturing(true)
        precondition(app.pet.view?.costume == nil)
        app.pet.setTemporarilyHidden(true)
        app.pet.setCapturing(false)
        precondition(app.pet.view?.costume == nil)
        app.pet.setTemporarilyHidden(false)
        precondition(app.pet.view?.costume == .flower)
        app.pet.setGuarding(true)
        app.pet.setGuarding(false)
        precondition(app.pet.view?.costume == .flower)
        app.pet.apply(PetSettings(character: "duck", animate: false))
        precondition(app.pet.view?.costume == nil)
        app.pet.apply(PetSettings(animate: false))
        precondition(app.pet.view?.costume == .flower)
        m.set(.growth, enabled: false)
        precondition(w.plus[.growth] == nil && w.windows["growth"] == nil && app.pet.view?.costume == nil)
        app.pet.apply(savedPet)
        m.set(.growth, enabled: true)
        print("PASS 5.0 life, review and wish wardrobe hooks, six ornaments")
        await VisitLink.exerciseLoopback()
        let visits = w.plus.resolve(.visits) as! PetVisits
        visits.show()
        visits.practice()
        visits.send(.accept)
        precondition(visits.conversation.linked)
        visits.send(.coffee)
        visits.send(.lunch)
        visits.send(.rice)
        precondition(visits.conversation.myVote == .rice && visits.conversation.peerVote == .noodles)
        visits.send(.inviteBreak)
        precondition(visits.conversation.breaking)
        await shot(.visits)
        visits.back()
        precondition(!visits.conversation.breaking && visits.restingUntil == nil && visits.conversation.linked)
        m.set(.visits, enabled: false)
        precondition(w.plus[.visits] == nil && visits.until == nil && app.pet.guest.panel == nil)
        m.set(.visits, enabled: true)
        print("PASS 5.0 explicit consent, meal, break, guest cards and visit cleanup")
        let setup = w.plus.resolve(.shareSetup) as! SetupExchange
        setup.show()
        let allTools = app.toolbox.staticTools
        let original = setup.current()
        let saved = try! original.keeping(original.parts).encoded(tools: allTools)
        for sample in SetupExample.allCases {
            setup.example(sample)
            precondition(
                setup.importing && setup.selected.isEmpty && setup.source == sample.rawValue, setup.message)
        }
        setup.example(.design)
        setup.selected = setup.file.parts
        await shot(.shareSetup)
        precondition(setup.problem() == nil && setup.summary().contains(where: \.different))
        setup.apply { _ in false }
        precondition(setup.current() == original)
        setup.apply { _ in true }
        precondition(
            w.ring.layout.slots.contains("requests") && app.pet.settings.single == "requests", setup.message)
        var incoming = SetupFile()
        incoming.modules = ["cameraScan": false]
        incoming.keys = ["note": SetupKey("S", 6144)]
        try! setup.importSetup(incoming.encoded(tools: allTools))
        setup.selected = setup.file.parts
        precondition(setup.problem() != nil)
        setup.apply { _ in true }
        precondition(m.allows(.cameraScan))
        incoming.keys = ["note": SetupKey("N", 6144)]
        incoming.tiles = ["tool.note", "tool.area"]
        incoming.overrides = ["com.apple.Safari": [2: "area"]]
        try! setup.importSetup(incoming.encoded(tools: allTools))
        setup.selected = setup.file.parts
        setup.apply { _ in true }
        precondition(
            !m.allows(.cameraScan) && app.toolbox.title("note") == "⌃⌥N"
                && app.quickLayout.stored == incoming.tiles, setup.message)
        precondition(w.ring.overrides.rules["com.apple.Safari"]?.tools[2] == "area")
        try! setup.importSetup(saved)
        setup.selected = setup.file.parts
        setup.apply { _ in true }
        precondition(
            m.allows(.cameraScan) && app.pet.settings.single == original.actions?.single
                && w.ring.layout == original.ring)
        precondition(app.toolbox.assign(nil, to: "note") == nil)
        w.ring.modify { $0.rules.removeValue(forKey: "com.apple.Safari") }
        precondition(setup.current() == original)
        m.set(.shareSetup, enabled: false)
        precondition(w.plus[.shareSetup] == nil && w.windows["shareSetup"] == nil && setup.loaded == nil)
        m.set(.shareSetup, enabled: true)
        print("PASS 5.0 five profiles, import diff, cancellation, shortcut collision, partial merge and cleanup")
        m.showNew()
        try? await Task.sleep(for: .milliseconds(220))
        precondition(m.matches() == Set(PartnerModule.additions))
        snapshot(w.windows["modules"]!.contentView!, "50-overview")
        let instructions = UsageTip(.growth)
        precondition(String(instructions.instructions.characters).contains("晴天帽"))
        let tip = w.windows.present("guideTest", "本地帮助", 500, 420) { instructions }
        try? await Task.sleep(for: .milliseconds(160))
        snapshot(tip.contentView!, "50-help")
        w.windows.close("guideTest")
        w.windows.close("modules")
        print(
            "PASS catalog", app.toolbox.items.count, "tools of which", app.toolbox.staticTools.count, "are static")
    }
#endif
