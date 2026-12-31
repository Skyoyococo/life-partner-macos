import AppKit

@MainActor
enum Artwork {
    static func statusIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 21, height: 20), flipped: true) { _ in
            NSColor.black.setFill()
            NSColor.black.setStroke()
            let head = NSBezierPath(
                roundedRect: NSRect(x: 2.1, y: 1, width: 13.7, height: 10.6), xRadius: 6, yRadius: 5)
            head.windingRule = .evenOdd
            for x in [5.0, 10.8] {
                head.appendOval(in: NSRect(x: x, y: 5.1, width: 2, height: 2.9))
            }
            head.fill()
            let body = NSBezierPath()
            body.lineCapStyle = .round
            body.lineWidth = 2.25
            body.move(to: .init(x: 13.5, y: 9.6))
            body.curve(
                to: .init(x: 6.2, y: 14.8), controlPoint1: .init(x: 19.3, y: 16.4),
                controlPoint2: .init(x: 9.2, y: 15))
            body.move(to: .init(x: 3, y: 13.4))
            body.curve(
                to: .init(x: 15.7, y: 17.0), controlPoint1: .init(x: -2.1, y: 18.9),
                controlPoint2: .init(x: 12, y: 18.8))
            body.curve(
                to: .init(x: 18.8, y: 10.3), controlPoint1: .init(x: 18.8, y: 15.8),
                controlPoint2: .init(x: 20, y: 12.9))
            body.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawAppIcon(in ctx: CGContext, scale: CGFloat, art: NSImage) {
        let tile = NSBezierPath(
            roundedRect: NSRect(x: 10, y: 9, width: 108, height: 108), xRadius: 24, yRadius: 24)
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -1.5 * scale), blur: scale * 2.5,
            color: NSColor(0x123D2B, 0.26).cgColor)
        NSColor(0xB3E7CC).setFill()
        tile.fill()
        ctx.restoreGState()
        NSGradient(starting: NSColor(0xF3FFDF), ending: NSColor(0x8FDDBD))?.draw(in: tile, angle: 80)
        NSColor.white.withAlphaComponent(0.58).setStroke()
        tile.lineWidth = 0.9
        tile.stroke()
        ctx.interpolationQuality = .high
        if let cg = art.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.saveGState()
            ctx.translateBy(x: 8, y: 112)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(cg, in: NSRect(x: 0, y: 0, width: 110, height: 98))
            ctx.restoreGState()
        }
    }

    static func exportWidgetArt(to path: String) throws {
        let icons: [String: Buddy] = [
            "water": .drop, "pee": .duck, "poop": .swirl, "smoking": .cloud, "expense": .pig,
        ]
        try Data(contentsOf: QingBrand.source("Qing")).write(
            to: URL(fileURLWithPath: path).appendingPathComponent("qing.png"), options: .atomic)
        for (name, buddy) in icons {
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 128, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)!
            let gc = NSGraphicsContext(bitmapImageRep: bitmap)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = gc
            gc.cgContext.translateBy(x: 0, y: 128)
            gc.cgContext.scaleBy(x: 1, y: -1)
            buddy.draw(.init(x: 0, y: 0, width: 128, height: 128))
            NSGraphicsContext.restoreGraphicsState()
            try bitmap.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
        }
    }

    static func exportIcon(to path: String) throws {
        guard let art = NSImage(contentsOf: QingBrand.source("QingIcon")) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        for scale in [1, 2] {
            for size in [16, 32, 128, 256, 512] {
                let pixels = size * scale
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                let gc = NSGraphicsContext(bitmapImageRep: bitmap)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = gc
                let ctx = gc.cgContext
                let factor = CGFloat(pixels) / 128
                ctx.translateBy(x: 0, y: CGFloat(pixels))
                ctx.scaleBy(x: factor, y: -factor)
                drawAppIcon(in: ctx, scale: factor, art: art)
                NSGraphicsContext.restoreGraphicsState()
                let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
                try bitmap.representation(using: .png, properties: [:])!.write(
                    to: URL(fileURLWithPath: path).appendingPathComponent(name))
            }
        }
    }
}

/// Use a single, small authored portrait in the app chrome. Loading a full sprite sheet to draw
/// each window header would keep the cost of a pet even after the desktop pet is disabled.
@MainActor enum QingBrand {
    static func source(_ name: String) -> URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
            "Resources/Brand/" + name + ".png")
    }
    static let portrait: NSImage = {
        let resource = Bundle.main.url(forResource: "Qing", withExtension: "png")
        let url =
            resource ?? DesktopPet.resources.deletingLastPathComponent().appendingPathComponent("Brand/Qing.png")
        return NSImage(contentsOf: url) ?? NSImage(systemSymbolName: "leaf.fill", accessibilityDescription: "小青")!
    }()
    static func welcomeArt() -> NSImage {
        let url =
            Bundle.main.url(forResource: "WelcomeQing", withExtension: "png")
            ?? DesktopPet.resources.deletingLastPathComponent().appendingPathComponent("Brand/WelcomeQing.png")
        return NSImage(contentsOf: url) ?? portrait
    }

    static func draw(_ frame: NSRect, art: NSImage? = nil) {
        let height = min(frame.height, frame.width * 188 / 212)
        let width = height * 212 / 188
        (art ?? portrait).draw(
            in: NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
