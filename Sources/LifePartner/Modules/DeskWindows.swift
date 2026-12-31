import AppKit
import BuddyCore
import CryptoKit

struct DeskProcess: Sendable {
    let pid: pid_t
    let app: String
    let label: String
    let bounds: [CGRect]

    @MainActor static func visible(only: Set<String>? = nil) -> [DeskProcess] {
        let list =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var map = [pid_t: [CGRect]]()
        var ordered = [pid_t]()
        for row in list {
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                row[kCGWindowLayer as String] as? Int == 0,
                let raw = row[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: raw), frame.width >= 120, frame.height >= 60
            else { continue }
            if map[pid] == nil { ordered.append(pid) }
            map[pid, default: []].append(frame)
        }
        return ordered.prefix(48).compactMap { pid in
            guard let target = NSRunningApplication(processIdentifier: pid), target.activationPolicy == .regular,
                let id = target.bundleIdentifier, only?.contains(id) != false
            else { return nil }
            return DeskProcess(pid: pid, app: id, label: target.localizedName ?? id, bounds: map[pid] ?? [])
        }
    }
}

actor DeskWindows {
    // Only the serial AX service dereferences these immutable handles. They never go to disk.
    struct Target: @unchecked Sendable {
        fileprivate let app: DeskProcess
        fileprivate let window: AXUIElement
        fileprivate let frame: CGRect
    }
    private var originals: [(primary: Target, companion: Target?)] = []
    func clearMagic() { originals.removeAll() }

    struct Report: Sendable {
        var changed = 0
        var previous = [DeskSlot]()
    }
    private struct Item {
        let window: AXUIElement
        let tag: String
        let frame: CGRect
    }
    private func comparable(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.midX - rhs.midX) < 6 && abs(lhs.midY - rhs.midY) < 6 && abs(lhs.width - rhs.width) < 8
            && abs(lhs.height - rhs.height) < 8
    }
    private func windows(_ process: DeskProcess) -> [Item] {
        let element = AXUIElementCreateApplication(process.pid)
        AXUIElementSetMessagingTimeout(element, 0.09)
        guard let list = TargetInput.attribute(element, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        var result = [Item]()
        for window in list.prefix(40) {
            if Task.isCancelled { break }
            guard let frame = eligibleFrame(window), process.bounds.contains(where: { comparable($0, frame) })
            else { continue }
            let title = (TargetInput.attribute(window, kAXTitleAttribute) as? String) ?? ""
            let tag = title.isEmpty ? "" : Data(SHA256.hash(data: Data(title.utf8))).base64EncodedString()
            result.append(Item(window: window, tag: tag, frame: frame))
        }
        return result
    }
    func collect(_ apps: [DeskProcess], screens: [DeskScreen]) -> [DeskSlot] {
        var result = [DeskSlot]()
        let limit = ContinuousClock.now + .seconds(4)
        for app in apps where !Task.isCancelled && result.count < 48 && ContinuousClock.now < limit {
            for item in windows(app) {
                if let entry = DeskSlot(
                    app: app.app, label: app.label, tag: item.tag, frame: item.frame, screens: screens)
                {
                    result.append(entry)
                }
            }
        }
        return Array(result.prefix(48))
    }
    func restore(_ preset: [DeskSlot], in apps: [DeskProcess], screens: [DeskScreen]) -> Report {
        let limit = ContinuousClock.now + .seconds(6)
        var report = Report()
        for app in apps where !Task.isCancelled && ContinuousClock.now < limit {
            let targets = preset.filter { $0.app == app.app }
            guard !targets.isEmpty, apps.filter({ $0.app == app.app }).count == 1 else { continue }
            let current = windows(app)
            for slot in targets where !Task.isCancelled && ContinuousClock.now < limit {
                guard let n = slot.matchIndex(in: current.map(\.tag), single: targets.count == 1),
                    targets.filter({ $0.tag == slot.tag }).count == 1,
                    let frame = slot.frame(in: screens),
                    let before = DeskSlot(
                        app: app.app, label: app.label, tag: current[n].tag, frame: current[n].frame,
                        screens: screens)
                else { continue }
                if setFrame(frame, on: current[n].window) {
                    report.previous.append(before)
                    report.changed += 1
                }
            }
        }
        return report
    }
}

/// Fixed JSON files in the app's private support directory. No open file handles between uses.
/// A nil root is used only in disposable smoke tests.
@MainActor final class LocalShelf<Row: Codable> {
    let url: URL?
    private var demo = [Row]()
    init(_ root: URL?, _ name: String) { url = root?.appendingPathComponent(name) }
    func read() throws -> [Row] {
        guard let url else { return demo }
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true, (attrs.fileSize ?? 0) <= 4_194_304 else {
            throw CocoaError(.fileReadTooLarge)
        }
        return try JSONDecoder().decode([Row].self, from: Data(contentsOf: url))
    }
    func write(_ rows: [Row]) throws {
        guard let url else {
            demo = rows
            return
        }
        let data = try JSONEncoder().encode(rows)
        guard data.count <= 4_194_304 else { throw CocoaError(.fileWriteOutOfSpace) }
        try Self.atomic(data, url)
    }
    static func atomic(_ data: Data, _ file: URL) throws {
        let fm = FileManager.default
        let dir = file.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

extension DeskWindows {
    nonisolated static func frameOfElement(_ window: AXUIElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(window, 0.09)
        guard let raw = TargetInput.attribute(window, kAXPositionAttribute),
            CFGetTypeID(raw) == AXValueGetTypeID(),
            let ext = TargetInput.attribute(window, kAXSizeAttribute), CFGetTypeID(ext) == AXValueGetTypeID()
        else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(raw as! AXValue, .cgPoint, &position),
            AXValueGetValue(ext as! AXValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: position, size: size)
    }
    private func eligibleFrame(_ window: AXUIElement) -> CGRect? {
        guard let frame = Self.frameOfElement(window),
            (TargetInput.attribute(window, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole,
            (TargetInput.attribute(window, "AXFullScreen") as? Bool) != true,
            (TargetInput.attribute(window, kAXMinimizedAttribute) as? Bool) != true
        else { return nil }
        return frame
    }

    private func setFrame(_ frame: CGRect, on window: AXUIElement) -> Bool {
        #if DEBUG
            // Only the AX smoke fixture targets our own process. AppKit resolves
            // those AX writes directly on the caller, so use the window's thread.
            var pid: pid_t = 0
            if AXUIElementGetPid(window, &pid) == .success, pid == getpid(), !Thread.isMainThread {
                let local = LocalFixture(window: window)
                return DispatchQueue.main.sync { Self.writeFrame(frame, on: local.window) }
            }
        #endif
        return Self.writeFrame(frame, on: window)
    }

    #if DEBUG
        private struct LocalFixture: @unchecked Sendable { let window: AXUIElement }
    #endif

    private nonisolated static func writeFrame(_ frame: CGRect, on window: AXUIElement) -> Bool {
        var p = frame.origin
        var s = frame.size
        guard let point = AXValueCreate(.cgPoint, &p), let size = AXValueCreate(.cgSize, &s) else { return false }
        let move = kAXPositionAttribute as CFString
        let resize = kAXSizeAttribute as CFString
        let a = AXUIElementSetAttributeValue(window, move, point)
        let b = AXUIElementSetAttributeValue(window, resize, size)
        if a == .success { _ = AXUIElementSetAttributeValue(window, move, point) }
        return a == .success || b == .success
    }

    /// Pin the exact AX window at wheel-open, even when several windows share the same title.
    func focused(_ process: DeskProcess) -> Target? {
        guard !Task.isCancelled else { return nil }
        let root = AXUIElementCreateApplication(process.pid)
        AXUIElementSetMessagingTimeout(root, 0.10)
        guard
            let window = TargetInput.element(root, kAXFocusedWindowAttribute)
                ?? TargetInput.element(root, kAXMainWindowAttribute),
            let frame = eligibleFrame(window), process.bounds.contains(where: { comparable($0, frame) })
        else { return nil }
        return Target(app: process, window: window, frame: frame)
    }
    private func canPlace(_ t: Target, _ frame: CGRect) -> Bool {
        var allow = DarwinBoolean(false)
        for attr in [kAXPositionAttribute, kAXSizeAttribute] {
            if attr == kAXSizeAttribute && t.frame.size == frame.size { continue }
            guard AXUIElementIsAttributeSettable(t.window, attr as CFString, &allow) == .success, allow.boolValue
            else { return false }
        }
        return true
    }

    private func sizeMatches(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.origin.x - b.origin.x) <= 2 && abs(a.origin.y - b.origin.y) <= 2 && abs(a.width - b.width) <= 2
            && abs(a.height - b.height) <= 2
    }

    // Some apps acknowledge an AX write before their next layout pass. Do not treat that as a
    // size constraint immediately. Stay on the serial AX worker so other placements cannot interleave.
    private func placed(_ window: AXUIElement, at frame: CGRect) -> Bool {
        for delay: useconds_t in [0, 20_000, 45_000] {
            if Task.isCancelled { return false }
            if delay > 0 { usleep(delay) }
            guard let live = eligibleFrame(window) else { return false }
            if sizeMatches(live, frame) { return !Task.isCancelled }
        }
        return false
    }

    /// Validate the whole operation before moving either window. If a minimum size wins, undo both.
    func position(
        _ action: MagicPlacement, target: Target, screens: [DeskScreen], visible: [DeskProcess],
        layout: MagicLayout
    ) -> String? {
        guard let current = visible.first(where: { $0.pid == target.app.pid }),
            let live = focused(current), CFEqual(live.window, target.window), comparable(live.frame, target.frame),
            let screen = DeskScreen.containing(live.frame, among: screens), screen.bounds.intersects(live.frame),
            !Task.isCancelled
        else { return "窗口已切换，请重新展开轮盘。" }
        let prior = originals.last(where: { CFEqual($0.primary.window, live.window) })
        var updates = [(Target, CGRect)]()
        if action == .restore {
            guard let prior else { return "这个窗口还没有可还原的位置。" }
            for saved in [prior.primary, prior.companion].compactMap({ $0 }) {
                guard let item = visible.first(where: { $0.pid == saved.app.pid }),
                    let frame = eligibleFrame(saved.window), item.bounds.contains(where: { comparable($0, frame) })
                else {
                    if CFEqual(saved.window, live.window) { return "原窗口已关闭或被隐藏。" }
                    continue
                }
                let old = saved.frame
                let destination: CGRect
                if screens.contains(where: {
                    $0.bounds.intersection(old).width >= 100
                        && $0.bounds.contains(CGPoint(x: old.midX, y: old.minY + 12))
                }) {
                    destination = old
                } else {
                    let area = screen.bounds
                    destination = CGRect(
                        origin: area.origin,
                        size: CGSize(width: min(old.width, area.width), height: min(old.height, area.height)))
                }
                updates.append((Target(app: item, window: saved.window, frame: frame), destination))
            }
        } else {
            guard let frame = action.frame(in: screen.bounds, original: live.frame, gap: layout.gap) else {
                return "可用屏幕区域过小。"
            }
            updates.append((live, frame))
            if action == .pair {
                let list = visible.filter { $0.app == layout.partner && $0.pid != current.pid }
                guard !layout.partner.isEmpty, list.count == 1, let other = focused(list[0]),
                    let f = MagicPlacement.narrowRight.frame(
                        in: screen.bounds, original: other.frame, gap: layout.gap)
                else { return "请选定搭档，并让两个应用的窗口都可见。" }
                updates.append((other, f))
            }
        }
        guard !updates.isEmpty, updates.allSatisfy({ canPlace($0.0, $0.1) }) else { return "窗口不允许移动或缩放。" }
        for (i, pair) in updates.enumerated() {
            guard !Task.isCancelled, setFrame(pair.1, on: pair.0.window), placed(pair.0.window, at: pair.1) else {
                for (t, _) in updates.prefix(i + 1) { _ = setFrame(t.frame, on: t.window) }
                return "应用限制了窗口尺寸，已尝试还原。"
            }
        }
        originals.removeAll { record in
            updates.contains { item in
                CFEqual(record.primary.window, item.0.window)
                    || record.companion.map { CFEqual($0.window, item.0.window) } == true
            }
        }
        if action != .restore {
            let companion = updates.count == 2 ? updates[1].0 : nil
            let previousCompanion = prior?.companion
            let same =
                companion.map { second in previousCompanion.map { CFEqual($0.window, second.window) } ?? false }
                ?? false
            originals.append((prior?.primary ?? live, same ? previousCompanion : companion))
            if originals.count > 8 { originals.removeFirst() }
        }
        return nil
    }
}
