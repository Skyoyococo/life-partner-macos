#if DEBUG
    import AppKit
    import BuddyCore
    import WebKit
    @preconcurrency import ScreenCaptureKit

    /// A disposable WKWebView exercises the actual phone JavaScript against a
    /// loopback-only listener and an in-memory ledger. Never use global input here.
    @MainActor func phoneSmoke(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let work = app.workbench!
        let b = work.phone
        precondition(work.root == nil && work.board.name != .general && !b.running)
        func delay(_ n: Int = 100) async { try? await Task.sleep(for: .milliseconds(n)) }
        func waitFor(_ label: String, _ condition: () -> Bool) async {
            for _ in 0..<125 {
                if condition() { return }
                await delay()
            }
            preconditionFailure(label + " · " + b.message)
        }
        b.show()
        await delay(250)
        snapshot(b.panel!.contentView!, "v2-phone")
        try! b.startTest()
        await waitFor("listener ready") { !b.address.isEmpty }
        precondition(b.address.hasPrefix("127.0.0.1:") && b.qr != nil)
        let original = URL(string: b.url)!
        let qr = try! await ShotScanner.shared.read(.qr, image: b.qr!)
        precondition(qr.text == original.absoluteString)
        print("PASS loopback-only address and QR")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        if SmokeFrames.offscreen {
            print("OFFSCREEN: simulate an active phone tab in the disposable WebKit client")
            config.preferences.inactiveSchedulingPolicy = .none
            config.userContentController.addUserScript(
                WKUserScript(
                    source: "Object.defineProperty(document,'hidden',{get:()=>false})",
                    injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let host = NSPanel(
            contentRect: NSRect(x: 85, y: 38, width: 391, height: 774),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.hidesOnDeactivate = false
        let web = WKWebView(frame: host.contentView!.bounds, configuration: config)
        web.autoresizingMask = [.width, .height]
        host.contentView = web
        host.orderFrontRegardless()
        defer {
            web.stopLoading()
            host.close()
            b.stop()
        }
        func js(_ source: String) async -> String {
            do { return (try await web.evaluateJavaScript("String(" + source + ")") as? String) ?? "" } catch {
                return "[script failed]"
            }
        }
        func expectWeb(_ expression: String, what: String) async {
            for _ in 0..<140 {
                if await js(expression) == "true" { return }
                await delay()
            }
            let title = await js("document.getElementById('pairTitle').textContent")
            let status = await js("document.getElementById('toast').textContent")
            print("browser", title, status, "loading", web.isLoading, "status", b.message)
            preconditionFailure("Browser check: " + what)
        }
        func snap(_ name: String) async {
            await delay(250)
            let img = try! await web.takeSnapshot(configuration: nil)
            let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LIFEPARTNER_SMOKE_DIR"]!)
            let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            try! ImageOps.data(cg)!.write(to: folder.appendingPathComponent("v2-" + name + ".png"))
        }
        web.load(URLRequest(url: original))
        let code = "document.getElementById('code')"
        await expectWeb("!" + code + ".hidden", what: "WebKit loaded page and sent encrypted hello")
        let shown = await js(code + ".textContent")
        let bytes = await js("window.location.hash.length")
        precondition(b.phase == .pending(shown) && bytes == "0" && b.qr == nil)
        precondition(!b.active && b.permissions == [.media])
        print("PASS browser encrypted hello, matched digits, removed key")
        b.confirm()
        await expectWeb("!document.getElementById('pad').hidden", what: "approved")
        await snap("remote")
        _ = await js("document.querySelector('[data-key=play]').click()")
        await waitFor("playback forwarded") { b.inputs.last?.command == .media && b.inputs.last?.value == "play" }
        let touch = """
            (drag) => {
                const track=document.getElementById('track');
                function touch(key,x,y){
                    track.dispatchEvent(new PointerEvent(key,{pointerId:17,pointerType:'touch',isPrimary:true,clientX:x,clientY:y,bubbles:true}));
                }
                touch('pointerdown',24,80);
                if(drag)touch('pointermove',48,43);
                touch('pointerup',48,43);
            }
            """
        _ = await js("(" + touch + ")(true)")
        await waitFor("relative touchpad scroll") { b.inputs.last?.command == .scroll && b.inputs.last?.y == -89 }
        b.permit(.media, false)
        _ = await js("document.querySelector('[data-key=play]').click()")
        await expectWeb(
            "document.getElementById('toast').textContent.includes('授权')", what: "revoked command rejected by Mac")
        precondition(b.inputs.count == 2)
        _ = await js("document.getElementById('text').value='禁止写入'")
        _ = await js("document.getElementById('push').click()")
        await delay(220)
        precondition(work.board.string(forType: .string) != "禁止写入")
        _ = await js("document.querySelector('[data-tab=life]').click()")
        _ = await js("document.querySelector('[data-record]').click()")
        await delay(300)
        let empty = try! app.ledger.entries(on: Date())
        precondition(empty.isEmpty)
        for perm in PhoneAccess.allCases { b.permit(perm, true) }
        let shelf = work.plus.resolve(.moveButton) as! ButtonShelf
        precondition(b.permissions.contains(.buttons) && shelf.allowed)
        let chosen = UUID()
        shelf.example = chosen
        await expectWeb(
            "document.querySelector('#playerButtons button')?.textContent==='下一集'", what: "moved button appeared")
        _ = await js("document.querySelector('#playerButtons button').click()")
        await waitFor("only the locally picked control") { shelf.received == chosen }
        app.modules.set(.moveButton, enabled: false)
        precondition(shelf.example == nil && shelf.received == nil && !b.permissions.contains(.buttons))
        await expectWeb(
            "document.getElementById('playerButtons').childElementCount===0", what: "button removed at revocation")
        app.modules.set(.moveButton, enabled: true)
        precondition(!b.permissions.contains(.buttons))
        print("PASS selected phone button and revocation")
        let routine = Routine(title: "测试问好", steps: [.greet], phone: true)
        precondition(work.routines.save(routine) == nil)
        await expectWeb("!document.querySelector('[data-allow=records]').hidden", what: "new access appeared")
        b.panel?.orderOut(nil)
        _ = await js("document.querySelector('[data-tab=control]').click()")
        _ = await js("document.querySelector('[data-mode=move]').click()")
        _ = await js("(" + touch + ")(true)")
        await waitFor("relative movement") {
            b.inputs.last?.command == .move && b.inputs.last?.x == 40 && b.inputs.last?.y == -61
        }
        _ = await js("(" + touch + ")(false)")
        await waitFor("tap command") { b.inputs.last?.command == .tap }
        precondition(b.inputs.count == 4)
        await expectWeb("!document.querySelector('[data-allow=reading]').hidden", what: "reading permission")
        _ = await js("document.getElementById('readToggle').click()")
        await waitFor("reader control") { b.inputs.last?.command == .reading && b.inputs.last?.value == "start" }
        _ = await js("document.getElementById('targetPlayer').value='org.videolan.vlc'")
        let changed = await js("document.getElementById('targetPlayer').dispatchEvent(new Event('change'))")
        precondition(changed == "true")
        await waitFor("player lock") {
            b.inputs.last?.command == .player && b.inputs.last?.value == "org.videolan.vlc"
        }
        app.modules.set(.reading, enabled: false)
        app.modules.set(.player, enabled: false)
        precondition(!b.permissions.contains(.reading) && !b.permissions.contains(.player))
        app.modules.set(.reading, enabled: true)
        app.modules.set(.player, enabled: true)
        precondition(!b.permissions.contains(.reading) && !b.permissions.contains(.player))
        print("PASS phone reading/player UI commands and module revocation")
        print("PASS mobile play, touch scroll, pointer, tap delivered to simulator and permission revocation")
        b.mockBundle = "com.colliderli.iina"
        func refreshPage() async { _ = await js("document.querySelector('[data-tab=control]').click()") }
        await refreshPage()
        let deck = "document.getElementById('handset').dataset.deck"
        await expectWeb(deck + "==='movie'", what: "movie controls")
        await expectWeb("document.getElementById('toast').hidden", what: "old notification dismissed")
        await snap("adaptive-movie")
        _ = await js("document.querySelector('[data-op=earlier]').click()")
        await waitFor("seek 10") { b.inputs.last?.value == "earlier" }
        _ = await js("document.getElementById('lockDeck').click()")
        b.mockBundle = "com.apple.Preview"
        precondition(!b.adaptiveAction(.init(.adaptive, value: "earlier", option: "movie")))
        await refreshPage()
        await expectWeb("document.querySelector('[data-op=earlier]')?.disabled", what: "stale player key blocked")
        _ = await js("document.getElementById('lockDeck').click()")
        await expectWeb(deck + "==='reader'", what: "reader controls")
        await snap("adaptive-reader")
        work.duty.demo(.waiting)
        b.mockBundle = "com.openai.codex"
        await refreshPage()
        await expectWeb(deck + "==='code' && !!document.querySelector('[data-op=locate]')", what: "task controls")
        host.setContentSize(NSSize(width: 798, height: 735))
        await snap("adaptive-code")
        _ = await js("document.querySelector('[data-op=quiet]').click()")
        await waitFor("only quiet") { work.duty.quiet }
        precondition(!b.jobAction(.init(.duty, value: "approve")))
        precondition(!b.jobAction(.init(.duty, value: "locate", option: "demo.sample")))
        b.permit(.duty, false)
        precondition(b.tokens.isEmpty)
        await refreshPage()
        await expectWeb(
            "document.getElementById('jobBar').hidden && !document.getElementById('standard').hidden && !document.querySelector('[data-op=locate]')",
            what: "ordinary control survives revoking AI events")
        for (bundle, kind, action) in [
            ("com.apple.Music", "music", "previous"), ("com.apple.Safari", "browser", "nextTab"),
        ] {
            b.mockBundle = bundle
            await refreshPage()
            await expectWeb(
                deck + "==='\(kind)' && !!document.querySelector('[data-op=\(action)]')", what: "controls " + kind)
            _ = await js("document.querySelector('[data-op=\(action)]').click()")
            await waitFor("action " + action) { b.inputs.last?.value == action && b.inputs.last?.option == kind }
        }
        app.modules.set(.adaptive, enabled: false)
        await refreshPage()
        await expectWeb(
            "document.getElementById('deck').hidden && document.getElementById('jobBar').hidden && !document.getElementById('standard').hidden",
            what: "revoked categories")
        app.modules.set(.adaptive, enabled: true)
        precondition(!b.permissions.contains(.adaptive))
        host.setContentSize(NSSize(width: 391, height: 774))
        work.duty.demo(.ended)
        work.duty.quiet = false
        print("PASS adaptive phone: movie, foreground guard, pin, reader, tasks, music, browser and revocation")
        _ = await js("document.querySelector('[data-mode=scroll]').click()")
        _ = await js("document.querySelector('[data-tab=life]').click()")
        _ = await js("document.querySelector('[data-record]').click()")
        await expectWeb(
            "document.querySelector('[data-record] b').textContent.startsWith('1')", what: "one water event")
        await delay(900)
        _ = await js("document.getElementById('amount').value='19.35'")
        _ = await js("document.getElementById('cost').click()")
        await expectWeb("document.getElementById('spent').textContent.includes('19.35')", what: "expense")
        await expectWeb("document.getElementById('toast').hidden", what: "record confirmation dismissed")
        await snap("remote-life")
        let events = try! app.ledger.entries(on: Date())
        precondition(events.count == 2 && events.first?.cents == 1935)
        _ = await js("document.querySelector('[data-tab=exchange]').click()")
        _ = await js("document.getElementById('text').value='设备间短消息 123'")
        _ = await js("document.getElementById('push').click()")
        await waitFor("phone text") { work.board.string(forType: .string) == "设备间短消息 123" }
        copyText("654321", to: work.board)
        precondition(app.clipboard.allowedPhoneText() == nil)
        copyText("Mac → 手机", to: work.board)
        _ = await js("document.getElementById('pull').click()")
        await expectWeb("document.getElementById('text').value==='Mac → 手机'", what: "copy text")
        b.offer(PocketItem(payload: .text("临时文字")))
        await expectWeb("!document.getElementById('saveFile').hidden", what: "explicit file share")
        await expectWeb("document.getElementById('toast').hidden", what: "transfer confirmation dismissed")
        await snap("remote-transfer")
        b.clearFile()
        let upload = """
            const canvas=document.createElement('canvas');canvas.width=32;canvas.height=20;
            const c=canvas.getContext('2d');c.fillStyle='green';c.fillRect(0,0,32,20);
            const file=new File([await new Promise(r=>canvas.toBlob(r))],'test.png',{type:'image/png'});
            const d=new DataTransfer();d.items.add(file);
            const f=document.getElementById('upload');f.files=d.files;await f.onchange();return true;
            """
        _ = try! await web.callAsyncJavaScript(upload, arguments: [:], in: nil, contentWorld: .page)
        await waitFor("phone photo to bag") { work.bag.items.first?.imageFile == true }
        print("PASS phone record access, cents, private pasteboard, numeric filtering, photo and file flow")
        _ = await js("document.querySelector('[data-tab=control]').click()")
        host.setContentSize(NSSize(width: 798, height: 700))
        await delay(340)
        await expectWeb("document.getElementById('toast').hidden", what: "photo confirmation dismissed")
        await snap("remote-fold")
        _ = await js("document.querySelector('#actions button').click()")
        await waitFor("approved routine") { work.routines.lastMessage.contains("测试问好") }
        _ = await js("document.querySelector('[data-tab=screen]').click()")
        _ = work.replay.accept("A subtitle", "这是一句字幕", stream: "test", toChinese: true)
        _ = await js("document.getElementById('getLines').click()")
        await expectWeb(
            "document.getElementById('captionLines').textContent.includes('这是一句字幕')", what: "explicit read only")
        app.modules.set(.replay, enabled: false)
        await expectWeb("document.getElementById('captionLines').textContent===''", what: "replay revocation")
        app.modules.set(.replay, enabled: true)
        print("PASS opt-in caption read and immediate module revocation")
        _ = await js("document.getElementById('shot').click()")
        await waitFor("per shot approval") { b.pendingShot }
        b.processShot(allow: false)
        precondition(!b.pendingShot)
        if #available(macOS 14.4, *) {
            let c = try! await SCShareableContent.currentProcess
            let w = c.windows.first { $0.windowID == CGWindowID(host.windowNumber) }!
            if SmokeFrames.offscreen { SmokeFrames.fixtures[w.windowID] = { SmokeFrames.draw("Phone test") } }
            defer { SmokeFrames.fixtures[w.windowID] = nil }
            let src = RegionSource(
                filter: SCContentFilter(desktopIndependentWindow: w),
                area: CGRect(x: 0, y: 0, width: 220, height: 120), window: w)
            precondition(b.share(src))
            await expectWeb("!document.getElementById('view').disabled", what: "region available")
            _ = await js("document.getElementById('view').click()")
            await expectWeb("document.getElementById('video').naturalWidth>0", what: "encrypted region frame")
            await snap("remote-screen")
            b.permit(.region, false)
            precondition(app.capture.live.count == 0 && b.region == nil)
        }
        let overflow = await js("document.documentElement.scrollWidth>innerWidth")
        precondition(overflow == "false")
        b.permit(.clipboard, false)
        b.permit(.records, false)
        await expectWeb(
            "document.getElementById('text').value==='' && document.querySelector('[data-record] b').textContent===''",
            what: "Clear revoked fields")
        _ = await js("document.getElementById('disconnect').click()")
        await waitFor("end pairing") { !b.running }
        precondition(b.phase == .closed && b.sharedName.isEmpty && b.permissions == [.media])
        try! b.startTest()
        await waitFor("second listener") { !b.address.isEmpty }
        precondition(URL(string: b.url)!.fragment != original.fragment)
        app.deskGuard.changed(true)
        precondition(!b.running)
        app.deskGuard.changed(false)
        work.windows.closeAll()
        print(
            "PASS disposable WebKit phone client, relative pointer simulation only, layouts, routine, screen request, disconnect, new key and guard shutdown"
        )
    }
#endif
