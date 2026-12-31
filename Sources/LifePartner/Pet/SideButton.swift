import AppKit

/// Only other mouse buttons. Never install a keyboard tap. Short clicks are replayed
/// below this tap, so browser back / opening a new tab still work.
@MainActor final class SideButton {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var down: CGEvent?
    private var consumed = false
    private var button: Int64 = 3
    weak var ring: ToolRing?
    var listening: Bool { port != nil }
    func start(button: Int, ring: ToolRing) {
        stop()
        guard (2...4).contains(button), AXIsProcessTrusted() else { return }
        self.ring = ring
        self.button = Int64(button)
        let mask = [CGEventType.otherMouseDown, .otherMouseUp, .otherMouseDragged].reduce(CGEventMask(0)) {
            $0 | (1 << $1.rawValue)
        }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                callback: { proxy, type, event, raw in
                    guard let raw else { return .passUnretained(event) }
                    let receiver = Unmanaged<SideButton>.fromOpaque(raw).takeUnretainedValue()
                    let pass = MainActor.assumeIsolated { receiver.handle(proxy, type, event) }
                    return pass ? .passUnretained(event) : nil
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        else { return }
        self.port = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }
    func revealed() {
        if down != nil { consumed = true }
    }
    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            down = nil
            ring?.cancelSide()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return true
        }
        guard let ring, event.getIntegerValueField(.mouseEventButtonNumber) == button else { return true }
        let point = NSPoint(x: event.location.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - event.location.y)
        switch type {
        case .otherMouseDown:
            guard let copy = event.copy(), ring.beginSide(at: point) else { return true }
            down = copy
            consumed = false
            return false
        case .otherMouseDragged:
            guard let down else { return true }
            if !consumed && hypot(event.location.x - down.location.x, event.location.y - down.location.y) > 6 {
                self.down = nil
                if ring.sidePending {
                    ring.cancelSide()
                    down.tapPostEvent(proxy)
                    return true
                }
            }
            return false
        case .otherMouseUp:
            guard let down else { return true }
            self.down = nil
            if !consumed && ring.sidePending {
                ring.cancelSide()
                down.tapPostEvent(proxy)
                return true
            }
            // Avoid running any tool (or permission dialog) inside the tap callback.
            ring.releaseSide(at: point)
            return false
        default: return true
        }
    }
    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
        down = nil
        consumed = false
        ring = nil
    }
}
