#if DEBUG
    import AppKit
    import CoreImage

    /// Use a synthetic test card and a private pasteboard, without touching desktop contents or language downloads.
    @MainActor func testShotAnalysis(_ capture: Capture, snapshot: (NSView, String) -> Void) async {
        let url = "https://example.org/shot"
        let code = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(url.utf8)])!.outputImage!
            .transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let qr = CIContext().createCGImage(code, from: code.extent)!
        let card = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 880, pixelsHigh: 580,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: card)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: card.size).fill()
        NSGraphicsContext.current!.cgContext.draw(
            qr, in: CGRect(x: 590, y: 52, width: qr.width, height: qr.height))
        for (line, y) in [
            ("Life Partner", 466), ("今天记得喝水", 380), ("138 1234 5678", 220), ("demo@example.org", 108),
        ] {
            (line as NSString).draw(
                at: NSPoint(x: 48, y: y),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 44, weight: .medium), .foregroundColor: NSColor.black,
                ])
        }
        NSGraphicsContext.restoreGraphicsState()
        precondition(ShotScanner.containsContact("电话 +86 138-1234-5678"))
        precondition(ShotScanner.containsContact("test.name+tag@work.example.com"))
        precondition(!ShotScanner.containsContact("12345678901"))
        precondition(ShotTranslation.prefersChinese("Have a nice day!"))
        precondition(!ShotTranslation.prefersChinese("今天记得喝水"))
        precondition(ShotReading(lines: ["Hello", "there", "你好", "朋友"]).continuousText == "Hello there你好朋友")
        capture.edit(card)
        weak let editor = capture.editors.first!
        let canvas = editor!.canvas
        try! await Task.sleep(for: .milliseconds(200))
        snapshot(editor!.contentView!, "shot-card")
        let bar = editor!.contentView!.subviews.flatMap(\.subviews).compactMap { $0 as? ShotActionsBar }.first!
        func press(_ label: String) {
            let button = bar.subviews.first { $0.accessibilityLabel() == label } as! ActionButton
            precondition(!button.isHidden)
            button.performClick(nil)
        }
        func waitForResult() async -> ShotReading {
            for _ in 0..<900 {
                if let reading = editor?.result?.reading { return reading }
                if editor?.result == nil { break }
                try! await Task.sleep(for: .milliseconds(50))
            }
            fatalError("No screenshot result \(editor?.result?.action.rawValue ?? "nil") \(bar.status ?? "nil")")
        }
        press("取字")
        let full = await waitForResult()
        print("Vision on test card:", full.lines)
        precondition(full.text.contains("Life Partner") && full.text.contains("喝水"))
        try! await Task.sleep(for: .milliseconds(200))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func checkSelection(_ view: NSView) -> Bool {
            if let text = view as? NSTextView, text.string.contains("喝水") {
                text.setSelectedRange((text.string as NSString).range(of: "喝水"))
                let written = text.writeSelection(to: board, types: text.writablePasteboardTypes)
                return written && board.string(forType: .string) == "喝水"
            }
            return view.subviews.contains { checkSelection($0) }
        }
        snapshot(editor!.result!.contentView!, "shot-text")
        precondition(checkSelection(editor!.result!.contentView!))
        editor!.chooseRegion(for: .text)
        let original = editor!.frame
        for (type, x, y) in [
            (NSEvent.EventType.leftMouseDown, 0.63, 0.98), (.leftMouseDragged, 0.2, 0.69),
            (.leftMouseUp, 0.015, 0.56),
        ] {
            let point = canvas.convert(NSPoint(x: canvas.bounds.width * x, y: canvas.bounds.height * y), to: nil)
            editor!.sendEvent(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor!.windowNumber,
                    context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        let part = await waitForResult()
        precondition(editor!.frame == original && editor!.result?.cropped == true && canvas.marks.isEmpty)
        precondition(part.text.contains("喝水") && !part.text.contains("demo"))
        press("翻译")
        let translation = await waitForResult()
        precondition(translation.text == full.text)
        try! await Task.sleep(for: .milliseconds(550))
        snapshot(editor!.result!.contentView!, "shot-translate")
        press("二维码")
        let decoded = await waitForResult()
        precondition(decoded.lines == [url])
        try! await Task.sleep(for: .milliseconds(150))
        snapshot(editor!.result!.contentView!, "shot-qr")
        press("自动打码")
        let pendingCopy: Void? = try? editor!.copy(to: board)
        precondition(pendingCopy == nil && board.string(forType: .string) == "喝水")
        editor!.togglePin()
        precondition(!canvas.pinned)
        for _ in 0..<900 {
            if bar.status?.contains("正在") != true { break }
            try! await Task.sleep(for: .milliseconds(50))
        }
        print("Masks:", canvas.marks.first?.masks ?? [], bar.status ?? "")
        snapshot(editor!.contentView!, "shot-auto")
        precondition(canvas.marks.count == 1 && canvas.marks[0].masks.count == 2)
        let covered = try! await ShotScanner.shared.read(.text, image: canvas.analysisImage())
        precondition(
            covered.text.contains("喝水") && !covered.text.contains("demo") && !covered.text.contains("138"))
        canvas.undoMark()
        precondition(canvas.marks.isEmpty && bar.status == nil)
        press("打码")
        precondition(canvas.tool == .mask)
        let mask = ShotMark(
            tool: .mask, color: .clear, thickness: 2,
            points: [NSPoint(x: 879.1, y: 320.1), NSPoint(x: 0.9, y: 0.9)])
        canvas.append(mask)
        snapshot(editor!.contentView!, "shot-masked")
        press("二维码")
        let hidden = await waitForResult()
        precondition(hidden.lines.isEmpty)
        press("取字")
        let masked = await waitForResult()
        precondition(masked.text.contains("喝水") && !masked.text.contains("demo") && !masked.text.contains("138"))
        weak let lastResult = editor!.result
        editor!.togglePin()
        precondition(editor!.result == nil)
        try! editor!.copy(to: board)
        let png = try! canvas.png()
        for data in [png, board.data(forType: .png)!] {
            let rep = NSBitmapImageRep(data: data)!
            precondition(rep.pixelsWide == 880 && rep.pixelsHigh == 580)
            for (x, y) in [(0, 259), (879, 579), (51, 418), (678, 474)] {
                let pixel = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                precondition(
                    pixel.alphaComponent == 1
                        && pixel.redComponent + pixel.blueComponent + pixel.greenComponent < 0.01)
            }
            precondition(rep.colorAt(x: 0, y: 258)!.usingColorSpace(.sRGB)!.greenComponent > 0.95)
        }
        editor!.togglePin()
        canvas.undoMark()
        press("自动打码")
        try! await Task.sleep(for: .milliseconds(30))
        editor!.close()
        try! await Task.sleep(for: .milliseconds(350))
        precondition(canvas.marks.isEmpty && capture.editors.isEmpty && editor == nil && lastResult == nil)
        print("PASS screenshot OCR, QR, translation UI, selection, masks, undo, copy, PNG and cleanup")
    }
#endif
