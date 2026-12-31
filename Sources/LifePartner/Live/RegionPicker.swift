import AppKit

/// One transparent overlay per display. All rectangles passed to ScreenCaptureKit are top-left points.
@MainActor final class RegionPicker {
    enum Choice {
        case cancel, window
        case region(CGDirectDisplayID, CGRect)
    }
    private var panels: [NSPanel] = []
    private var keys: Any?
    private let complete: (Choice) -> Void
    init(hint: String, ruler: Bool = false, complete: @escaping (Choice) -> Void) {
        self.complete = complete
        for screen in NSScreen.screens {
            guard
                let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                    .uint32Value
            else { continue }
            let panel = PickingPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                defer: false, screen: screen)
            panel.setFrame(screen.frame, display: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.backgroundColor = .clear
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = PickingView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.hint = hint
            view.ruler = ruler ? screen.backingScaleFactor : nil
            view.finish = { [weak self] rect in
                if let rect { self?.finish(.region(id, rect)) } else { self?.finish(.cancel) }
            }
            panel.contentView = view
            panels.append(panel)
            panel.orderFrontRegardless()
        }
        panels.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.makeKey()
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.finish(.cancel) } else if event.keyCode == 49 { self?.finish(.window) }
            return nil
        }
    }
    func finish(_ result: Choice) {
        guard let keys else { return }
        NSEvent.removeMonitor(keys)
        self.keys = nil
        panels.forEach { $0.close() }
        panels.removeAll()
        complete(result)
    }
}

private final class PickingPanel: NSPanel { override var canBecomeKey: Bool { true } }
private final class PickingView: CanvasView {
    var finish: (CGRect?) -> Void = { _ in }
    var hint = ""
    var ruler: CGFloat?
    private var anchor: NSPoint?
    private var selection = NSRect.zero
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func rightMouseDown(with event: NSEvent) { finish(nil) }
    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow, from: nil)
        selection = .zero
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let a = anchor else { return }
        let b = convert(event.locationInWindow, from: nil)
        selection = NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            .integral.intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        if ruler != nil && (selection.width > 0 || selection.height > 0) {
            finish(selection)
        } else if selection.width >= 2 && selection.height >= 2 {
            finish(selection)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.27).setFill()
        bounds.fill(using: .copy)
        if !selection.isEmpty || (ruler != nil && (selection.width > 0 || selection.height > 0)) {
            NSColor.clear.setFill()
            selection.fill(using: .copy)
            NSColor(0x72EDB8).setStroke()
            NSBezierPath(rect: selection).stroke()
            if let scale = ruler {
                let cross = NSBezierPath()
                for x in [selection.minX, selection.maxX] {
                    cross.move(to: NSPoint(x: x, y: 0))
                    cross.line(to: NSPoint(x: x, y: bounds.height))
                }
                for y in [selection.minY, selection.maxY] {
                    cross.move(to: NSPoint(x: 0, y: y))
                    cross.line(to: NSPoint(x: bounds.width, y: y))
                }
                NSColor(0x72EDB8).withAlphaComponent(0.72).setStroke()
                cross.lineWidth = 1
                cross.stroke()
                let label = CGRect(
                    x: min(selection.minX, bounds.width - 296),
                    y: selection.minY < 42 ? min(bounds.height - 36, selection.maxY + 6) : selection.minY - 37,
                    width: 292, height: 32)
                box(label, 8, .ink)
                text(ScreenMeasure(selection, scale: scale).short, label, 13, .semibold, .white, .center)
                return
            }
            let size = "\(Int(selection.width)) × \(Int(selection.height))"
            let label = NSRect(
                x: min(selection.minX, bounds.width - 115), y: max(0, selection.minY - 31), width: 110, height: 26)
            box(label, 8, .ink)
            text(size, label, 12, .medium, .white, .center)
        } else {
            let label = NSRect(x: bounds.midX - 180, y: 52, width: 360, height: 38)
            box(label, 12, .ink)
            text(hint, label, 14, .semibold, .white, .center)
        }
    }
}
