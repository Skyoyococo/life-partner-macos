import AppKit
import BuddyCore

/// Shared by the six-direction toolbox and eight-direction window wheel.
@MainActor final class RingCanvas: CanvasView {
    private static let inset: CGFloat = 5
    static let side: CGFloat = 2 * (CGFloat(RingLayout.radius) + inset)
    private let slots: [(String, String, String)]
    private var step: CGFloat { 2 * .pi / CGFloat(slots.count) }
    private let art: PetView
    private let targetLabel: String
    private let lesson: Bool
    var complete: (Int?) -> Void = { _ in }
    private let marker = CALayer()
    var changed: (Int?) -> Void = { _ in }
    var timerLabel: [String]? { didSet { if timerLabel != oldValue { needsDisplay = true } } }
    var selection: Int? {
        didSet {
            if oldValue != selection {
                moveMarker()
                changed(selection)
            }
        }
    }
    private var center: NSPoint { NSPoint(x: bounds.midX, y: bounds.midY) }
    private var disc: NSRect { bounds.insetBy(dx: Self.inset, dy: Self.inset) }
    private var contrasted: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    init(_ slots: [(String, String, String)], pet: PetView?, targetLabel: String = "", lesson: Bool = false) {
        self.lesson = lesson
        self.slots = slots
        self.targetLabel = targetLabel
        art = PetView(pack: pet?.pack, buddy: pet?.buddy ?? .sprout)
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        let header = targetLabel.isEmpty ? "快捷轮盘" : "窗口魔法，" + targetLabel
        setAccessibilityLabel(header + "，从正上方顺时针依次为" + slots.map { $0.1 }.joined(separator: "、"))
        art.frame = NSRect(x: center.x - 44, y: center.y - 44, width: 88, height: 88)
        autoresizingMask = [.width, .height]
        clipsToBounds = true
        wantsLayer = true
        let tile = NSRect(x: center.x - 77, y: center.y - 154, width: 154, height: 104)
        marker.bounds = NSRect(origin: .zero, size: tile.size)
        marker.isHidden = true
        marker.contents = NSImage(size: tile.size, flipped: true) { [weak self] _ in
            NSGraphicsContext.current?.cgContext.translateBy(x: -tile.minX, y: -tile.minY)
            self?.highlight(-.pi / 2)
            return true
        }
        layer?.addSublayer(marker)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { marker.contentsScale = window.backingScaleFactor }
    }

    private func moveMarker() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let selection, slots.indices.contains(selection), slots[selection].0 != "none" else {
            marker.isHidden = true
            return
        }
        let rotation = CGFloat(selection) * step
        marker.position = point(rotation - .pi / 2, 102)
        marker.setAffineTransform(CGAffineTransform(rotationAngle: rotation))
        marker.isHidden = false
    }

    func glassSurface() -> NSVisualEffectView {
        let surface = NSVisualEffectView(frame: bounds)
        surface.appearance = NSAppearance(named: .darkAqua)
        surface.blendingMode = .behindWindow
        surface.material = .hudWindow
        surface.state = .active
        let circle = disc
        surface.maskImage = NSImage(size: bounds.size, flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(ovalIn: circle).fill()
            return true
        }
        surface.addSubview(self)
        return surface
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        complete(RingLayout.index(x: p.x - center.x, y: center.y - p.y, insideWheel: true, sectors: slots.count))
    }
    override func rightMouseDown(with event: NSEvent) { complete(nil) }

    private func point(_ angle: CGFloat, _ radius: CGFloat) -> NSPoint {
        NSPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    private func stroke(_ path: NSBezierPath, _ color: NSColor, _ width: CGFloat) {
        color.setStroke()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.stroke()
    }

    // Keep the specular edge separate from the blur so the label contrast stays consistent.
    private func lens(_ rect: NSRect, colors: [NSColor], in cg: CGContext) {
        let shape = NSBezierPath(ovalIn: rect)
        NSGradient(colors: colors)?.draw(in: shape, angle: 62)
        let radius = rect.width / 2
        cg.saveGState()
        cg.addEllipse(in: rect)
        cg.clip()
        let white = NSColor.white
        NSGradient(colors: [
            white.withAlphaComponent(0), white.withAlphaComponent(0.04), white.withAlphaComponent(0.18),
        ])?
        .draw(fromCenter: center, radius: radius - 10, toCenter: center, radius: radius, options: [])
        cg.restoreGState()
        cg.saveGState()
        cg.addEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
        cg.setLineWidth(contrasted ? 2 : 1.15)
        cg.replacePathWithStrokedPath()
        cg.clip()
        let ramp: [CGFloat] = contrasted ? [1, 0.7, 0.6, 0.7, 1] : [0.90, 0.30, 0.06, 0.17, 0.62]
        NSGradient(colors: ramp.map { white.withAlphaComponent($0) })?
            .draw(from: point(-2.14, radius), to: point(.pi - 2.14, radius), options: [])
        cg.restoreGState()
    }

    private func highlight(_ angle: CGFloat) {
        let outer = CGFloat(RingLayout.radius) - 6
        let inner = CGFloat(RingLayout.hubRadius) + 6
        let start = angle - step / 2 + 0.026
        let end = angle + step / 2 - 0.026
        let path = CGMutablePath()
        path.move(to: point(start, outer - 12))
        path.addQuadCurve(to: point(start + 0.08, outer), control: point(start, outer))
        path.addArc(
            center: center, radius: outer, startAngle: start + 0.08, endAngle: end - 0.08, clockwise: false)
        path.addQuadCurve(to: point(end, outer - 12), control: point(end, outer))
        path.addLine(to: point(end, inner + 8))
        path.addQuadCurve(to: point(end - 0.13, inner), control: point(end, inner))
        path.addArc(center: center, radius: inner, startAngle: end - 0.13, endAngle: start + 0.13, clockwise: true)
        path.addQuadCurve(to: point(start, inner + 8), control: point(start, inner))
        path.closeSubpath()
        let shape = NSBezierPath(cgPath: path)
        NSGradient(starting: NSColor(0xB9FFE9, 0.24), ending: NSColor(0x47F4C9, 0.13))?
            .draw(in: shape, angle: 65)
        stroke(shape, NSColor(0xBCFFEC, 0.54), 0.85)
        let glint = NSBezierPath()
        let degrees = angle * 180 / .pi
        glint.appendArc(withCenter: center, radius: outer, startAngle: degrees - 9, endAngle: degrees + 9)
        stroke(glint, NSColor(0xABFFDD), 2.5)
    }

    override var wantsUpdateLayer: Bool { lesson }
    override func updateLayer() {
        if lesson { renderBitmapLayer(self) { drawRing(bounds) } } else { super.updateLayer() }
    }
    override func draw(_ dirtyRect: NSRect) { drawRing(dirtyRect) }
    private func drawRing(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        if !lesson { cg.clear(dirtyRect.intersection(bounds)) }
        if lesson || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || contrasted {
            NSColor(0x17222D).setFill()
            NSBezierPath(ovalIn: disc).fill()
        }
        lens(disc, colors: [NSColor(0x08182A, 0.26), NSColor(0x08182A, 0.32), NSColor(0x051627, 0.39)], in: cg)
        let cuts = NSBezierPath()
        for i in slots.indices {
            let angle = CGFloat(i) * step - .pi / 2 + step / 2
            cuts.move(to: point(angle, 67))
            cuts.line(to: point(angle, 136))
        }
        stroke(cuts, .white.withAlphaComponent(contrasted ? 0.5 : 0.21), 0.6)
        for (i, slot) in slots.enumerated() {
            let angle = CGFloat(i) * step - .pi / 2
            let active = slot.0 != "none"
            let p = point(angle, 102)
            let ink = NSColor.white.withAlphaComponent(active ? 0.98 : 0.47)
            cg.saveGState()
            if !lesson {
                cg.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: NSColor(0x031722, 0.40).cgColor)
            }
            let icon = slot.0 == "bag" ? "backpack" : slot.2
            symbol(
                icon, NSRect(x: p.x - 19, y: p.y - 27, width: 38, height: 30), 20, ink, .medium)
            text(
                slot.1, NSRect(x: p.x - 40, y: p.y + 5, width: 80, height: 20), 13,
                .medium, ink, .center, fit: true)
            cg.restoreGState()
        }
        let inset = center.x - CGFloat(RingLayout.hubRadius)
        lens(
            bounds.insetBy(dx: inset, dy: inset),
            colors: [NSColor(0xDCFFF8, 0.30), NSColor(0x6DAC9C, 0.13), NSColor(0xC9F3F2, 0.02)], in: cg)
        if let label = timerLabel, label.count == 2 {
            text(
                label[0], NSRect(x: center.x - 44, y: center.y - 24, width: 88, height: 27), 17, .bold, .white,
                .center, fit: true)
            text(
                label[1], NSRect(x: center.x - 44, y: center.y + 4, width: 88, height: 20), 12, .medium, .white,
                .center, fit: true)
            return
        }
        cg.saveGState()
        if !targetLabel.isEmpty {
            cg.translateBy(x: center.x, y: center.y - 9)
            cg.scaleBy(x: 0.80, y: 0.80)
            cg.translateBy(x: -center.x, y: -center.y)
        }
        cg.translateBy(x: art.frame.minX, y: art.frame.minY)
        if lesson { QingBrand.draw(art.bounds) } else { art.render(elapsed: 0) }
        cg.restoreGState()
        if !targetLabel.isEmpty {
            let title = targetLabel.count > 12 ? String(targetLabel.prefix(11)) + "…" : targetLabel
            text(
                title, NSRect(x: center.x - 37, y: center.y + 20, width: 74, height: 17), 11, .semibold, .white,
                .center, fit: true)
        }
    }
}
