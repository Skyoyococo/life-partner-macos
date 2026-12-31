import AppKit
import BuddyCore
import Carbon.HIToolbox
@preconcurrency import ScreenCaptureKit
import SwiftUI

struct ReadingPin: Identifiable {
    let id = UUID()
    let window: CGWindowID
    let owner: NSRunningApplication
    let date = Date()
    let point: CGPoint
    let preview: CGImage?
    var text = ""
    var note = ""
}

@MainActor final class ReadingPins: NSObject, ObservableObject {
    unowned let app: AppDelegate
    @Published var pins = [ReadingPin]()
    @Published var info = "指向要记住的那一行，按「标记此行」快捷键。"
    @Published private(set) var busy = false
    private var marker: NSPanel?
    private var job: Task<Void, Never>?
    private var target: ReadingPin?
    private var currentPoint: CGPoint?
    private var showingResumeMarker = false
    private var clearJob: Task<Void, Never>?
    init(_ app: AppDelegate) {
        self.app = app
        super.init()
    }
    private static var screenTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }
    private static func point(_ cocoa: CGPoint) -> CGPoint { CGPoint(x: cocoa.x, y: screenTop - cocoa.y) }
    static func windowBounds(_ id: CGWindowID) -> CGRect? {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
            let props = rows.first, let d = props[kCGWindowBounds as String] as? NSDictionary
        else { return nil }
        return CGRect(dictionaryRepresentation: d)
    }
    private static func topWindow(_ list: [SCWindow], at p: CGPoint) -> SCWindow? {
        let rows =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for row in rows {
            guard let wid = row[kCGWindowNumber as String] as? CGWindowID,
                let w = list.first(where: {
                    $0.windowID == wid && $0.windowLayer == 0 && $0.frame.contains(p)
                        && $0.owningApplication?.processID != getpid()
                })
            else { continue }
            return w
        }
        return nil
    }
    private func status(_ text: String) {
        info = text
        app.pet.handFeedback(text, heading: "蛇尾书签")
    }
    func stop() {
        job?.cancel()
        job = nil
        busy = false
        clearMarker()
    }
    func clearMarker() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        clearJob?.cancel()
        clearJob = nil
        showingResumeMarker = false
        for child in marker?.childWindows ?? [] {
            marker?.removeChildWindow(child)
            child.orderOut(nil)
        }
        marker?.orderOut(nil)
        marker = nil
        target = nil
        currentPoint = nil
    }
    @objc private func activation() {
        guard let marker, let pin = target, let p = currentPoint else { return }
        if !app.deskGuard.active && !app.pet.capturing && NSWorkspace.shared.frontmostApplication == pin.owner,
            let frame = Self.windowBounds(pin.window)
        {
            place(
                marker,
                at: Self.point(CGPoint(x: frame.minX + frame.width * p.x, y: frame.minY + frame.height * p.y)))
        } else {
            marker.orderOut(nil)
        }
    }
    private func place(_ marker: NSPanel, at p: CGPoint) {
        guard
            let area = NSScreen.screens.first(where: { $0.frame.contains(p) })?.visibleFrame
                ?? NSScreen.main?.visibleFrame
        else { return }
        let right = p.x + marker.frame.width <= area.maxX
        (marker.contentView as? TailMark)?.right = right
        marker.setFrameOrigin(
            NSPoint(x: p.x - (right ? 2 : marker.frame.width - 2), y: p.y - marker.frame.height / 2))
        marker.orderFrontRegardless()
    }
    private func pointTo(_ pin: ReadingPin, unit: CGPoint, in frame: CGRect) {
        clearMarker()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activation), name: NSWorkspace.didActivateApplicationNotification,
            object: nil)
        let point = Self.point(
            CGPoint(x: frame.minX + frame.width * unit.x, y: frame.minY + frame.height * unit.y))
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 84, height: 34), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = TailMark(frame: panel.contentRect(forFrameRect: panel.frame))
        marker = panel
        target = pin
        currentPoint = unit
        clearJob = Task { [weak self, weak panel] in
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled, let self, let panel, self.marker === panel { clearMarker() }
        }
        if NSWorkspace.shared.frontmostApplication == pin.owner { place(panel, at: point) }
        if app.pet.settings.enabled {
            let direction: CGFloat = point.x + 230 < (panel.screen?.visibleFrame.maxX ?? point.x) ? 1 : -1
            app.pet.summon(at: CGPoint(x: point.x + direction * 70, y: point.y))
            app.pet.view?.react("point")
        }
    }
    func mark(at cocoa: CGPoint = NSEvent.mouseLocation, expected: pid_t? = nil) {
        guard app.modules.allows(.pocket), !busy, !app.deskGuard.active, !app.pet.capturing else { return }
        if IsSecureEventInputEnabled() {
            status("安全输入期间不能标记。")
            return
        }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            status("请允许 Life Partner 录屏后重试。")
            return
        }
        let p = Self.point(cocoa)
        busy = true
        job = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { busy = false } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                guard let w = Self.topWindow(content.windows, at: p), let pid = w.owningApplication?.processID,
                    let owner = NSRunningApplication(processIdentifier: pid),
                    expected == nil || expected == pid && owner == NSWorkspace.shared.frontmostApplication
                else {
                    status("请把鼠标放在要记录的应用正文上。")
                    return
                }
                guard !IsSecureEventInputEnabled() else { return }
                let local = CGPoint(x: p.x - w.frame.minX, y: p.y - w.frame.minY)
                let (pin, point) = try await Self.capture(w, owner: owner, local: local)
                try Task.checkCancellation()
                guard !IsSecureEventInputEnabled() else { return }
                pins.insert(pin, at: 0)
                if pins.count > 20 { pins.removeLast() }
                pointTo(pin, unit: pin.point, in: w.frame)
                status("记住了，在书签列表可补充备注。")
                if let text = await Self.read(pin, at: point), !Task.isCancelled,
                    let i = pins.firstIndex(where: { $0.id == pin.id })
                {
                    pins[i].text = text
                }
            } catch { if !Task.isCancelled { status("无法截取这一行，请检查录屏权限。") } }
        }
    }
    /// Only the small strip survives this call. Do not retain the backing window buffer.
    static func capture(_ w: SCWindow, owner: NSRunningApplication, local: CGPoint) async throws -> (
        ReadingPin, CGPoint
    ) {
        let bounds = CGRect(origin: .zero, size: w.frame.size)
        guard !bounds.isEmpty, bounds.contains(local) else { throw CocoaError(.fileReadCorruptFile) }
        let area = CGRect(x: local.x - 290, y: local.y - 45, width: 580, height: 90).intersection(bounds)
        let src = RegionSource(filter: SCContentFilter(desktopIndependentWindow: w), area: area, window: w)
        let strip = try await src.snapshot(fullResolution: true)
        try Task.checkCancellation()
        guard let copy = thumbnail(strip) else { throw CocoaError(.fileReadCorruptFile) }
        let unit = CGPoint(x: local.x / bounds.width, y: local.y / bounds.height)
        let pin = ReadingPin(window: w.windowID, owner: owner, point: unit, preview: copy)
        return (pin, CGPoint(x: (local.x - area.minX) / area.width, y: 1 - (local.y - area.minY) / area.height))
    }
    static func read(_ pin: ReadingPin, at point: CGPoint) async -> String? {
        guard let image = pin.preview, let result = try? await ShotScanner.shared.read(.text, image: image) else {
            return nil
        }
        func distance(_ box: CGRect) -> Double {
            let dx = max(0, box.minX - point.x, point.x - box.maxX)
            let dy = abs(box.midY - point.y)
            return hypot(dx * Double(image.width), dy * Double(image.height))
        }
        guard
            let i = result.lineBoxes.indices.min(by: {
                distance(result.lineBoxes[$0]) < distance(result.lineBoxes[$1])
            }),
            result.lines.indices.contains(i)
        else { return nil }
        return result.lines[i]
    }
    static func relocated(_ pin: ReadingPin, in w: SCWindow) async -> CGPoint? {
        guard !pin.text.isEmpty, w.windowID == pin.window,
            w.owningApplication?.processID == pin.owner.processIdentifier
        else { return nil }
        let source = RegionSource(
            filter: SCContentFilter(desktopIndependentWindow: w), area: CGRect(origin: .zero, size: w.frame.size),
            window: w)
        guard let image = try? await source.snapshot(),
            let read = try? await ShotScanner.shared.read(.text, image: image),
            let i = ReadingLine.index(pin.text, in: read.lines), read.lineBoxes.indices.contains(i)
        else { return nil }
        let box = read.lineBoxes[i]
        return CGPoint(x: box.midX, y: 1 - box.midY)
    }
    static func thumbnail(_ image: CGImage) -> CGImage? {
        // A crop can otherwise retain the entire window buffer.
        guard
            let c = CGContext(
                data: nil, width: min(image.width, 1160), height: min(image.height, 180), bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        return c.makeImage()
    }

    private func raise(_ pin: ReadingPin, frame: CGRect) {
        guard AXIsProcessTrusted() else { return }
        let appRef = AXUIElementCreateApplication(pin.owner.processIdentifier)
        AXUIElementSetMessagingTimeout(appRef, 0.18)
        func get(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var raw: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, key as CFString, &raw) == .success ? raw : nil
        }
        guard let list = get(appRef, kAXWindowsAttribute) as? [AXUIElement] else { return }
        for window in list.prefix(32) {
            var origin = CGPoint.zero
            var size = CGSize.zero
            guard let p = get(window, kAXPositionAttribute), let s = get(window, kAXSizeAttribute),
                CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
                AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size),
                abs(origin.x - frame.minX) < 3, abs(origin.y - frame.minY) < 3, abs(size.width - frame.width) < 3,
                abs(size.height - frame.height) < 3
            else { continue }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            break
        }
    }
    func clearResumeMarker() {
        if showingResumeMarker { clearMarker() }
    }
    func returnToWindow(_ owner: NSRunningApplication, id: CGWindowID, unit: CGPoint?) {
        guard !owner.isTerminated, !app.deskGuard.active, !app.pet.capturing, let frame = Self.windowBounds(id)
        else { return }
        let pin = ReadingPin(window: id, owner: owner, point: unit ?? CGPoint(x: 0.5, y: 0.5), preview: nil)
        raise(pin, frame: frame)
        if unit != nil {
            pointTo(pin, unit: pin.point, in: frame)
            showingResumeMarker = true
        }
    }
    func jump(_ pin: ReadingPin) {
        guard !busy, !app.deskGuard.active, !app.pet.capturing else { return }
        guard !pin.owner.isTerminated, let frame = Self.windowBounds(pin.window) else {
            status("原来的页面已关闭，这里还留着片段。")
            return
        }
        clearMarker()
        busy = true
        app.workbench.windows.close("pins")
        NSApp.yieldActivation(to: pin.owner)
        pin.owner.activate()
        raise(pin, frame: frame)
        job = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { busy = false } }
            try? await Task.sleep(for: .milliseconds(330))
            guard !Task.isCancelled else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                guard
                    let w = content.windows.first(where: {
                        $0.windowID == pin.window && $0.owningApplication?.processID == pin.owner.processIdentifier
                    })
                else {
                    status("请先展开原来的页面。书签仍在列表里。")
                    return
                }
                guard !IsSecureEventInputEnabled() else {
                    status("请先退出安全输入，再返回书签。")
                    return
                }
                let relocation = await Self.relocated(pin, in: w)
                let found = relocation != nil
                let unit = relocation ?? pin.point
                try Task.checkCancellation()
                guard !app.deskGuard.active, !IsSecureEventInputEnabled(),
                    let fresh = Self.windowBounds(pin.window),
                    NSWorkspace.shared.frontmostApplication == pin.owner
                else { return }
                let global = CGPoint(x: fresh.minX + fresh.width * unit.x, y: fresh.minY + fresh.height * unit.y)
                guard Self.topWindow(content.windows, at: global)?.windowID == pin.window else {
                    status("请先将原来的页面移到最前。")
                    return
                }
                pointTo(pin, unit: unit, in: fresh)
                if !found { showFragment(pin, at: Self.point(global)) }
                status((found ? "找到这一行了" : "未找到唯一匹配，指向原坐标") + (pin.note.isEmpty ? "" : " · " + pin.note))
            } catch { if !Task.isCancelled { status("请检查录屏权限，或打开书签查看片段。") } }
        }
    }
    private func showFragment(_ pin: ReadingPin, at p: CGPoint) {
        guard let marker, let preview = pin.preview else { return }
        guard let area = marker.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 364, height: 92),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.level = marker.level
        panel.contentView = NSHostingView(
            rootView: VStack(alignment: .leading, spacing: 5) {
                Text("上次的片段 · 当前指向原坐标").font(.caption.bold()).foregroundStyle(Color.lpGreen)
                Image(decorative: preview, scale: 2).resizable().scaledToFit().frame(width: 344, height: 54)
            }.padding(8).background(Color.lpPaper, in: RoundedRectangle(cornerRadius: 12)))
        panel.setFrameOrigin(
            CGPoint(
                x: min(area.maxX - 364, max(area.minX, p.x - 182)), y: p.y - 126 > area.minY ? p.y - 126 : p.y + 34
            ))
        marker.addChildWindow(panel, ordered: .above)
        panel.orderFrontRegardless()
    }
    func remove(_ pin: ReadingPin) {
        if target?.id == pin.id { clearMarker() }
        pins.removeAll { $0.id == pin.id }
    }
    func afterDelay() {
        guard !busy else { return }
        app.workbench.windows.close("pins")
        status("2 秒后标记鼠标下的这一行")
        busy = true
        job = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            busy = false
            mark()
        }
    }
}

final class TailMark: CanvasView {
    var right = true { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.saveGState()
        if !right {
            c.translateBy(x: bounds.width, y: 0)
            c.scaleBy(x: -1, y: 1)
        }
        c.setShadow(
            offset: CGSize(width: 0, height: -1), blur: 2, color: NSColor.black.withAlphaComponent(0.26).cgColor)
        let curl = NSBezierPath()
        curl.move(to: NSPoint(x: 5, y: 17))
        curl.curve(
            to: NSPoint(x: 45, y: 15), controlPoint1: NSPoint(x: 22, y: 16), controlPoint2: NSPoint(x: 31, y: 2))
        curl.curve(
            to: NSPoint(x: 71, y: 6), controlPoint1: NSPoint(x: 64, y: 29), controlPoint2: NSPoint(x: 60, y: 2))
        curl.curve(
            to: NSPoint(x: 43, y: 23), controlPoint1: NSPoint(x: 92, y: 14), controlPoint2: NSPoint(x: 66, y: 42))
        curl.curve(
            to: NSPoint(x: 5, y: 17), controlPoint1: NSPoint(x: 32, y: 15), controlPoint2: NSPoint(x: 18, y: 21))
        NSColor(0x74D79D).setFill()
        curl.fill()
        NSColor(0x174831).setStroke()
        curl.lineWidth = 2
        curl.stroke()
        let tip = NSBezierPath(ovalIn: NSRect(x: 1, y: 13, width: 8, height: 8))
        NSColor(0xFFDB6B).setFill()
        tip.fill()
        tip.lineWidth = 1.6
        tip.stroke()
        c.restoreGState()
    }
}

struct ReadingShelf: View {
    @ObservedObject var book: ReadingPins
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                DeskTitle("蛇尾书签", "bookmark.fill", "仅本次运行 · 最多 20 条 · 不写入磁盘")
                Button("2 秒后标记") { book.afterDelay() }.disabled(book.busy)
            }
            HStack {
                if book.busy { ProgressView().controlSize(.small) }
                Text(book.info).foregroundStyle(Color.lpMuted).lineLimit(2)
                Spacer()
            }.font(.callout)
            if book.pins.isEmpty {
                ContentUnavailableView(
                    "还没放下书签", systemImage: "bookmark", description: Text("用「标记此行」快捷键记住位置，或点右上角后把鼠标移到正文。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(book.pins) { pin in
                            VStack(alignment: .leading, spacing: 9) {
                                HStack {
                                    Text(pin.owner.localizedName ?? "书签").bold()
                                    Text(pin.date, style: .time).foregroundStyle(Color.lpMuted)
                                    Spacer()
                                    Button("回到这里") { book.jump(pin) }.disabled(book.busy)
                                    Button(action: { book.remove(pin) }) { Image(systemName: "trash") }
                                        .buttonStyle(.plain).help("删除片段")
                                }
                                if let image = pin.preview {
                                    Image(decorative: image, scale: 2).resizable().scaledToFit().frame(
                                        maxWidth: .infinity, maxHeight: 80
                                    ).clipShape(RoundedRectangle(cornerRadius: 7))
                                }
                                if !pin.text.isEmpty {
                                    Text(pin.text).lineLimit(2).textSelection(.enabled).font(.callout)
                                }
                                TextField(
                                    "加一句备注",
                                    text: Binding(
                                        get: { book.pins.first { $0.id == pin.id }?.note ?? "" },
                                        set: { s in
                                            if let i = book.pins.firstIndex(where: { $0.id == pin.id }) {
                                                book.pins[i].note = String(s.prefix(180))
                                            }
                                        })
                                ).textFieldStyle(.roundedBorder)
                            }.sheetCard()
                        }
                    }.padding(1)
                }
            }
            HStack {
                Button("收起蛇尾") { book.clearMarker() }
                Spacer()
                Text("只查找原页面当前可见的文字").font(.caption).foregroundStyle(Color.lpMuted)
            }
        }.padding(16)
    }
}
