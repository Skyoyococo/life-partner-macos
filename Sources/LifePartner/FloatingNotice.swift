import AppKit

@MainActor
final class FloatingNotice: NSObject {
    private(set) var panel: NSPanel?
    private(set) var body: NSView?
    private var offset: CGFloat = 0
    var changed: (() -> Void)?

    @objc func dismiss() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(dismiss), object: nil)
        guard let panel else { return }
        panel.orderOut(nil)
        self.panel = nil
        body = nil
        changed?()
    }

    func present(_ view: NSView, offset: CGFloat = 0, duration: TimeInterval = 45) {
        dismiss()
        self.offset = offset
        let panel = NSPanel(
            contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = view
        self.panel = panel
        body = view
        if let changed { changed() } else { place() }
        perform(#selector(dismiss), with: nil, afterDelay: duration)
    }

    func place(near pet: NSPanel? = nil, above: Bool = true, gap: CGFloat = 0, hidden: Bool = false) {
        guard let panel, let body, let area = (pet?.screen ?? NSScreen.main)?.visibleFrame else { return }
        guard !hidden else {
            panel.orderOut(nil)
            return
        }
        let width = body.frame.width
        let height = body.frame.height
        var rect = NSRect(
            x: area.maxX - width - 18, y: area.maxY - height - 14 - offset, width: width, height: height)
        if let pet {
            rect.size.height += 9
            rect.origin.x = min(max(area.minX + 6, pet.frame.midX - width / 2), area.maxX - width - 6)
            let y = above ? pet.frame.maxY + gap : pet.frame.minY - rect.height - gap
            rect.origin.y = min(max(y, area.minY + 4), area.maxY - rect.height - 4)
            let bubble = (panel.contentView as? Bubble) ?? Bubble(frame: NSRect(origin: .zero, size: rect.size))
            if panel.contentView !== bubble {
                panel.contentView = bubble
                bubble.addSubview(body)
            }
            bubble.tip = min(width - 26, max(26, pet.frame.midX - rect.minX))
            bubble.above = above
            bubble.needsDisplay = true
        } else if panel.contentView !== body {
            body.removeFromSuperview()
            panel.contentView = body
        }
        panel.setFrame(rect, display: true)
        body.frame = NSRect(x: 0, y: pet != nil && !above ? 9 : 0, width: width, height: height)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

@MainActor private final class Bubble: CanvasView {
    var tip: CGFloat = 0
    var above = true
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        let path = NSBezierPath()
        let base = above ? bounds.height - 11 : 11
        path.move(to: NSPoint(x: tip - 10, y: base))
        path.line(to: NSPoint(x: tip, y: above ? bounds.height : 0))
        path.line(to: NSPoint(x: tip + 10, y: base))
        NSColor(0xFAFCFB).setFill()
        path.fill()
    }
}
