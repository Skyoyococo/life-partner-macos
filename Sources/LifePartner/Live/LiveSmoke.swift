#if DEBUG
    import AppKit
    import BuddyCore
    import Translation
    @preconcurrency import ScreenCaptureKit

    /// Explicit headless test mode supplies a local drawing only for windows
    /// created by this test. Real SCStream tests run by default on a visible Mac.
    @MainActor enum SmokeFrames {
        static let offscreen = ProcessInfo.processInfo.environment["LP_OFFSCREEN"] == "1"
        static var fixtures: [CGWindowID: () -> CGImage] = [:]
        static func draw(_ line: String, origin: NSPoint = NSPoint(x: 135, y: 140), fill: NSColor = .systemGreen)
            -> CGImage
        {
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 880, pixelsHigh: 440, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
            NSGraphicsContext.current = graphics
            graphics.cgContext.scaleBy(x: 2, y: 2)
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 440, height: 220).fill()
            fill.setFill()
            NSRect(x: 110, y: 110, width: 330, height: 110).fill()
            (line as NSString).draw(
                at: origin,
                withAttributes: [
                    .foregroundColor: NSColor.black, .font: NSFont.systemFont(ofSize: 30, weight: .bold),
                ])
            return bitmap.cgImage!
        }
    }

    @MainActor func testLive(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let form = WatchForm()
        form.mode.selectItem(at: 2)
        form.update()
        precondition(form.value == nil)
        form.target.stringValue = "处理中"
        precondition(form.value?.rule == .disappears("处理中"))
        snapshot(form, "watch-form")
        guard #available(macOS 14.4, *) else { return }
        // Capture only a synthetic window belonging to this test process.
        let area = NSRect(x: 60, y: 72, width: 440, height: 220)
        let target = NSPanel(
            contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        target.isReleasedWhenClosed = false
        target.backgroundColor = .white
        let label = NSTextField(labelWithString: "Processing")
        label.font = .systemFont(ofSize: 30, weight: .bold)
        label.textColor = .black
        label.frame = NSRect(x: 135, y: 135, width: 290, height: 55)
        target.contentView!.addSubview(label)
        let fill = NSView(frame: NSRect(x: 110, y: 110, width: 330, height: 110))
        fill.wantsLayer = true
        fill.layer?.backgroundColor = NSColor(0xD8F3DF).cgColor
        target.contentView!.addSubview(fill, positioned: .below, relativeTo: label)
        let cover = NSPanel(
            contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false
        cover.backgroundColor = .red
        // Keep both test windows on the current stage. Otherwise the compositor
        // can replace the inactive target with a small Stage Manager thumbnail.
        for surface in [target, cover] {
            surface.animationBehavior = .none
            surface.collectionBehavior = [.canJoinAllApplications, .stationary, .ignoresCycle]
            surface.ignoresMouseEvents = true
            surface.hidesOnDeactivate = false
            surface.orderFrontRegardless()
        }
        defer {
            cover.close()
            target.close()
        }
        // Wait for three consecutive full-size frames, not a fixed delay. Still
        // verify size and actual pixel colors independently on the first crop.
        var stable = 0
        var readyWindow: SCWindow?
        for _ in 0..<40 {
            try! await Task.sleep(for: .milliseconds(100))
            let content = try! await SCShareableContent.currentProcess
            guard
                let frame = content.windows.first(where: {
                    $0.windowID == CGWindowID(target.windowNumber) && $0.owningApplication?.processID == getpid()
                }), frame.isOnScreen, frame.frame.size == area.size
            else {
                stable = 0
                continue
            }
            stable += 1
            if stable == 3 {
                readyWindow = frame
                break
            }
        }
        guard let window = readyWindow else { preconditionFailure("Synthetic target did not reach full size") }
        if SmokeFrames.offscreen {
            print("OFFSCREEN: in-memory test drawing, no screen pixels or live system stream")
            SmokeFrames.fixtures[window.windowID] = {
                SmokeFrames.draw(
                    label.stringValue, origin: label.frame.origin,
                    fill: NSColor(cgColor: fill.layer!.backgroundColor!)!)
            }
        }
        defer { SmokeFrames.fixtures[window.windowID] = nil }
        print("Live test source", target.frame.size, window.frame.size, window.isOnScreen, NSApp.isActive)
        let source = RegionSource(
            filter: SCContentFilter(desktopIndependentWindow: window),
            area: CGRect(x: 110, y: 0, width: 330, height: 110), window: window)
        let first = try! await source.snapshot()
        let pixels = LiveSession.sample(first)
        print("Window crop", first.width, first.height, pixels.prefix(4))
        precondition(first.width == 3 * first.height && pixels[1] > 200 && pixels[0] < 235)
        let center = app.capture.live
        let session = LiveSession(source: source, settings: nil)
        center.add(session)
        let panel = session.panel!
        func displayed() -> [UInt8] {
            guard let view = panel.contentView?.subviews.compactMap({ $0 as? NSImageView }).first,
                let image = view.image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            else { return [] }
            return LiveSession.sample(image)
        }
        for _ in 0..<80 {
            if !displayed().isEmpty { break }
            try! await Task.sleep(for: .milliseconds(50))
        }
        let before = displayed()
        precondition(!before.isEmpty && !session.paused)
        let drawer = app.workbench.drawer
        drawer.park(drawer.candidates.first { $0.window === panel }!, side: .right)
        let parked = drawer.tabs.first { $0.window === panel }!
        precondition(!panel.isVisible && session.paused && parked.shouldResume)
        parked.unfold(fixed: false)
        precondition(panel.isVisible && !session.paused)
        parked.fold()
        center.pauseAll()
        parked.unfold(fixed: true)
        precondition(session.paused && !parked.shouldResume)
        parked.remove()
        precondition(panel.isVisible && session.paused && drawer.tabs.isEmpty)
        print("PASS live drawer auto pause, scoped resume and explicit pause override")
        session.pause()
        fill.layer?.backgroundColor = NSColor(0xFFE4D3).cgColor
        target.setFrameOrigin(NSPoint(x: 90, y: 52))
        label.stringValue = "Complete"
        target.display()
        try! await Task.sleep(for: .milliseconds(330))
        precondition(before == displayed())
        session.run()
        for _ in 0..<80 {
            if before != displayed() { break }
            try! await Task.sleep(for: .milliseconds(50))
        }
        let after = displayed()
        print("live frames", before.prefix(4), after.prefix(4), session.paused)
        precondition(!session.paused && after != before && (after.first ?? 0) >= 245)
        snapshot(panel.contentView!, "dynamic")
        panel.passThrough(true)
        precondition(panel.ignoresMouseEvents)
        let menu = center.menu()
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "关闭全部点击穿透"))
        precondition(!panel.ignoresMouseEvents)
        panel.scaleImage(by: 1.5)
        panel.fixed = false
        print("Zoom", panel.frame, panel.level.rawValue, panel.fixed)
        precondition(panel.frame.width == 495 && panel.level == .normal)
        let taskMenu = session.menu()
        taskMenu.item(withTitle: "透明度")!.submenu!.performActionForItem(at: 1)
        precondition(panel.alphaValue == 0.5)
        panel.close()
        precondition(center.sessions.isEmpty && session.panel == nil)
        let canceled = LiveSession(
            source: source, settings: WatchSettings(rule: .change(0.1), seconds: 2, preview: false))
        let work = app.workbench!
        var completed = 0
        let onMatch = work.onWatchMatch
        work.onWatchMatch = { id in if id == "demo" { completed += 1 } }
        let total = work.activity.snapshot().total(.watch, days: [Date()])
        center.add(canceled)
        canceled.pause()
        canceled.stop()
        precondition(work.activity.snapshot().total(.watch, days: [Date()]) == total)
        let watch = LiveSession(
            source: source,
            settings: WatchSettings(rule: .change(0.03), seconds: 1, preview: true, pastime: .game, flowID: "demo")
        )
        center.add(watch)
        try! await Task.sleep(for: .milliseconds(550))
        let waitKey = "wait." + watch.id.uuidString
        snapshot(work.windows[waitKey]!.contentView!, "v2-game")
        fill.layer?.backgroundColor = NSColor(0xDDF1FF).cgColor
        target.display()
        for _ in 0..<80 {
            if center.sessions.isEmpty { break }
            try! await Task.sleep(for: .milliseconds(60))
        }
        precondition(center.sessions.isEmpty && app.pet.watcher.body != nil)
        snapshot(app.pet.watcher.body!, "watch")
        precondition(work.activity.snapshot().total(.watch, days: [Date()]) == total + 1 && completed == 1)
        try! await Task.sleep(for: .milliseconds(140))
        snapshot(work.windows[waitKey]!.contentView!, "v2-watched")
        work.windows.close(waitKey)
        work.onWatchMatch = onMatch
        app.pet.watcher.dismiss()
        let read = LiveSession(
            source: source, settings: WatchSettings(rule: .appears("complete"), seconds: 2, preview: false))
        center.add(read)
        for _ in 0..<500 {
            if center.sessions.isEmpty || read.paused { break }
            try! await Task.sleep(for: .milliseconds(100))
        }
        precondition(center.sessions.isEmpty && app.pet.watcher.body != nil)
        app.pet.watcher.dismiss()
        if ProcessInfo.processInfo.environment["LP_PINS"] == "1" {
            let (fragment, point) = try! await ReadingPins.capture(
                window, owner: .current, local: CGPoint(x: 202, y: 52))
            var saved = fragment
            saved.text = await ReadingPins.read(fragment, at: point) ?? ""
            precondition(saved.text.lowercased().contains("complete"))
            precondition(saved.preview!.width <= 1160 && saved.preview!.height <= 180)
            saved.note = "下次从这一行开始"
            work.pins.pins = [saved]
            app.toolbox.run("pins")
            try! await Task.sleep(for: .milliseconds(260))
            snapshot(work.windows["pins"]!.contentView!, "v2-bookmark")
            work.windows.close("pins")
            label.setFrameOrigin(NSPoint(x: 90, y: 20))
            target.display()
            try! await Task.sleep(for: .milliseconds(320))
            let moved = await ReadingPins.relocated(saved, in: window)
            precondition((moved?.y ?? 0) > 0.6 && saved.point.y < 0.3)
            work.pins.remove(saved)
            label.setFrameOrigin(NSPoint(x: 135, y: 135))
            target.display()
            try! await Task.sleep(for: .milliseconds(180))
            print(
                "PASS captured bookmark strip, local OCR, relocated after text moved in covered test window",
                moved!)
        }
        if ProcessInfo.processInfo.environment["LP_MOTION"] == "1" {
            work.openExtra(.gif, source: source)
            let recorder = center.extras.first as! GifRecorder
            recorder.fps = 4
            recorder.duration = 3
            recorder.start()
            for i in 0..<140 {
                if recorder.gif != nil || (recorder.paused && !recorder.busy) { break }
                if i % 5 == 0 {
                    label.stringValue = "Frame " + String(i / 5)
                    target.display()
                }
                try! await Task.sleep(for: .milliseconds(80))
            }
            precondition(recorder.gif != nil, recorder.message)
            let gif = CGImageSourceCreateWithData(recorder.gif! as CFData, nil)!
            let frames = CGImageSourceGetCount(gif)
            precondition(frames == recorder.count && frames > 1 && frames <= 12)
            let image0 = CGImageSourceCreateImageAtIndex(gif, 0, nil)!
            let image1 = CGImageSourceCreateImageAtIndex(gif, frames - 1, nil)!
            precondition(LiveSession.sample(image0) != LiveSession.sample(image1))
            try! await Task.sleep(for: .milliseconds(250))
            snapshot(work.windows[recorder.key]!.contentView!, "v2-gif")
            recorder.stop()
            precondition(center.count == 0)
            print("PASS GIF frame count, recorded movement, preview and resource cleanup", frames)
            label.stringValue = "Complete"
            target.display()
            work.openExtra(.scroll, source: source)
            let scroll = center.extras.first as! ScrollSession
            for _ in 0..<45 {
                if scroll.preview != nil { break }
                try! await Task.sleep(for: .milliseconds(100))
            }
            precondition(scroll.preview != nil)
            try! await Task.sleep(for: .milliseconds(300))
            snapshot(scroll.panel!.contentView!, "v2-scroll")
            scroll.finish()
            precondition(center.count == 0 && app.capture.editors.last != nil)
            app.capture.editors.last?.close()
            print("PASS scroll preview and open in editor")
        }
        if #available(macOS 15, *), ProcessInfo.processInfo.environment["LP_CAPTION"] == "1" {
            let count = app.language.library.deck.cards.count
            guard work.openExtra(.subtitle, source: source), let subtitle = center.extras.first as? SubtitleSession
            else { fatalError("missing subtitle panel") }
            let ready =
                await LanguageAvailability().status(
                    from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "zh-Hans"))
                == .installed
            for _ in 0..<600 {
                if subtitle.paused || (!subtitle.line.isEmpty && (!ready || !subtitle.translated.isEmpty)) {
                    break
                }
                try! await Task.sleep(for: .milliseconds(100))
            }
            print("Test caption", subtitle.line, subtitle.translated, subtitle.message)
            precondition(!subtitle.paused && subtitle.line.lowercased().contains("complete"))
            if ready { precondition(!subtitle.translated.isEmpty) }
            try! await Task.sleep(for: .milliseconds(160))
            snapshot(subtitle.panel!.contentView!, "v2-subtitle")
            precondition(count == app.language.library.deck.cards.count)
            subtitle.through()
            precondition(subtitle.passing)
            let manager = center.menu()
            manager.performActionForItem(at: manager.indexOfItem(withTitle: "关闭全部点击穿透"))
            precondition(!subtitle.passing)
            label.stringValue = "Hello there"
            target.display()
            for _ in 0..<120 {
                if subtitle.line.lowercased().contains("hello") { break }
                try! await Task.sleep(for: .milliseconds(100))
            }
            precondition(subtitle.line.lowercased().contains("hello"))
            work.rest.sleep(manual: true)
            precondition(subtitle.paused)
            work.rest.wake()
            app.pet.watcher.dismiss()
            subtitle.stop()
            precondition(center.count == 0 && subtitle.panel == nil)
            print(
                "PASS captions: region OCR, changing text, translation installed =", ready,
                ", passthrough, idle pause and close")
        }
        print(
            SmokeFrames.offscreen
                ? "PASS synthetic frames, crop, pause/resume, opacity, zoom, click-through, change and OCR alerts"
                : "PASS ScreenCaptureKit own covered window, live crop and move, pause/resume, opacity, zoom, click-through, change and OCR alerts"
        )
    }
#endif
