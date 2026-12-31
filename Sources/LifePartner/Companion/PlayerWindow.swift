import AppKit
import BuddyCore
import Carbon.HIToolbox

/// A foreground session is bound to both the original process and its AX
/// window. A screen region must belong to the very same visible window.
@MainActor struct PlayerWindow {
    let process: NSRunningApplication
    let window: AXUIElement
    let web: Bool
    let sourceID: CGWindowID?
    private let ax: AXUIElement
    init?(_ app: NSRunningApplication, sourceID: CGWindowID? = nil) {
        let deck = RemoteDeck.showing(app.bundleIdentifier)
        guard [.browser, .movie, .music].contains(deck), AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
            app.processIdentifier != getpid(), !app.isTerminated
        else { return nil }
        process = app
        web = deck == .browser
        self.sourceID = sourceID
        ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.11)
        guard let element = TargetInput.element(ax, kAXFocusedWindowAttribute) else { return nil }
        window = element
        guard windowExists else { return nil }
    }
    private var windowExists: Bool {
        guard !process.isTerminated, let current = TargetInput.element(ax, kAXFocusedWindowAttribute),
            CFEqual(current, window),
            TargetInput.attribute(current, kAXMinimizedAttribute) as? Bool != true
        else { return false }
        guard let sourceID else { return true }
        guard
            let data = (CGWindowListCopyWindowInfo([.optionIncludingWindow], sourceID) as? [[String: Any]])?.first,
            data[kCGWindowOwnerPID as String] as? pid_t == process.processIdentifier,
            data[kCGWindowIsOnscreen as String] as? Bool == true,
            let raw = data[kCGWindowBounds as String] as? NSDictionary,
            let frame = CGRect(dictionaryRepresentation: raw),
            let axFrame = DeskWindows.frameOfElement(window)
        else { return false }
        return frame.insetBy(dx: -2, dy: -2).contains(axFrame) && axFrame.insetBy(dx: -2, dy: -2).contains(frame)
    }
    var current: Bool {
        guard NSWorkspace.shared.frontmostApplication == process, AXIsProcessTrusted(),
            !IsSecureEventInputEnabled(), windowExists,
            let focus = TargetInput.focused(process), !TargetInput.protected(focus)
        else { return false }
        return true
    }
    func pause() -> Bool {
        current && ForegroundPlayer.pause(process, boundTo: window)
    }
}

/// Retain only a small set of verified AX buttons. The selection coordinate
/// is discarded, and arbitrary labels never cross the network.
@MainActor struct PinnedControl: Identifiable {
    let id = UUID()
    let owner: PlayerWindow
    let button: AXUIElement
    let label: MediaButton
    static func control(at point: CGPoint) -> (NSRunningApplication, AXUIElement)? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return nil }
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.12)
        var object: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(point.x), Float(point.y), &object) == .success,
            let object
        else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(object, &pid) == .success, pid > 1, pid != getpid(),
            let app = NSRunningApplication(processIdentifier: pid),
            [.browser, .movie, .music].contains(RemoteDeck.showing(app.bundleIdentifier))
        else { return nil }
        var item = object
        for _ in 0..<5 {
            AXUIElementSetMessagingTimeout(item, 0.09)
            if TargetInput.protected(item) { return nil }
            if TargetInput.attribute(item, kAXRoleAttribute) as? String == kAXButtonRole { return (app, item) }
            guard let parent = TargetInput.element(item, kAXParentAttribute) else { break }
            item = parent
        }
        return nil
    }
    static func identify(_ item: AXUIElement, in owner: PlayerWindow) -> MediaButton? {
        guard let win = TargetInput.element(item, kAXWindowAttribute), CFEqual(win, owner.window),
            TargetInput.attribute(item, kAXEnabledAttribute) as? Bool != false, !TargetInput.protected(item)
        else { return nil }
        var actions: CFArray?
        guard AXUIElementCopyActionNames(item, &actions) == .success,
            (actions as? [String])?.contains(kAXPressAction) == true
        else { return nil }
        let candidates = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap {
            TargetInput.attribute(item, $0) as? String
        }.compactMap { MediaButton(label: $0, web: owner.web) }
        guard Set(candidates).count == 1 else { return nil }
        return candidates.first
    }
    init?(at point: CGPoint) {
        guard let (app, item) = Self.control(at: point), let owner = PlayerWindow(app),
            let label = Self.identify(item, in: owner), let frame = DeskWindows.frameOfElement(item),
            frame.contains(point),
            frame.width <= 540, frame.height <= 220
        else { return nil }
        self.owner = owner
        button = item
        self.label = label
    }
    func press() -> Bool {
        guard owner.current, Self.identify(button, in: owner) == label,
            let frame = DeskWindows.frameOfElement(button),
            let (app, item) = Self.control(at: CGPoint(x: frame.midX, y: frame.midY)), app == owner.process,
            CFEqual(item, button), owner.current
        else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }
}
