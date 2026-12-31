#if DEBUG
    import AppKit
    import ImageIO
    import UniformTypeIdentifiers

    /// Documentation recorder. Only the local guide and sample editor are rendered.
    /// The pointer follows the coordinates injected by WelcomeSmoke, never the real mouse.
    @MainActor
    final class PracticeRecording {
        private var frames: [(CGImage, Double)] = []
        private let target: URL

        init?() {
            guard ProcessInfo.processInfo.environment["LP_RECORD_GUIDE"] == "1",
                let dir = ProcessInfo.processInfo.environment["LIFEPARTNER_SMOKE_DIR"]
            else { return nil }
            target = URL(fileURLWithPath: dir).appendingPathComponent("Practice.gif")
        }
        func capture(_ guide: WelcomeView, editor: ShotPanel? = nil, at p: NSPoint?, down: Bool, seconds: Double) {
            autoreleasepool {
                let size = guide.bounds.size
                let image = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width),
                    pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                let graphics = NSGraphicsContext(bitmapImageRep: image)!
                let ctx = graphics.cgContext
                ctx.interpolationQuality = .high
                @MainActor func snapshot(_ view: NSView) -> CGImage {
                    view.layoutSubtreeIfNeeded()
                    view.displayIfNeeded()
                    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    return bitmap.cgImage!
                }
                ctx.draw(snapshot(guide), in: guide.bounds)
                if let panel = editor?.contentView {
                    ctx.setFillColor(NSColor(0x0B231E, 0.46).cgColor)
                    ctx.fill(guide.bounds)
                    let x = (size.width - panel.bounds.width) / 2
                    let y = (size.height - panel.bounds.height) / 2
                    ctx.saveGState()
                    ctx.setShadow(
                        offset: CGSize(width: 0, height: -4), blur: 14, color: NSColor(0x091C15, 0.4).cgColor)
                    ctx.draw(snapshot(panel), in: panel.bounds.offsetBy(dx: x, dy: y))
                    ctx.restoreGState()
                }
                if let p {
                    let y = size.height - p.y
                    if down {
                        ctx.setFillColor(NSColor(0x4BDC9C, 0.38).cgColor)
                        ctx.setStrokeColor(NSColor.white.cgColor)
                        ctx.setLineWidth(1.6)
                        ctx.addEllipse(in: CGRect(x: p.x - 13, y: y - 13, width: 26, height: 26))
                        ctx.drawPath(using: .fillStroke)
                    }
                    let cursor = NSCursor.arrow
                    let arrow = cursor.image
                    let point = CGPoint(x: p.x - cursor.hotSpot.x, y: y + cursor.hotSpot.y - arrow.size.height)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = graphics
                    arrow.draw(at: point, from: .zero, operation: .sourceOver, fraction: 1)
                    NSGraphicsContext.restoreGraphicsState()
                }
                frames.append((image.cgImage!, seconds))
            }
        }

        func finish() {
            let output = CGImageDestinationCreateWithURL(
                target as CFURL, UTType.gif.identifier as CFString,
                frames.count, nil)!
            CGImageDestinationSetProperties(
                output,
                [
                    kCGImagePropertyGIFDictionary: [
                        kCGImagePropertyGIFLoopCount: 0
                    ]
                ] as CFDictionary)
            for (image, seconds) in frames {
                CGImageDestinationAddImage(
                    output, image,
                    [
                        kCGImagePropertyGIFDictionary: [
                            kCGImagePropertyGIFDelayTime: seconds
                        ]
                    ] as CFDictionary)
            }
            precondition(CGImageDestinationFinalize(output))
            let read = CGImageSourceCreateWithURL(target as CFURL, nil)!
            precondition(CGImageSourceGetCount(read) == frames.count)
            var seconds = 0.0
            for i in frames.indices {
                let loop = CGImageSourceCopyPropertiesAtIndex(read, i, nil)! as NSDictionary
                let gif = loop[kCGImagePropertyGIFDictionary] as! NSDictionary
                seconds += (gif[kCGImagePropertyGIFDelayTime] as! NSNumber).doubleValue
                precondition(CGImageSourceCreateImageAtIndex(read, i, nil)?.width == frames[i].0.width)
            }
            precondition((17...23).contains(seconds))
            print("PASS practice recording", frames.count, "frames,", seconds, "s")
            frames.removeAll()
        }
    }
#endif
