import AppKit
import BuddyCore

extension NSColor {
    convenience init(_ rgb: Int, _ alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
    static let ink = NSColor(0x193A31)
    static let muted = NSColor(0x5B7068)
    static let paper = NSColor(0xF5F8F5)
    static let line = NSColor(0xDFE8E2)
    static let accent = NSColor(0x126C50)
}

extension Kind {
    var tint: NSColor {
        switch self {
        case .water: NSColor(0xDDF1FF)
        case .pee: NSColor(0xFFF1BE)
        case .poop: NSColor(0xFFE4D3)
        case .expense: NSColor(0xD8F3DF)
        case .smoking: NSColor(0xEAE6FC)
        }
    }
    var bar: NSColor {
        switch self {
        case .water: NSColor(0x62B6F2)
        case .pee: NSColor(0xF8C348)
        case .poop: NSColor(0xF09667)
        case .expense: NSColor(0x5BC597)
        case .smoking: NSColor(0xA38DDF)
        }
    }
}

func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    return NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size) ?? base
}

@discardableResult
func text(
    _ label: String, _ rect: NSRect, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
    _ color: NSColor = .ink, _ alignment: NSTextAlignment = .left, fit: Bool = false
) -> CGFloat {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = .byTruncatingTail
    var face = font(size, weight)
    let naturalWidth = (label as NSString).size(withAttributes: [.font: face]).width
    if fit && naturalWidth > rect.width {
        face = font(max(10, size * (rect.width - 1) / naturalWidth), weight)
    }
    let attrs: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: color, .paragraphStyle: style]
    let measured = (label as NSString).size(withAttributes: attrs)
    let box = NSRect(
        x: rect.minX, y: (rect.midY - measured.height / 2).rounded(), width: rect.width,
        height: ceil(measured.height) + 1)
    (label as NSString).draw(in: box, withAttributes: attrs)
    return ceil(measured.width)
}

func box(_ rect: NSRect, _ radius: CGFloat, _ color: NSColor, border: NSColor? = nil) {
    let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    color.setFill()
    shape.fill()
    if let border {
        border.setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }
}

func symbol(
    _ name: String, _ rect: NSRect, _ size: CGFloat = 15, _ color: NSColor = .ink,
    _ weight: NSFont.Weight = .medium
) {
    guard
        let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    else { return }
    let target = NSRect(
        x: round(rect.midX - icon.size.width / 2), y: round(rect.midY - icon.size.height / 2),
        width: icon.size.width, height: icon.size.height)
    let ctx = NSGraphicsContext.current!.cgContext
    // Limit the tint buffer to the glyph, including when drawing in a Retina window.
    ctx.beginTransparencyLayer(in: target.insetBy(dx: -1, dy: -1), auxiliaryInfo: nil)
    icon.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    color.setFill()
    target.fill(using: .sourceIn)
    ctx.endTransparencyLayer()
}

enum Dates {
    static func parts(_ date: Date) -> DateComponents {
        Calendar.current.dateComponents([.year, .month, .day, .weekday, .hour, .minute], from: date)
    }
    static func weekday(_ date: Date) -> String {
        "星期" + ["日", "一", "二", "三", "四", "五", "六"][parts(date).weekday! - 1]
    }
    static func short(_ date: Date) -> String {
        let d = parts(date)
        return "\(d.month!)/\(d.day!)"
    }
    static func label(_ date: Date) -> String {
        let d = parts(date)
        return "\(d.month!)月\(d.day!)日"
    }
    static func time(_ date: Date) -> String {
        let d = parts(date)
        return String(format: "%02d:%02d", d.hour!, d.minute!)
    }
    static func greeting(_ date: Date) -> String {
        [
            "今天适合慢悠悠", "新的一周，慢慢来", "给自己加点甜", "过半啦，伸个懒腰",
            "离周末更近了一点", "快乐快要溢出来啦", "今天，开心最大",
        ][parts(date).weekday! - 1]
    }
}

/// On a Retina panel tiny gradients and SF Symbol tints can trigger full-window
/// intermediate GPU surfaces. Render the changed view at its own backing size.
@MainActor
func renderBitmapLayer(_ view: NSView, paint: () -> Void) {
    guard let layer = view.layer else { return }
    let scale = view.window?.backingScaleFactor ?? 2
    let frame = view.bounds
    let width = Int(ceil(frame.width * scale))
    let height = Int(ceil(frame.height * scale))
    guard
        let bitmap = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return }
    bitmap.translateBy(x: 0, y: CGFloat(height))
    bitmap.scaleBy(x: scale, y: -scale)
    bitmap.translateBy(x: -frame.minX, y: -frame.minY)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
    paint()
    NSGraphicsContext.restoreGraphicsState()
    layer.contentsScale = scale
    layer.contents = bitmap.makeImage()
}

@MainActor
class CanvasView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
class ActionButton: NSButton {
    var actionBlock: () -> Void = {}
    var paint: ((NSRect, Bool) -> Void)?
    private(set) var hovered = false
    private var hoverArea: NSTrackingArea?

    init(_ label: String, action: @escaping () -> Void = {}) {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setAccessibilityLabel(label)
        toolTip = label
        focusRingType = .exterior
        setButtonType(.momentaryChange)
        target = self
        self.action = #selector(tapped)
        actionBlock = action
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    @objc private func tapped() { actionBlock() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
    }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .pointingHand) } }
    override func draw(_ dirtyRect: NSRect) {
        paint?(bounds, isEnabled && (hovered || isHighlighted))
    }
}

@MainActor
func iconButton(_ name: String, _ label: String) -> ActionButton {
    let button = ActionButton(label)
    button.paint = { [weak button] r, hover in
        if hover { box(r, 10, NSColor(0x202D25, 0.065)) }
        symbol(name, r, 15, button?.isEnabled == false ? NSColor(0xC5CAC5) : .ink)
    }
    return button
}
