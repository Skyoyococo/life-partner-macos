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
        print("PASS 4.2 new install, upgrade from full/custom, next launch and unchanged keys / layout")
    }

    @MainActor func testCompanions(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let w = app.workbench!
        let m = app.modules!
        precondition(w.defaults == nil && w.root == nil && w.board.name != .general)
        precondition(Set(w.plus.groups.flatMap(\.items).map(\.id)) == Set(PartnerModule.additions.map(\.id)))
        checkModuleUpgrade(app)
        m.newOnly = true
        precondition(m.matches() == Set(PartnerModule.additions))
        precondition(m.matches(activeOnly: [.pet, .requests, .cameraScan]) == [.requests, .cameraScan])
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
            let fixture = exampleImage(["示例收据", "视频会员", "¥39.00"], code: "Life Partner 4.2")
            camera.accept(fixture, source: nil)
            for _ in 0..<960 where camera.recognizing { try? await Task.sleep(for: .milliseconds(75)) }
            precondition(
                !camera.running && !camera.recognizing && camera.frame == nil
                    && camera.codes == ["Life Partner 4.2"] && camera.reading.prices.contains(3900),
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
        m.showNew()
        try? await Task.sleep(for: .milliseconds(220))
        precondition(m.matches() == Set(PartnerModule.additions))
        snapshot(w.windows["modules"]!.contentView!, "50-overview")
        let instructions = UsageTip(.requests)
        precondition(String(instructions.instructions.characters).contains("验收"))
        let tip = w.windows.present("guideTest", "本地帮助", 500, 420) { instructions }
        try? await Task.sleep(for: .milliseconds(160))
        snapshot(tip.contentView!, "50-help")
        w.windows.close("guideTest")
        w.windows.close("modules")
        print(
            "PASS catalog", app.toolbox.items.count, "tools of which", app.toolbox.staticTools.count, "are static")
    }
#endif
