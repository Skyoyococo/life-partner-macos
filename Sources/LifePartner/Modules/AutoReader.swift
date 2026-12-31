import AppKit
import BuddyCore
import Carbon.HIToolbox
import SwiftUI

@MainActor final class AutoReader: NSObject, ObservableObject {
    struct Settings: Codable {
        var apps = [String: String]()
        var speed = 48
        var follow = true
        var minutes = 15
    }
    private let defaults: UserDefaults?
    private unowned let app: AppDelegate
    @Published var options: Settings {
        didSet {
            guard options.speed >= 8, options.speed <= 180, (1...120).contains(options.minutes),
                options.apps.count <= 32
            else {
                options = oldValue
                return
            }
            defaults?.set(try? JSONEncoder().encode(options), forKey: "reading.options")
            if active && options.apps != oldValue.apps { stop() }
        }
    }
    @Published private(set) var message = ""
    @Published private(set) var active = false
    @Published private(set) var speed = 0
    private var target: NSRunningApplication?
    private var focusedWindow: AXUIElement?
    private var start = NSPoint.zero
    private var lastPoint = NSPoint.zero
    private var lastCheck = 0.0
    private var end = 0.0
    private var lastTick = 0.0
    private var follow = false
    private var motion = ReadingMotion()
    private var timer: Timer?
    private var global: Any?
    private var local: Any?
    private var marker: NSPanel?
    private var pending: Task<Void, Never>?
    private var remote = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var idle: Bool {
        !active && global == nil && local == nil && timer == nil && marker == nil && target == nil
            && pending == nil
    }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        options =
            defaults?.data(forKey: "reading.options").flatMap {
                try? JSONDecoder().decode(Settings.self, from: $0)
            } ?? Settings()
        super.init()
    }
    func connect() {
        app.modules.register(
            .reading, state: { [weak self] in self?.active == true ? "阅读中" : nil },
            change: { [weak self] on in if !on { self?.stop() } })
    }
    var allowed: Bool {
        app.modules.allows(.reading) && !app.deskGuard.active && !app.pet.capturing && !app.pet.temporarilyHidden
            && !app.workbench.rest.sleeping && NSApp.modalWindow == nil && !IsSecureEventInputEnabled()
    }
    func settings() {
        app.workbench.windows.present("readingSettings", "自动阅读", 492, 488) { ReadingOptions(reader: self) }
    }
    func toggle() {
        if active || pending != nil {
            stop()
            return
        }
        if !startReading() { settings() }
    }
    func afterDelay() {
        app.workbench.windows.close("readingSettings")
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled else { return }
            pending = nil
            if !startReading(), allowed { settings() }
        }
    }
    func disconnect() { if remote { stop() } }
    func command(_ value: String?) -> Bool {
        guard allowed, app.workbench.phone.permissions.contains(.reading) else { return false }
        switch value {
        case "start":
            if active {
                remote = true
                return true
            }
            return startReading(phone: true)
        case "stop":
            stop()
            return true
        case "slower", "faster":
            guard active else { return false }
            remote = true
            follow = false
            speed = min(180, max(8, speed + (value == "slower" ? -10 : 10)))
            marker?.orderOut(nil)
            return true
        default: return false
        }
    }
    private func window(_ pid: pid_t) -> AXUIElement? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.07)
        return TargetInput.element(application, kAXFocusedWindowAttribute)
    }
    private func pointerMatches(_ pid: pid_t) -> Bool {
        guard let location = CGEvent(source: nil)?.location else { return false }
        var raw: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.07)
        guard AXUIElementCopyElementAtPosition(system, Float(location.x), Float(location.y), &raw) == .success,
            let element = raw, !TargetInput.protected(element)
        else { return false }
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { return false }
        if let candidate = TargetInput.element(element, kAXWindowAttribute), let focusedWindow {
            return CFEqual(focusedWindow, candidate)
        }
        return true
    }
    @discardableResult func startReading(phone: Bool = false) -> Bool {
        guard allowed, !active, defaults != nil else { return false }
        guard let current = NSWorkspace.shared.frontmostApplication, let id = current.bundleIdentifier,
            options.apps[id] != nil, RemoteDeck.showing(id) == .browser
        else {
            message = "先添加浏览器，再切回文章页面，把鼠标放在正文上。"
            return false
        }
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess(), let focus = TargetInput.focused(current),
            !TargetInput.protected(focus), let win = window(current.processIdentifier)
        else {
            message = "请检查辅助功能授权，并把焦点放到正文。"
            return false
        }
        focusedWindow = win
        guard pointerMatches(current.processIdentifier) else {
            focusedWindow = nil
            message = "请把鼠标放到当前浏览器窗口里的文章上。"
            return false
        }
        message = ""
        target = current
        remote = phone || (app.workbench.phone.active && app.workbench.phone.permissions.contains(.reading))
        start = NSEvent.mouseLocation
        lastPoint = start
        follow = options.follow && !phone
        speed = min(180, max(8, options.speed))
        lastTick = now
        lastCheck = now
        end = now + Double(min(120, max(1, options.minutes))) * 60
        motion = ReadingMotion()
        active = true
        if follow { showAnchor() }
        let events: NSEvent.EventTypeMask = [
            .scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown,
        ]
        global = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in self?.manual(event) }
        local = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            self?.manual(event)
            return event
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            workspace.addObserver(self, selector: #selector(stop), name: name, object: nil)
        }
        let t = Timer(timeInterval: 1 / 25, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        t.tolerance = 0.008
        timer = t
        RunLoop.main.add(t, forMode: .common)
        return true
    }
    private func showAnchor() {
        let p = NSPanel(
            contentRect: NSRect(x: start.x - 12, y: start.y - 12, width: 24, height: 24),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.level = .floating
        p.animationBehavior = .none
        p.contentView = NSHostingView(
            rootView: Image(systemName: "arrow.up.and.down.circle.fill")
                .font(.system(size: 21)).symbolRenderingMode(.palette).foregroundStyle(.white, Color.lpGreen))
        p.orderFrontRegardless()
        marker = p
    }
    private func manual(_ event: NSEvent) {
        if event.type == .scrollWheel
            && event.cgEvent?.getIntegerValueField(.eventSourceUserData) == RemoteEvents.readingTag
        {
            return
        }
        stop()
    }
    @objc private func tick() {
        let time = now
        guard allowed, active, time < end, let target, !target.isTerminated,
            NSWorkspace.shared.frontmostApplication == target, NSEvent.pressedMouseButtons == 0
        else {
            stop()
            return
        }
        let p = NSEvent.mouseLocation
        if time - lastCheck > 0.35 || hypot(p.x - lastPoint.x, p.y - lastPoint.y) > 45 {
            guard let focusedWindow, let current = window(target.processIdentifier),
                CFEqual(focusedWindow, current), pointerMatches(target.processIdentifier)
            else {
                stop()
                return
            }
            lastCheck = time
            lastPoint = p
        }
        let pixels = motion.pixels(rate: speed, distance: follow ? p.y - start.y : nil, elapsed: time - lastTick)
        lastTick = time
        if pixels != 0 && !RemoteEvents.scroll(pixels, reading: true, target: target.processIdentifier) { stop() }
    }
    @objc func stop() {
        pending?.cancel()
        pending = nil
        timer?.invalidate()
        timer = nil
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        marker?.orderOut(nil)
        marker = nil
        target = nil
        focusedWindow = nil
        if active { active = false }
        remote = false
    }
}

private struct ReadingOptions: View {
    @ObservedObject var reader: AutoReader
    @ShotState private var warning = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeskTitle("自动阅读", "text.line.first.and.arrowtriangle.forward", "给「自动阅读」设快捷键或放进轮盘。单击、手动滚动或换窗口都会停止。")
            VStack(alignment: .leading, spacing: 11) {
                Toggle("按鼠标距离调速，回到起点暂停", isOn: $reader.options.follow)
                HStack {
                    Slider(
                        value: Binding(
                            get: { Double(reader.options.speed) }, set: { reader.options.speed = Int($0) }),
                        in: 8...180)
                    Text("\(reader.options.speed) 像素/秒").monospacedDigit()
                }
                Picker("最长运行", selection: $reader.options.minutes) {
                    ForEach([5, 10, 15, 30, 60, 120], id: \.self) { Text("\($0) 分钟").tag($0) }
                }
            }.sheetCard()
            HStack {
                Text("允许的浏览器").font(.headline)
                Spacer()
                AppPicker(label: "添加浏览器") { id, name in
                    guard RemoteDeck.showing(id) == .browser else {
                        warning = "请选择 Safari、Chrome、Edge、Firefox 或 Arc。"
                        return
                    }
                    warning = ""
                    reader.options.apps[id] = name
                }
            }
            ScrollView {
                VStack(spacing: 4) {
                    if reader.options.apps.isEmpty {
                        Text("支持 Safari、Chrome、Edge、Firefox 和 Arc。").foregroundStyle(Color.lpMuted).padding()
                    }
                    ForEach(reader.options.apps.keys.sorted(), id: \.self) { id in
                        HStack {
                            Label(reader.options.apps[id] ?? id, systemImage: "globe")
                            Spacer()
                            Button("移除") { reader.options.apps[id] = nil }
                        }.sheetCard(9)
                    }
                }
            }
            Text(
                !warning.isEmpty
                    ? warning
                    : reader.message.isEmpty
                        ? "将鼠标移到圆点下方往下读，上方往回读。关闭距离调速或从手机启动时匀速向下。"
                        : reader.message
            ).font(.caption).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
            HStack {
                if !AXIsProcessTrusted() {
                    Button("允许辅助功能") {
                        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                        _ = CGRequestPostEventAccess()
                    }
                }
                Spacer()
                Button(reader.active ? "停止阅读" : "3 秒后开始 · 请切回浏览器") {
                    if reader.active { reader.stop() } else { reader.afterDelay() }
                }.buttonStyle(.borderedProminent).disabled(reader.options.apps.isEmpty)
            }
        }.padding(18)
    }
}
