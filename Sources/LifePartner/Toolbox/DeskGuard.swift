import AppKit
import Carbon.HIToolbox

/// The transparent input surfaces live on every Space. Only the pet under the pointer is drawn.
/// Nonactivating panels take keyboard focus without bringing the app or dashboard forward.
@MainActor final class DeskGuard: NSObject {
    private(set) var shields: [GuardPanel] = []
    private var markers: [GuardMarker] = []
    private(set) var following = false
    private var art: (() -> PetView)?
    private var side: CGFloat = 0
    private var live = false
    private(set) var switchKeys: [EventHotKeyRef] = []
    private var guardedApp: NSRunningApplication?
    private var keyMonitor: Any?
    private weak var previousKey: NSWindow?
    private var initialPoint = NSPoint.zero
    var active: Bool { art != nil }
    var changed: (Bool) -> Void = { _ in }
    var followingChanged: (Bool) -> Void = { _ in }
    var isRestoreKey: (NSEvent) -> Bool = { _ in false }

    // Unlike presentationOptions these temporary bindings don't require activating Life Partner.
    // Only request the switch combinations; leave the system settings and emergency shortcuts alone.
    private func registerSwitchKeys() {
        let combinations = [
            (kVK_Tab, cmdKey), (kVK_Tab, cmdKey | shiftKey),
            (kVK_LeftArrow, controlKey), (kVK_RightArrow, controlKey),
            (kVK_UpArrow, controlKey), (kVK_DownArrow, controlKey),
        ]
        for (index, combination) in combinations.enumerated() {
            var ref: EventHotKeyRef?
            let hotKey = EventHotKeyID(signature: Self.switchSignature, id: UInt32(index + 1))
            if RegisterEventHotKey(
                UInt32(combination.0), UInt32(combination.1), hotKey,
                GetApplicationEventTarget(), 0, &ref) == noErr, let ref
            {
                switchKeys.append(ref)
            }
        }
    }
    nonisolated static let switchSignature: OSType = 0x4C50_4753

    func arm(art: @escaping () -> PetView, petSize: CGFloat, testFrames: [NSRect]? = nil) {
        guard !active else { return }
        self.art = art
        side = max(244, min(430, petSize * 2.15))
        initialPoint = NSEvent.mouseLocation
        changed(true)
        if let testFrames {
            install(testFrames)
            return
        }
        live = true
        guardedApp = NSWorkspace.shared.frontmostApplication
        previousKey = guardedApp == .current ? NSApp.keyWindow : nil
        registerSwitchKeys()
        install(NSScreen.screens.map(\.frame))
        NotificationCenter.default.addObserver(
            self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
    }

    // Carbon normally delivers the registered shortcut. Also handle local delivery.
    func handleKey(_ event: NSEvent) -> Bool {
        guard active, event.type == .keyDown else { return false }
        if isRestoreKey(event) {
            if !event.isARepeat { disarm() }
            return true
        }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if (event.keyCode == 53 && flags == [.command, .option])
            || (event.keyCode == 12 && flags == [.control, .command])
        {
            return false
        }
        follow(NSEvent.mouseLocation)
        return true
    }

    @objc private func displayChanged() {
        let frames = NSScreen.screens.map(\.frame)
        guard active, !frames.isEmpty, frames != shields.map(\.frame) else { return }
        install(frames)
        if following { follow(NSEvent.mouseLocation) }
    }

    @objc private func appChanged(_ note: Notification) {
        // Some system switching shortcuts take precedence. Return only after an actual
        // foreground switch, never on arm/disarm, and never raise our own windows.
        guard active, live, let original = guardedApp, original != .current,
            original.activationPolicy == .regular, !original.isTerminated, !original.isHidden,
            let other = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            other.activationPolicy == .regular, other != original, other == NSWorkspace.shared.frontmostApplication
        else { return }
        original.activate(options: [])
        panel(at: NSEvent.mouseLocation)?.makeKey()
    }

    @objc private func spaceChanged() {
        guard active else { return }
        // System gestures can be handled before an app receives the swipe. Ask AppKit to
        // return to the original per-display Space, without moving its marker to a new one.
        let point = NSEvent.mouseLocation
        follow(point)
        if let marker = markers.first(where: { !$0.isOnActiveSpace }) {
            marker.makeKeyAndOrderFront(nil)
        }
        panel(at: point)?.makeKeyAndOrderFront(nil)
    }

    private func panel(at point: NSPoint) -> GuardPanel? {
        shields.first { NSMouseInRect(point, $0.frame, false) }
            ?? shields.first { $0.frame.insetBy(dx: -0.5, dy: -0.5).contains(point) } ?? shields.first
    }

    private func install(_ frames: [NSRect]) {
        guard let art else { return }
        let old = shields
        let oldMarkers = markers
        shields = frames.map { frame in
            let panel = GuardPanel(frame: frame, art: art(), side: side)
            panel.onActivity = { [weak self] point, stationaryMove in
                guard let self, !stationaryMove || self.following || point != self.initialPoint else { return }
                self.follow(point)
            }
            return panel
        }
        if live {
            markers = frames.map { GuardMarker(screen: $0) }
            for marker in markers { marker.orderFrontRegardless() }
            // Commit the hit surfaces for all displays together. Background panels can
            // otherwise wait for a subsequent drawing pass to become hit-testable.
            for panel in shields {
                panel.orderFrontRegardless()
                panel.display()
            }
            panel(at: NSEvent.mouseLocation)?.makeKeyAndOrderFront(nil)
            CATransaction.flush()
        }
        for panel in old { panel.orderOut(nil) }
        for marker in oldMarkers { marker.orderOut(nil) }
    }

    private func follow(_ point: NSPoint) {
        guard active, let current = panel(at: point) else { return }
        if !following {
            following = true
            followingChanged(true)
        }
        for panel in shields where panel !== current { panel.hidePet() }
        current.movePet(to: point)
    }

    func disarm() {
        guard active else { return }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        art = nil
        for ref in switchKeys { UnregisterEventHotKey(ref) }
        switchKeys.removeAll()
        guardedApp = nil
        live = false
        for panel in shields { panel.orderOut(nil) }
        for marker in markers { marker.orderOut(nil) }
        shields.removeAll()
        markers.removeAll()
        if following { followingChanged(false) }
        following = false
        changed(false)
        if NSWorkspace.shared.frontmostApplication == .current, previousKey?.isVisible == true {
            previousKey?.makeKey()
        }
        previousKey = nil
    }
}

/// A small status label belongs to the starting Space of each monitor. The hit surface above
/// it covers every Space, including during system-managed transitions.
@MainActor private final class GuardMarker: NSPanel {
    override var canBecomeKey: Bool { true }
    init(screen: NSRect) {
        let rect = NSRect(x: screen.midX - 49, y: screen.minY + 32, width: 98, height: 30)
        super.init(
            contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        animationBehavior = .none
        collectionBehavior = [.stationary, .fullScreenAuxiliary, .ignoresCycle]
        level = .statusBar
        contentView = Tag(frame: NSRect(origin: .zero, size: rect.size))
    }
    private final class Tag: CanvasView {
        override func draw(_ dirtyRect: NSRect) {
            box(bounds, 15, NSColor(0x1A3934, 0.92))
            symbol("shield.fill", NSRect(x: 11, y: 0, width: 20, height: 30), 12, NSColor(0xB2EED2))
            text("守护中", NSRect(x: 34, y: 0, width: 52, height: 30), 13, .semibold, .white, .center)
        }
    }
}

@MainActor final class GuardPanel: NSPanel {
    var onActivity: (NSPoint, Bool) -> Void = { _, _ in }
    private let pet: GuardMascot
    var petFrame: NSRect? { pet.isHidden ? nil : pet.frame }
    override var canBecomeKey: Bool { true }
    init(frame: NSRect, art: PetView, side: CGFloat) {
        pet = GuardMascot(art: art, side: min(side, frame.width * 0.6, frame.height * 0.68))
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Life Partner · 离席守护"
        level = .screenSaver
        collectionBehavior = [
            .canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle,
        ]
        hidesOnDeactivate = false
        hasShadow = false
        isReleasedWhenClosed = false
        isMovable = false
        isOpaque = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        // Fully clear pixels can be click-through. Keep this input surface nearly transparent
        // for the whole session, including before the first mouse-down and while dragging.
        backgroundColor = NSColor.black.withAlphaComponent(0.01)
        animationBehavior = .none
        let surface = NSView(frame: NSRect(origin: .zero, size: frame.size))
        surface.setAccessibilityLabel("离席守护，按原快捷键恢复")
        contentView = surface
        setFrame(frame, display: false)
        surface.addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.activeAlways, .mouseMoved, .inVisibleRect], owner: surface, userInfo: nil))
        pet.isHidden = true
        surface.addSubview(pet)
    }
    func movePet(to global: NSPoint) {
        let p = convertPoint(fromScreen: global)
        let size = pet.frame.width
        // Keep the pointer inside the enlarged character, even at a display edge.
        let inset = size * 0.25
        let x = min(frame.width - inset, max(inset, p.x))
        let y = min(frame.height - inset, max(inset, p.y))
        pet.setFrameOrigin(NSPoint(x: round(x - size / 2), y: round(y - size / 2)))
        if pet.isHidden { pet.isHidden = false }
    }
    func hidePet() { if !pet.isHidden { pet.isHidden = true } }
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp,
            .otherMouseUp,
            .scrollWheel, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .magnify, .rotate, .swipe,
            .gesture, .smartMagnify, .pressure:
            let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            onActivity(point, event.type == .mouseMoved && event.deltaX == 0 && event.deltaY == 0)
        case .keyDown: onActivity(NSEvent.mouseLocation, false)
        case .keyUp: break
        default: super.sendEvent(event)
        }
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Only this small layer moves. No screen images, full-screen repaint loop or cursor warping.
@MainActor private final class GuardMascot: CanvasView {
    private static let clearCursor = NSCursor(
        image: NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            NSColor.clear.setFill()
            rect.fill(using: .copy)
            return true
        }, hotSpot: .zero)
    let art: PetView
    init(art: PetView, side: CGFloat) {
        self.art = art
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        art.frame = bounds.insetBy(dx: side * 0.035, dy: side * 0.035)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() {
        // Scope the clear cursor to the pet. Removing this view restores the normal cursor.
        addCursorRect(bounds, cursor: Self.clearCursor)
    }
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let halo = bounds.insetBy(dx: w * 0.12, dy: w * 0.12)
        box(halo, halo.width / 2, NSColor(0xD2F5E6, 0.89), border: NSColor.white.withAlphaComponent(0.8))
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.translateBy(x: art.frame.minX, y: art.frame.minY)
            art.render(elapsed: 0)
            context.restoreGState()
        }
        let badge = NSRect(x: w * 0.69, y: w * 0.68, width: w * 0.17, height: w * 0.17)
        box(badge, badge.width / 2, NSColor(0x1B483B), border: .white)
        symbol("shield.fill", badge, w * 0.081, NSColor(0xB3F5D4), .semibold)
    }
}
