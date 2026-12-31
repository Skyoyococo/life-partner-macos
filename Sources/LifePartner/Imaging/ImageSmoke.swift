#if DEBUG
    import AppKit
    import BuddyCore

    @MainActor func studioSmoke(_ work: Workbench, snapshot: (NSView, String) -> Void) async {
        func card(_ alternate: Bool) -> CGImage {
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 940, pixelsHigh: 514, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 940, height: 514).fill()
            NSColor(alternate ? 0x21437C : 0x227759).setFill()
            NSRect(x: 0, y: 372, width: 940, height: 142).fill()
            for (i, row) in [
                ["Life Partner", "记录", "统计"], ["喝水", "5", "次"], ["花费", alternate ? "99" : "33", "元"],
                ["工作", "60", "分钟"],
            ].enumerated() {
                for (col, cell) in row.enumerated() {
                    (cell as NSString).draw(
                        at: NSPoint(x: [64, 480, 750][col], y: 418 - i * 121),
                        withAttributes: [
                            .font: NSFont.systemFont(ofSize: 44, weight: .semibold),
                            .foregroundColor: i == 0 ? NSColor.white : NSColor.black,
                        ])
                }
            }
            return bitmap.cgImage!
        }
        let measure = ScreenMeasure(CGRect(x: 2, y: 5, width: 350, height: 119), scale: 2)
        precondition(measure.px == "700 × 238 px" && measure.origin == "X 2   Y 5")
        work.ruler(0, rect: measure.rect)
        work.showColor(PixelColor(34, 119, 89))
        try! await Task.sleep(for: .milliseconds(220))
        for id in ["sample", "measure"] {
            snapshot(work.windows[id]!.contentView!, "v2-" + id)
            work.windows.close(id)
        }
        let origin = MagnifyingGlass.area(
            CGPoint(x: -1439, y: 688), frame: CGRect(x: -1440, y: -200, width: 1440, height: 900), zoom: 4)
        precondition(origin.origin == .zero)
        let context = ImageOps.context(460, 680)!
        context.setFillColor(ImageOps.color(0xF5FAFF))
        context.fill(CGRect(x: 0, y: 0, width: 460, height: 680))
        for y in stride(from: 1, to: 675, by: 11) {
            context.setFillColor(ImageOps.color(y * 8_131_597))
            context.fill(CGRect(x: 10 + y % 42, y: y, width: 40 + (y * 23) % 341, height: 7))
        }
        let page = context.makeImage()!
        let top = page.cropping(to: CGRect(x: 0, y: 0, width: 460, height: 439))!
        let bottom = page.cropping(to: CGRect(x: 0, y: 241, width: 460, height: 439))!
        let a = PageSignature(top)!
        let b = PageSignature(bottom)!
        let shift = try! b.addedRows(after: a)
        let noneShift = try! a.addedRows(after: a)
        print("scroll match", shift as Any)
        precondition(shift == 241 && noneShift == 0)
        var stitched = LongImage()
        try! stitched.append(top, signature: a, rows: 439)
        try! stitched.append(bottom, signature: b, rows: shift!)
        let preview = try! stitched.render()
        let (_, error) = try! ImageOps.difference(page, preview, threshold: 0)
        precondition(error == 0)
        stitched.undo()
        precondition(stitched.rows == 439)
        print("PASS scroll detection, repeat suppression, pixel-identical join, undo")
        let image = card(false)
        let other = card(true)
        let (none, same) = try! ImageOps.difference(image, image)
        precondition(same == 0 && none.width == image.width)
        let (_, portion) = try! ImageOps.difference(image, other)
        print("difference portion on text card", portion)
        precondition(portion > 0.23 && portion < 0.31)
        let known = ImageOps.context(64, 24)!
        known.setFillColor(ImageOps.color(0x123456))
        known.fill(CGRect(x: 0, y: 0, width: 64, height: 24))
        let original = known.makeImage()!
        let lens = MagnifyingGlass(work)
        lens.setImage(original, point: CGPoint(x: 0.5, y: 0.5))
        print("lens sampled sRGB pixel", lens.pixel?.hex as Any)
        precondition(lens.pixel?.hex == "#123456")
        known.setFillColor(ImageOps.color(0xF0EADF))
        known.fill(CGRect(x: 0, y: 0, width: 16, height: 24))
        let (_, fraction) = try! ImageOps.difference(original, known.makeImage()!)
        precondition(fraction == 0.25)
        let limit = 12 * 1024
        let jpeg = try! ImageOps.compress(image, limit: limit)
        precondition(jpeg.count <= limit && ImageOps.decoded(jpeg) != nil)
        print("image 12 KiB budget", jpeg.count, "difference", portion)
        for kind in [ImageTool.compare, .beautify, .compress, .table] {
            let m = work.imageStudio(kind, image)
            if kind == .compare { m.load(other, b: true) }
            let key = "studio." + kind.id
            for _ in 0..<500 {
                try! await Task.sleep(for: .milliseconds(100))
                if m.ready || (!m.message.isEmpty && !m.busy) { break }
            }
            precondition(m.ready, "\(kind) \(m.detail)")
            try! await Task.sleep(for: .milliseconds(320))
            let panel = work.windows[key]!
            snapshot(panel.contentView!, "v2-" + kind.id)
            if kind == .compare {
                m.highlight = true
                try! await Task.sleep(for: .milliseconds(140))
                snapshot(panel.contentView!, "v2-highlights")
            } else if kind == .table {
                print("Table", m.contents)
                precondition(m.contents.contains("喝水") && m.contents.contains("\t"))
                m.copy()
                precondition(work.board.string(forType: .string) == ExtractedTable.export(m.contents))
            }
            panel.close()
        }
        print("PASS image studio: table, compare, compress, beautify")
    }
#endif
