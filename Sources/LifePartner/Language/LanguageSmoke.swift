#if DEBUG
    import AppKit
    import Translation
    import AVFoundation

    @MainActor func testLanguage(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        let language = app.language!
        precondition(language.library.file == nil && app.toolbox.title("translate") == "⌃⌥D")
        let service = NSPasteboard.withUniqueName()
        defer { service.releaseGlobally() }
        var message: NSString?
        let installed: Bool
        if #available(macOS 15, *) {
            installed =
                await LanguageAvailability().status(
                    from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "zh-Hans"))
                == .installed
        } else {
            installed = false
        }
        func results(_ view: NSView) -> [String] {
            var values = view.subviews.flatMap { results($0) }
            if let text = view as? NSTextView { values.append(text.string) }
            return values
        }
        for source in ["companion", "周末愉快"] {
            service.clearContents()
            service.setString(source, forType: .string)
            language.translateSelection(service, userData: nil, error: &message)
            precondition(message == nil)
            let panel = language.translation!
            var values = [String]()
            // A cold on-device model may take longer than 15 s on a busy Mac.
            // Keep the same equality checks and stop as soon as the result appears.
            for _ in 0..<(installed ? 450 : 6) {
                try! await Task.sleep(for: .milliseconds(100))
                values = results(panel.contentView!).filter { !$0.isEmpty }
                if values.count >= 2 { break }
            }
            snapshot(panel.contentView!, source == "companion" ? "translate-en" : "translate-zh")
            precondition(values.contains(source))
            if installed {
                print("Apple translation test:", values)
                guard let target = values.first(where: { $0 != source }) else { fatalError("no translation") }
                let card = language.library.deck.find(source)!
                let english = Pronunciation.english(source, target)
                precondition(english == (source == "companion" ? source : target))
                precondition(language.library.player.current == nil)
                precondition(card.meaning == target && !card.favorite)
                if source == "companion" { language.library.change { $0.toggleStar(card.id) } }
            }
        }
        // Synthesize a buffer in memory. No sound is sent to the system output.
        let testPlayer = AVSpeechSynthesizer()
        let sample = Pronunciation.makeUtterance("companion")
        let (audio, sink) = AsyncStream<Bool>.makeStream()
        testPlayer.write(sample) { @Sendable buffer in
            if let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 {
                sink.yield(true)
                sink.finish()
            }
        }
        let timeout = Task {
            try? await Task.sleep(for: .seconds(10))
            sink.finish()
        }
        let rendered = await audio.first { @Sendable in $0 }
        timeout.cancel()
        precondition(rendered == true && language.library.player.current == nil)
        print("PASS generated English audio into a memory buffer without playback")
        app.toolbox.run("translate")
        precondition(language.translation == nil)
        app.toolbox.run("words")
        try! await Task.sleep(for: .milliseconds(300))
        snapshot(language.book!.contentView!, "wordbook")
        let words = language.library.deck.due(at: Date())
        if installed { precondition(words.count == 2) }
        for word in words {
            precondition(language.library.change { try $0.grade(word.id, .remembered) })
        }
        precondition(language.library.deck.due(at: Date()).isEmpty)
        language.book?.close()
        precondition(language.book == nil && language.translation == nil)
        await testShortcutSelection(app, installed: installed, snapshot: snapshot)
        print("PASS service selection, language panel, wordbook and review. Language packs installed:", installed)
    }

    @MainActor private func testShortcutSelection(
        _ app: AppDelegate, installed: Bool, snapshot: (NSView, String) -> Void
    ) async {
        let language = app.language!
        let original = language.selection
        let board = NSPasteboard.withUniqueName()
        let history = ClipboardHistory(board: board, defaults: nil)
        defer {
            language.selection = original
            history.setEnabled(false)
            board.releaseGlobally()
        }
        let source = NSTextView(frame: NSRect(x: 0, y: 0, width: 150, height: 55))
        source.string = "Life Partner"
        source.setSelectedRange(NSRange(location: 5, length: 7))
        board.clearContents()
        board.setString("old", forType: .string)
        board.setString("<b>old</b>", forType: .html)
        history.setEnabled(true)
        let pid: pid_t = 98765
        var copies = 0
        language.selection = SelectionReader(
            history: history, frontmost: { pid }, inspect: { _, _ in .unavailable },
            requestCopy: { target in
                precondition(target == pid)
                copies += 1
                return source.writeSelection(to: board, types: source.writablePasteboardTypes)
            })
        // Use the normal tool entry point. Only the external process and its private pasteboard are simulated.
        app.toolbox.run("translate")
        for _ in 0..<150 {
            try! await Task.sleep(for: .milliseconds(100))
            if language.translation != nil && (!installed || language.library.deck.find("Partner") != nil) {
                break
            }
        }
        precondition(copies == 1 && language.translation != nil)
        if installed {
            guard let card = language.library.deck.find("Partner") else {
                fatalError("shortcut selection did not translate")
            }
            print("Shortcut selection:", card.term, card.meaning)
            precondition(card.term == "Partner" && !card.meaning.isEmpty)
            precondition(
                language.library.deck.find("old") == nil && language.library.deck.find("Life Partner") == nil)
        }
        snapshot(language.translation!.contentView!, "translate-shortcut")
        let panel = language.translation!
        app.toolbox.run("translate")
        precondition(language.translation == nil && !panel.isVisible && copies == 1)
        // A second invocation while selection access is pending should cancel the lookup.
        app.toolbox.run("translate")
        app.toolbox.run("translate")
        try! await Task.sleep(for: .milliseconds(100))
        precondition(language.translation == nil && copies == 1)
        language.show("")
        precondition(language.translation?.isVisible == true)
        app.toolbox.run("translate")
        precondition(language.translation == nil && copies == 1)
        print("PASS translation toggle, pending cancellation, service and manual entry dismissal")
        history.checkNow()
        precondition(history.items.isEmpty)
        precondition(board.string(forType: .string) == "old" && board.string(forType: .html) == "<b>old</b>")
        func read(_ result: SelectionResult, badge: Bool = false, compatible: Bool = true) async -> SelectionResult
        {
            language.selection.inspect = { _, _ in result }
            return await language.selection.read(
                pid: pid, badgeOnly: badge, compatible: compatible, active: { true })
        }
        for probe in [SelectionResult.text("native"), .noPermission, .secure, .empty] {
            let result = await read(probe)
            precondition(result == probe)
        }
        _ = await read(.unavailable, badge: true)
        _ = await read(.unavailable, compatible: false)
        precondition(copies == 1)
        language.selection.requestCopy = { _ in true }
        let old = board.changeCount
        let noCopy = await read(.unavailable)
        precondition(noCopy == .unavailable && board.changeCount == old)
        language.selection.requestCopy = { _ in
            board.clearContents()
            board.setString("first", forType: .string)
            board.clearContents()
            return board.setString("new user copy", forType: .string)
        }
        let race = await read(.unavailable)
        precondition(race == .unavailable && board.string(forType: .string) == "new user copy")
        history.checkNow()
        precondition(history.items == ["new user copy"])
        board.clearContents()
        board.setString("hidden", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        language.selection.requestCopy = { _ in preconditionFailure("unsafe copy") }
        _ = await read(.unavailable)
        language.selection.frontmost = { pid + 1 }
        let switched = await read(.text("unrelated"))
        precondition(switched == .empty)
        print(
            "PASS selected substring through shortcut, restore formats, history exclusion, stale and concurrent copies, protected fields, badge, focus switch"
        )
    }
#endif
