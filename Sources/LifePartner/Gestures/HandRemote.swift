import AVFoundation
import AppKit
import BuddyCore

@MainActor final class HandRemote: NSObject, NSWindowDelegate {
    enum Mode { case practice, control }
    private static let key = "handRemote.v1"
    private static var controlPermission: String {
        if #available(macOS 27, *) { return "设备控制和数据访问" }
        return "辅助功能"
    }
    private let defaults: UserDefaults?
    private(set) var settings = HandSettings()
    private(set) var panel: HandPanel?
    private var window: NSPanel?
    private var status: NSStatusItem?
    private var camera: HandCamera?
    private var recognizer: HandRecognizer?
    private var generation = 0
    private var deadline: Timer?
    private var watchdog: Timer?
    private var lastFrame = 0.0
    private var lastResponse = -Double.infinity
    private(set) var mode: Mode?
    var feedback: (String) -> Void = { _ in }
    var available: () -> Bool = { true }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.key),
            let value = try? JSONDecoder().decode(HandSettings.self, from: data), value.problem == nil
        {
            settings = value
        }
        super.init()
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            center.addObserver(self, selector: #selector(suspend), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(suspend),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    }

    @objc private func suspend() { stop() }

    @objc func show() {
        guard available() else { return }
        if window == nil {
            let content = HandPanel(settings: settings)
            let window = NSPanel(
                contentRect: content.bounds,
                styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "手势遥控"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = content.appearance
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.isMovableByWindowBackground = true
            window.contentView = content
            window.delegate = self
            window.center()
            self.window = window
            panel = content
            content.changed = { [weak self] value in self?.save(value) }
            content.practice.actionBlock = { [weak self] in self?.begin(.practice) }
            content.start.actionBlock = { [weak self] in
                guard let self else { return }
                if self.mode != nil { self.stop() } else { self.begin(.control) }
            }
            content.hide.actionBlock = { [weak self] in self?.window?.orderOut(nil) }
            content.update(mode: nil)
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        stop()
        panel = nil
        window = nil
    }

    private func save(_ value: HandSettings) {
        if let message = value.problem {
            panel?.update(mode: nil, error: message, blocked: true)
            return
        }
        settings = value
        defaults?.set(try? JSONEncoder().encode(value), forKey: Self.key)
        panel?.update(mode: nil)
    }

    private func begin(_ requested: Mode) {
        guard available(), mode == nil, settings.problem == nil else { return }
        generation += 1
        let token = generation
        mode = requested
        panel?.update(mode: mode)
        if defaults == nil {  // Isolated application tests only consume synthetic observations.
            receive(.ready)
            return
        }
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            fail("请使用已构建的 Life Partner.app 开启摄像头。")
            return
        }
        if requested == .control && !CGPreflightPostEventAccess() && !CGRequestPostEventAccess() {
            fail("请在「隐私与安全 → \(Self.controlPermission)」允许 Life Partner")
            return
        }
        guard generation == token else { return }
        Task { [weak self] in
            guard self?.generation == token else { return }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, self.generation == token, self.mode != nil else { return }
            guard allowed else {
                self.fail("请在「隐私与安全 → 摄像头」允许 Life Partner 后重试")
                return
            }
            guard self.available() else {
                self.stop()
                return
            }
            let camera = HandCamera { [weak self] update in
                guard let self, self.generation == token else { return }
                self.receive(update)
            }
            self.camera = camera
            self.installStopMenu()
            self.lastFrame = ProcessInfo.processInfo.systemUptime
            let timer = Timer(
                timeInterval: 2, target: self, selector: #selector(self.checkCapture),
                userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            self.watchdog = timer
            camera.start()
        }
    }

    private func installStopMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "hand.raised.fill", accessibilityDescription: "停止手势遥控")
        item.button?.toolTip = "Life Partner · 手势识别中"
        let menu = NSMenu()
        menu.addItem(withTitle: "显示手势面板", action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(withTitle: "停止并关闭摄像头", action: #selector(suspend), keyEquivalent: "").target = self
        item.menu = menu
        status = item
    }

    @objc private func checkCapture() {
        if ProcessInfo.processInfo.systemUptime - lastFrame > 9 {
            fail("未收到摄像头画面，已停止遥控。")
        }
    }

    private func receive(_ update: HandCamera.Update) {
        guard let mode else { return }
        switch update {
        case .ready:
            recognizer = HandRecognizer(settings: settings)
            lastResponse = -Double.infinity
            let timer = Timer(
                timeInterval: Double(settings.minutes * 60), target: self,
                selector: #selector(expire), userInfo: nil, repeats: false)
            RunLoop.main.add(timer, forMode: .common)
            deadline = timer
            panel?.display("张开手掌，保持 0.6 秒唤醒", "只伸出一只手，请让镜头看见手腕和全部手指。")
            if mode == .control, defaults != nil {
                window?.orderOut(nil)
                notify("请张开手掌，保持 0.6 秒")
            }
        case .frame(let sample, let time):
            lastFrame = time
            guard defaults == nil || ProcessInfo.processInfo.systemUptime - time < 0.45 else { return }
            consume(sample, at: time)
        case .failed(let reason): fail(reason)
        }
    }

    private func consume(_ sample: HandSample?, at time: TimeInterval) {
        guard let mode, recognizer != nil else { return }
        guard available() else {
            stop()
            return
        }
        let wasAwake = recognizer?.awake == true
        let action = recognizer?.accept(sample, at: time)
        let awake = recognizer?.awake == true
        if wasAwake != awake {
            lastResponse = -Double.infinity
            if mode == .control { notify(awake ? "可以操作了" : "已待命，张掌唤醒") }
        }
        if let action {
            if mode == .control {
                if action == .stop {
                    stop()
                    return
                }
                if defaults != nil && !RemoteEvents.send(action) {
                    fail("发送操作失败，请检查「隐私与安全 → \(Self.controlPermission)」。")
                    return
                }
                notify(action.rawValue)
            }
            lastResponse = time
            let prefix = mode == .practice ? "练习 · " : "已发送 · "
            panel?.display(prefix + action.rawValue, "再次张掌复位，然后尝试下一个动作。", shape: sample?.shape)
        } else if time - lastResponse > 0.85 {
            let hand = sample?.shape.title ?? "未识别到单手"
            let title = (awake ? "已唤醒" : "待命") + " · " + hand
            let match = settings.bindings.first {
                $0.shape == sample?.shape && $0.motion == .hold && $0.action != .off
            }
            let prompt =
                !awake
                ? "手掌朝向镜头，指尖朝上，张开手掌保持 0.6 秒。"
                : recognizer?.needsReset == true
                    ? "请再次张开手掌复位。"
                    : match?.action == .stop
                        ? "保持 1.2 秒，结束遥控并关闭摄像头。" : match != nil ? "保持手型，等待识别。" : "保持手型，上下移动整只手。放下手后自动待命。"
            panel?.display(title, prompt, shape: sample?.shape)
        }
    }

    #if DEBUG
        func simulate(_ sample: HandSample?, at time: TimeInterval) {
            precondition(defaults == nil)
            receive(.frame(sample, time))
        }
    #endif

    private func notify(_ text: String) {
        if settings.feedback { feedback(text) }
    }

    @objc private func expire() {
        let hidden = window?.isVisible == false
        stop()
        if hidden { notify("遥控已结束，摄像头已关闭") }
    }

    private func fail(_ reason: String) {
        stop()
        if available() {
            show()
            panel?.update(mode: nil, error: reason)
        }
    }

    func stop() {
        guard mode != nil else { return }
        mode = nil
        generation += 1
        recognizer = nil
        camera?.stop()
        camera = nil
        deadline?.invalidate()
        deadline = nil
        watchdog?.invalidate()
        watchdog = nil
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = nil
        panel?.update(mode: nil)
    }
}
