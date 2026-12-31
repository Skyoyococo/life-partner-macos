#if DEBUG
    import AppKit

    // A separate process gives us a real foreground editor without controlling any user application.
    @MainActor func runGuardEditorHost() {
        NSApp.setActivationPolicy(.regular)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 106), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.title = "Life Partner · 输入焦点测试"
        let field = NSTextField(frame: NSRect(x: 25, y: 34, width: 350, height: 32))
        field.stringValue = "Life Partner 文字选区测试"
        window.contentView!.addSubview(field)
        let center = NSPointFromString(ProcessInfo.processInfo.environment["LIFEPARTNER_GUARD_EDITOR"]!)
        window.setFrameOrigin(NSPoint(x: center.x - window.frame.width / 2, y: center.y - window.frame.height / 2))
        let range = NSRange(location: 2, length: 7)
        DispatchQueue.main.async {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            window.makeFirstResponder(field)
            field.currentEditor()?.selectedRange = range
        }
        // EOF also cleans up the helper if the parent exits early.
        DispatchQueue.global().async {
            _ = FileHandle.standardInput.readDataToEndOfFile()
            DispatchQueue.main.async {
                guard NSApp.isActive && window.isKeyWindow && field.currentEditor()?.selectedRange == range else {
                    print(
                        "FAIL test editor state", NSApp.isActive, window.isKeyWindow,
                        field.currentEditor()?.selectedRange == range)
                    exit(2)
                }
                print("PASS editor retained key window and original text selection")
                NSApp.terminate(nil)
            }
        }
    }

    // Hit tests use WindowServer to avoid posting clicks to other applications.
    @MainActor private func checkWindowTargets(_ app: AppDelegate) async {
        let options = NSApp.presentationOptions
        let guardMode = app.deskGuard
        let pet = app.pet!
        var probes = 0
        var intercepted = 0
        let original = NSWorkspace.shared.frontmostApplication
        var bindings = 0
        do {
            guardMode.arm(art: { pet.guardArt() }, petSize: CGFloat(pet.settings.height))
            defer { guardMode.disarm() }
            // WindowServer hit testing reflects the last composited frame. Let it present the
            // newly ordered panels before querying their contents, without sending any input.
            try! await Task.sleep(for: .milliseconds(34))
            bindings = guardMode.switchKeys.count
            precondition(
                NSApp.presentationOptions == options && NSWorkspace.shared.frontmostApplication == original)
            for (n, panel) in guardMode.shields.enumerated() {
                let frame = panel.frame
                let points = [
                    NSPoint(x: frame.minX + 10, y: frame.minY + 10),
                    NSPoint(x: frame.maxX - 10, y: frame.minY + 10),
                    NSPoint(x: frame.minX + 10, y: frame.maxY - 10),
                    NSPoint(x: frame.maxX - 10, y: frame.maxY - 10),
                    NSPoint(x: frame.midX, y: frame.midY),
                ]
                for afterMotion in [false, true] {
                    if afterMotion {
                        panel.sendEvent(
                            NSEvent.mouseEvent(
                                with: .mouseMoved, location: NSPoint(x: frame.width / 2, y: frame.height / 2),
                                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 0,
                                pressure: 0)!)
                    }
                    panel.displayIfNeeded()
                    CATransaction.flush()
                    for (i, point) in points.enumerated() {
                        probes += 1
                        if NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
                            == panel.windowNumber
                        {
                            intercepted += 1
                        } else {
                            print(
                                "Missed", n, i, "after motion", afterMotion, "shown", panel.isVisible, "on Space",
                                panel.isOnActiveSpace)
                        }
                    }
                }
            }
        }
        print(
            "WindowServer hit tests \(intercepted)/\(probes) / temporary switch bindings \(bindings)"
        )
        guard
            probes > 0 && intercepted == probes && !guardMode.active && guardMode.switchKeys.isEmpty
                && NSApp.presentationOptions == options
        else {
            print("FAIL window target")
            exit(2)
        }
    }

    @MainActor func checkBackgroundGuard(_ app: AppDelegate) async {
        app.openStatistics()
        try! await Task.sleep(for: .milliseconds(240))
        let dashboard = app.window!
        let editor = Process()
        editor.executableURL = Bundle.main.executableURL!
        var env = ProcessInfo.processInfo.environment
        let point = NSPoint(x: dashboard.frame.midX, y: dashboard.frame.midY)
        env["LIFEPARTNER_GUARD_EDITOR"] = NSStringFromPoint(point)
        editor.environment = env
        let lifetime = Pipe()
        editor.standardInput = lifetime
        try! editor.run()
        let workspace = NSWorkspace.shared
        let pid = editor.processIdentifier
        for i in 0..<50 where workspace.frontmostApplication?.processIdentifier != pid {
            if let host = NSRunningApplication(processIdentifier: pid), host.isFinishedLaunching, i % 10 == 5 {
                NSApp.yieldActivation(to: host)
                host.activate(options: [])
            }
            try! await Task.sleep(for: .milliseconds(40))
        }
        try! await Task.sleep(for: .milliseconds(150))
        guard workspace.frontmostApplication?.processIdentifier == pid && !NSApp.isActive else {
            print(
                "FAIL foreground editor unavailable", NSApp.isActive, editor.isRunning,
                NSRunningApplication(processIdentifier: pid)?.isActive as Any)
            exit(2)
        }
        let original = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        precondition(original != dashboard.windowNumber && original > 0)
        await checkWindowTargets(app)
        let mode = app.deskGuard
        let systemOptions = NSApp.currentSystemPresentationOptions
        do {
            mode.arm(art: { app.pet.guardArt() }, petSize: CGFloat(app.pet.settings.height))
            defer { mode.disarm() }
            let panel = mode.shields.first { $0.frame.contains(point) }!
            for step in 0...2 {
                if step == 1 {
                    let motion = NSEvent.mouseEvent(
                        with: .mouseMoved, location: panel.convertPoint(fromScreen: point), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 0, pressure: 0)!
                    panel.sendEvent(motion)
                    precondition(mode.following)
                } else if step == 2 {
                    NSWorkspace.shared.notificationCenter.post(
                        name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
                }
                try! await Task.sleep(for: .milliseconds(65))
                let foreground = workspace.frontmostApplication?.processIdentifier == pid
                let preserved =
                    NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: panel.windowNumber) == original
                // A nonactivating key panel can make NSApp.isActive true. WindowServer
                // ordering and the frontmost PID reflect what the user actually sees.
                precondition(foreground && preserved && NSApp.keyWindow is GuardPanel)
                precondition(NSApp.currentSystemPresentationOptions == systemOptions)
            }
        }
        try! await Task.sleep(for: .milliseconds(120))
        precondition(workspace.frontmostApplication?.processIdentifier == pid)
        precondition(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == original)
        // Use the same editor to verify that toggling translation keeps its selection and focus.
        let reader = app.language.selection
        app.language.selection.inspect = { _, _ in .text("requests") }
        app.toolbox.run("translate")
        for _ in 0..<50 where app.language.translation?.isKeyWindow != true {
            try! await Task.sleep(for: .milliseconds(30))
        }
        precondition(app.language.translation?.isKeyWindow == true)
        precondition(workspace.frontmostApplication?.processIdentifier == pid)
        app.toolbox.run("translate")
        app.language.selection = reader
        try! await Task.sleep(for: .milliseconds(120))
        precondition(app.language.translation == nil && workspace.frontmostApplication?.processIdentifier == pid)
        precondition(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == original)
        print("PASS translation shortcut opens and closes without raising dashboard or switching apps")
        lifetime.fileHandleForWriting.closeFile()
        for _ in 0..<50 where editor.isRunning { try! await Task.sleep(for: .milliseconds(40)) }
        if editor.isRunning || editor.terminationStatus != 0 {
            print("FAIL editor host")
            exit(2)
        }
        app.window?.close()
        print(
            "PASS foreground app, underlying window order and presentation unchanged during guard and after restore"
        )
    }
#endif
