import AppKit
import BuddyCore
@preconcurrency import ScreenCaptureKit

enum RegionTool: String {
    case watch = "帮我盯着"
    case live = "动态贴图"
    case subtitle = "双语字幕"
    case scroll = "滚动长截图"
    case gif = "录制 GIF"
    case ruler = "屏幕尺子"
    case sharing = "手机共享选区"
}

@MainActor protocol ScreenJob: AnyObject {
    var label: String { get }
    var paused: Bool { get }
    var passing: Bool { get }
    func restoreInteraction()
    func menu() -> NSMenu
    func pause()
    func stop()
}
extension ScreenJob {
    var passing: Bool { false }
    func restoreInteraction() {}
}

@MainActor final class CommandItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, checked: Bool = false, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
        if checked { state = .on }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { run() }
}

@MainActor final class LiveCenter: NSObject {
    private(set) var sessions = [LiveSession]()
    private var status: NSStatusItem?
    private(set) var extras = [any ScreenJob]()
    var presentExtra: (RegionTool, RegionSource) -> Bool = { _, _ in false }
    var count: Int { sessions.count + extras.count }
    func addJob(_ job: any ScreenJob) {
        extras.append(job)
        updateStatus()
    }
    func removeJob(_ job: any ScreenJob) {
        extras.removeAll { $0 === job }
        updateStatus()
    }
    var alert: (String, CGImage?) -> Void = { _, _ in }
    var prepared: (LiveSession) -> Void = { _ in }
    var workflows: () -> [(String, String)] = { [] }
    var allowed: (RegionTool) -> Bool = { _ in true }
    var start: (RegionTool) -> Void = { _ in }
    var group: ToolGroup {
        ToolGroup(
            scope: .screen, title: "屏幕助手",
            items: [
                Tool(id: "watch", title: "帮我盯着", symbol: "eye", help: "框选区域，监测画面或文字变化") { [weak self] in
                    self?.start(.watch)
                },
                Tool(id: "live", title: "动态贴图", symbol: "rectangle.on.rectangle", help: "悬浮显示选区 · 实时画面") {
                    [weak self] in self?.start(.live)
                },
            ], menu: { [weak self] in self?.menu() ?? NSMenu() },
            menuTitle: { [weak self] in "管理任务（\(self?.count ?? 0)）" })
    }

    func begin(_ tool: RegionTool, source: RegionSource, editor: ShotPanel?, preset: WatchSettings? = nil) {
        guard allowed(tool) else {
            explain("模块已停用", "请在模块管理中重新开启相关屏幕功能。")
            return
        }
        if !source.followsWindow {
            let prompt = NSAlert()
            prompt.messageText = "跟踪固定屏幕区域？"
            prompt.informativeText = "选区不在单个可跟踪的窗口内。切换应用后，选区里的其他内容也会被读取。请注意隐私，或取消并重新框选一个窗口内的区域。"
            prompt.addButton(withTitle: "继续")
            prompt.addButton(withTitle: "取消")
            NSApp.activate()
            guard prompt.runModal() == .alertFirstButtonReturn else { return }
        }
        if tool != .watch && tool != .live {
            _ = presentExtra(tool, source)
            return
        }
        var watch: WatchSettings?
        if tool == .watch {
            let form = WatchForm()
            if let preset { form.restore(preset) }
            guard let settings = form.request(source: source.name, workflows: workflows()) else { return }
            watch = settings
        }
        let session = LiveSession(source: source, settings: watch)
        add(session)
        if let editor, editor.canvas.marks.isEmpty { editor.close() }
    }
    func add(_ session: LiveSession) {
        session.end = { [weak self, weak session] in
            self?.sessions.removeAll { $0 === session }
            self?.updateStatus()
        }
        session.report = { [weak self] msg, image in self?.alert(msg, image) }
        prepared(session)
        sessions.append(session)
        updateStatus()
        session.run()
    }
    private func updateStatus() {
        if count == 0 {
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            if let status { NSStatusBar.system.removeStatusItem(status) }
            status = nil
            return
        }
        if status == nil {
            for name in [
                NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                NSWorkspace.sessionDidResignActiveNotification,
            ] {
                NSWorkspace.shared.notificationCenter.addObserver(
                    self, selector: #selector(pauseAll), name: name, object: nil)
            }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "eye", accessibilityDescription: "管理屏幕助手")
            item.button?.target = self
            item.button?.action = #selector(popup)
            status = item
        }
        status?.button?.toolTip = "屏幕助手 · \(count) 个任务 · 点击管理或关闭穿透"
    }
    @objc private func popup() {
        guard let button = status?.button else { return }
        menu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
    }
    func menu() -> NSMenu {
        let menu = NSMenu()
        if count == 0 {
            menu.addItem(withTitle: "当前没有监测或动态贴图", action: nil, keyEquivalent: "")
        } else {
            for (i, session) in sessions.enumerated() {
                let title = "\(i+1) · " + session.label + (session.paused ? "（已暂停）" : "")
                let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                item.submenu = session.menu()
            }
            for (i, extra) in extras.enumerated() {
                let title = "\(i+1+sessions.count) · " + extra.label + (extra.paused ? "（已暂停）" : "")
                menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = extra.menu()
            }
            menu.addItem(.separator())
            if sessions.contains(where: { $0.panel?.ignoresMouseEvents == true })
                || extras.contains(where: { $0.passing })
            {
                menu.addItem(
                    CommandItem("关闭全部点击穿透") { [weak self] in
                        for session in self?.sessions ?? [] { session.panel?.passThrough(false) }
                        for extra in self?.extras ?? [] { extra.restoreInteraction() }
                    })
            }
            menu.addItem(CommandItem("全部暂停") { [weak self] in self?.pauseAll() })
            menu.addItem(CommandItem("全部停止") { [weak self] in self?.stopAll() })
        }
        return menu
    }
    var willPauseAll: () -> Void = {}
    @objc func pauseAll() {
        willPauseAll()
        for session in sessions { session.pause() }
        for extra in extras { extra.pause() }
    }
    func stopAll() {
        for session in sessions { session.stop() }
        for extra in extras { extra.stop() }
    }
}

@MainActor final class LiveSession {
    let id = UUID()
    let source: RegionSource
    let settings: WatchSettings?
    var state: (Bool) -> Void = { _ in }
    var merged: () -> Bool = { false }
    var onEnd: (Bool, CGImage?) -> Void = { _, _ in }
    var showWaiting: () -> Void = {}
    private var detector: WatchDetector?
    private var work: Task<Void, Never>?
    private(set) var panel: LivePanel?
    private(set) var paused = true
    private var fps = 12
    private var stopped = false
    var end: () -> Void = {}
    var report: (String, CGImage?) -> Void = { _, _ in }
    var label: String {
        (settings == nil ? "动态贴图" : "监测") + " · " + source.name
    }
    init(source: RegionSource, settings: WatchSettings?) {
        self.source = source
        self.settings = settings
        if let settings {
            detector = WatchDetector(settings.rule)
        } else {
            let display = LivePanel(size: source.size, title: source.name)
            display.onPause = { [weak self] in self?.toggle() }
            display.onMenu = { [weak self] in self?.menu() ?? NSMenu() }
            display.onClose = { [weak self] in
                self?.panel = nil
                self?.stop()
            }
            panel = display
        }
    }

    func run() {
        guard !stopped else { return }
        work?.cancel()
        paused = false
        state(true)
        panel?.paused = false
        panel?.orderFrontRegardless()
        let speed = fps
        work = Task { [weak self, source, settings] in
            do {
                if let settings {
                    var previousPixels = [UInt8]()
                    var previousText = ""
                    while !Task.isCancelled {
                        let frame = try await source.snapshot()
                        try Task.checkCancellation()
                        let pixels = Self.sample(frame)
                        guard !pixels.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                        let matched: Bool
                        switch settings.rule {
                        case .change: matched = self?.detector?.changed(pixels) == true
                        case .appears, .disappears:
                            if previousPixels != pixels || self?.detector?.confirmingDisappearance == true {
                                let text = try await ShotScanner.shared.read(.text, image: frame).text
                                try Task.checkCancellation()
                                previousPixels = pixels
                                previousText = text
                            }
                            matched = self?.detector?.recognized(previousText) == true
                        }
                        if matched {
                            let image = settings.preview ? Self.thumbnail(frame) : nil
                            if self?.merged() != true { self?.report(settings.message, image) }
                            self?.finish(matched: true, image: image)
                            break
                        }
                        try await Task.sleep(for: .seconds(settings.seconds))
                    }
                } else {
                    #if DEBUG
                        if let id = source.windowID, SmokeFrames.fixtures[id] != nil {
                            while !Task.isCancelled {
                                let frame = try await source.snapshot()
                                try Task.checkCancellation()
                                self?.panel?.setImage(frame)
                                try await Task.sleep(for: .milliseconds(1000 / max(1, speed)))
                            }
                            return
                        }
                    #endif
                    let output = FrameOutput(source.crop)
                    let stream = try source.stream(fps: speed, output: output)
                    try await stream.startCapture()
                    defer { stream.stopCapture(completionHandler: nil) }
                    for try await image in output.frames {
                        try Task.checkCancellation()
                        self?.panel?.setImage(image)
                    }
                    withExtendedLifetime(output) {}
                }
            } catch {
                if !Task.isCancelled {
                    self?.pause()
                    self?.report("画面中断，已暂停。请检查原窗口或录屏权限。", nil)
                }
            }
        }
    }

    static func sample(_ image: CGImage) -> [UInt8] {
        let width = min(112, image.width)
        let height = min(72, image.height)
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let ok = data.withUnsafeMutableBytes { bytes in
            guard
                let c = CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            c.interpolationQuality = .medium
            c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? data : []
    }

    static func thumbnail(_ image: CGImage) -> CGImage? {
        let factor = min(1, 562 / CGFloat(image.width), 248 / CGFloat(image.height))
        let width = max(1, Int(CGFloat(image.width) * factor))
        let height = max(1, Int(CGFloat(image.height) * factor))
        let c = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        c?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return c?.makeImage()
    }
    func toggle() { if paused { run() } else { pause() } }
    func pause() {
        if !paused { state(false) }
        paused = true
        panel?.paused = true
        work?.cancel()
        work = nil
    }
    func stop() { finish(matched: false, image: nil) }
    private func finish(matched: Bool, image: CGImage?) {
        guard !stopped else { return }
        stopped = true
        pause()
        if let panel {
            panel.onClose = {}
            panel.close()
            self.panel = nil
        }
        onEnd(matched, image)
        end()
    }
    func menu() -> NSMenu {
        let menu = NSMenu()
        if let settings {
            menu.addItem(
                withTitle: "每 \(settings.seconds) 秒 · " + settings.message, action: nil, keyEquivalent: "")
            menu.addItem(CommandItem("等待时做点什么…") { [weak self] in self?.showWaiting() })
        }
        menu.addItem(CommandItem(paused ? "继续" : "暂停") { [weak self] in self?.toggle() })
        if let panel {
            menu.addItem(
                CommandItem("显示贴图并恢复操作") { [weak panel] in
                    panel?.passThrough(false)
                    panel?.orderFrontRegardless()
                })
            menu.addItem(CommandItem("固定在最前", checked: panel.fixed) { [weak panel] in panel?.fixed.toggle() })
            menu.addItem(
                CommandItem("点击穿透 · 从菜单栏眼睛恢复", checked: panel.ignoresMouseEvents) { [weak panel] in
                    if let panel { panel.passThrough(!panel.ignoresMouseEvents) }
                })
            func choices(
                _ label: String, _ values: [Int], _ selected: Int?, unit: String, apply: @escaping (Int) -> Void
            ) {
                let sub = NSMenu()
                for value in values {
                    sub.addItem(CommandItem("\(value)" + unit, checked: selected == value) { apply(value) })
                }
                menu.addItem(withTitle: label, action: nil, keyEquivalent: "").submenu = sub
            }
            choices("透明度", [25, 50, 75, 90, 100], Int(panel.alphaValue * 100), unit: "%") { [weak panel] in
                panel?.alphaValue = CGFloat($0) / 100
            }
            choices("缩放", [50, 75, 100, 125, 150, 200, 300], nil, unit: "%") { [weak panel] in
                panel?.scaleImage(by: CGFloat($0) / 100)
            }
            choices("刷新上限", [1, 5, 12, 24, 30], fps, unit: " 帧/秒") { [weak self] value in
                self?.fps = value
                if self?.paused == false { self?.run() }
            }
        }
        menu.addItem(.separator())
        menu.addItem(CommandItem(settings == nil ? "关闭贴图" : "停止监测") { [weak self] in self?.stop() })
        return menu
    }
}
