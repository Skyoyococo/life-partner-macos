import AppKit
import BuddyCore

/// A user-selected region is sampled only on demand by the confirmed phone.
@MainActor final class PhoneRegion: ScreenJob {
    weak var owner: PhoneBridge?
    let source: RegionSource
    var label: String { "手机共享 · " + source.name }
    private var last = Date()
    private var loading = false
    private(set) var paused = false
    var stale: Bool { !paused && -last.timeIntervalSinceNow > 40 }
    init(_ owner: PhoneBridge, source: RegionSource) {
        self.owner = owner
        self.source = source
    }
    func menu() -> NSMenu {
        let m = NSMenu()
        m.addItem(
            CommandItem(paused ? "恢复手机共享" : "暂停手机共享") { [weak self] in
                if self?.paused == true { self?.resume() } else { self?.pause() }
            })
        m.addItem(CommandItem("结束手机共享") { [weak self] in self?.stop() })
        return m
    }
    func frame() async -> Data? {
        guard !loading, !paused, let owner, owner.active, owner.permissions.contains(.region),
            !owner.app.deskGuard.active
        else { return nil }
        loading = true
        defer { loading = false }
        guard let captured = try? await source.snapshot() else {
            pause()
            return nil
        }
        last = Date()
        return await Task.detached {
            guard let scaled = ImageOps.limited(captured, longest: 910) else { return nil as Data? }
            return ImageOps.data(scaled, jpeg: 0.76)
        }.value
    }
    func resume() {
        guard let owner, owner.active, owner.permissions.contains(.region), !owner.app.deskGuard.active else {
            return
        }
        last = Date()
        paused = false
        owner.updateRegion(self, ended: false)
    }
    func pause() {
        paused = true
        owner?.updateRegion(self, ended: false)
    }
    func stop() {
        paused = true
        owner?.updateRegion(self, ended: true)
    }
}

@MainActor enum PhoneControls {
    static func send(_ r: PhoneInstruction) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        switch r.command {
        case .media:
            let map: [String: RemoteAction] = [
                "play": .toggle, "up": .louder, "down": .quieter, "mute": .mute, "previous": .scrollUp,
                "next": .scrollDown,
            ]
            guard let k = r.value, let action = map[k] else { return false }
            return RemoteEvents.send(action)
        case .scroll:
            guard let y = r.y, y.isFinite, abs(y) <= 720 else { return false }
            return abs(y) < 0.5 || RemoteEvents.scroll(Int32(y.rounded()))
        case .move:
            guard let x = r.x, let y = r.y, x.isFinite, y.isFinite, abs(x) <= 460, abs(y) <= 460,
                let location = CGEvent(source: nil)?.location
            else { return false }
            let p = CGPoint(x: location.x + x, y: location.y + y)
            guard
                let e = CGEvent(
                    mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)
            else { return false }
            e.flags = []
            e.post(tap: .cghidEventTap)
            return true
        case .tap:
            let mouse = NSEvent.mouseLocation
            guard NSWorkspace.shared.frontmostApplication != .current,
                NSApp.windows.allSatisfy({ !$0.isVisible || !$0.frame.contains(mouse) }),
                NSScreen.screens.contains(where: { $0.visibleFrame.contains(mouse) }),
                let p = CGEvent(source: nil)?.location,
                let down = CGEvent(
                    mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left),
                let up = CGEvent(
                    mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)
            else { return false }
            for e in [down, up] {
                e.flags = []
                e.setIntegerValueField(.mouseEventClickState, value: 1)
                e.post(tap: .cghidEventTap)
            }
            return true
        default: return false
        }
    }
}
