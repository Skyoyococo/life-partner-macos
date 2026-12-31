import AppKit
import BuddyCore
import CoreAudio
import SwiftUI

/// Observe the OS route, not the audio signal. Do not open an input device.
@MainActor final class AudioGuard: NSObject, ObservableObject {
    private typealias Route = OutputSafety.Route
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var observers: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var lastID: AudioObjectID?
    private var policy = OutputSafety()
    private var pausedPID: pid_t?
    private var retry: Task<Void, Never>?
    private unowned let app: AppDelegate
    private let defaults: UserDefaults?
    let notice = FloatingNotice()
    @Published private(set) var enabled: Bool
    @Published var pause: Bool { didSet { defaults?.set(pause, forKey: "audio.pause") } }
    @Published var wake: Bool { didSet { defaults?.set(wake, forKey: "audio.wake") } }
    @Published var usb: Bool {
        didSet {
            defaults?.set(usb, forKey: "audio.usb")
            reset()
        }
    }
    @Published var wired: Bool {
        didSet {
            defaults?.set(wired, forKey: "audio.wired")
            reset()
        }
    }
    @Published private(set) var status = ""
    @Published private(set) var device = "未监听"
    var observing: Bool { !observers.isEmpty }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        enabled = defaults?.bool(forKey: "audio.enabled") ?? false
        pause = defaults?.object(forKey: "audio.pause") as? Bool ?? true
        wake = defaults?.bool(forKey: "audio.wake") ?? false
        usb = defaults?.bool(forKey: "audio.usb") ?? false
        wired = defaults?.object(forKey: "audio.wired") as? Bool ?? true
        super.init()
    }
    func connect() {
        app.modules.register(
            .audio, state: { [weak self] in self?.observing == true ? "监听输出" : nil },
            change: {
                [weak self] on in
                if let self { if on && enabled { start() } else { stop() } }
            })
    }
    func setEnabled(_ on: Bool) {
        enabled = on
        defaults?.set(on, forKey: "audio.enabled")
        if on {
            start()
        } else {
            stop()
            status = "保护已关闭，当前音量保持不变。"
        }
    }
    private func reset() {
        policy.watchUSB = usb
        policy.watchWired = wired
        policy.reset(observing ? output().1 : nil)
    }
    private func address(_ selector: UInt32, _ output: Bool = false) -> AudioObjectPropertyAddress {
        .init(
            mSelector: selector,
            mScope: output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }
    private func value(_ id: AudioObjectID, _ property: UInt32, output: Bool = false) -> UInt32? {
        var addr = address(property, output)
        var v: UInt32 = 0
        var n: UInt32 = 4
        guard AudioObjectHasProperty(id, &addr),
            AudioObjectGetPropertyData(id, &addr, 0, nil, &n, &v) == noErr, n == 4
        else { return nil }
        return v
    }
    var routeIdentity: String? {
        let route = output()
        guard let id = route.0, let kind = route.1 else { return nil }
        return String(id) + "-" + kind.rawValue
    }
    private func output() -> (AudioObjectID?, Route?) {
        guard let id = value(system, kAudioHardwarePropertyDefaultOutputDevice), id != kAudioObjectUnknown,
            let type = value(id, kAudioDevicePropertyTransportType)
        else { return (nil, nil) }
        switch type {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return (id, .wireless)
        case kAudioDeviceTransportTypeUSB: return (id, .usb)
        case kAudioDeviceTransportTypeBuiltIn:
            let jack = value(id, kAudioDevicePropertyJackIsConnected, output: true)
            let src = value(id, kAudioDevicePropertyDataSource, output: true)
            var a = address(kAudioDevicePropertyStreams, true)
            var n: UInt32 = 0
            if AudioObjectGetPropertyDataSize(id, &a, 0, nil, &n) == noErr, n >= 4, n <= 256, n % 4 == 0 {
                var streams = [UInt32](repeating: 0, count: Int(n / 4))
                let result = streams.withUnsafeMutableBytes {
                    AudioObjectGetPropertyData(id, &a, 0, nil, &n, $0.baseAddress!)
                }
                if result == noErr
                    && streams.contains(where: {
                        value($0, kAudioStreamPropertyTerminalType) == kAudioStreamTerminalTypeHeadphones
                    })
                {
                    return (id, .wired)
                }
            }
            return (
                id,
                jack == 1 || src == 0x6864_706e || src == kAudioStreamTerminalTypeHeadphones ? .wired : .speakers
            )
        default: return (id, .other)
        }
    }
    private func mute(_ id: AudioObjectID) -> Bool {
        guard defaults != nil, value(system, kAudioHardwarePropertyDefaultOutputDevice) == id else { return false }
        if value(id, kAudioDevicePropertyMute, output: true) == 1 { return true }
        var a = address(kAudioDevicePropertyMute, true)
        var v: UInt32 = 1
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(id, &a, &settable) == noErr, settable.boolValue else { return false }
        return AudioObjectSetPropertyData(id, &a, 0, nil, 4, &v) == noErr
            && value(id, kAudioDevicePropertyMute, output: true) == 1
    }
    private func observe(_ id: AudioObjectID, _ property: UInt32, output: Bool = false) {
        var addr = address(property, output)
        guard AudioObjectHasProperty(id, &addr) else { return }
        let callback: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async { self?.check() }
        }
        if AudioObjectAddPropertyListenerBlock(id, &addr, .main, callback) == noErr {
            observers.append((id, addr, callback))
        }
    }
    private func detach(_ id: AudioObjectID) {
        for (owner, address, callback) in observers where owner == id {
            var addr = address
            AudioObjectRemovePropertyListenerBlock(owner, &addr, .main, callback)
        }
        observers.removeAll { $0.0 == id }
    }
    #if DEBUG
        func exerciseReadOnlyListener() {
            precondition(defaults == nil && !enabled && !observing)
            observe(system, kAudioHardwarePropertyDefaultOutputDevice)
            _ = output()
            precondition(observing)
        }
    #endif
    private func start() {
        stop()
        guard app.modules.allows(.audio), defaults != nil else { return }
        observe(system, kAudioHardwarePropertyDefaultOutputDevice)
        guard observing else {
            status = "暂时无法监听系统输出，请重新开启。"
            return
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(awake), name: NSWorkspace.didWakeNotification, object: nil)
        reset()
        check()
        status = "正在保护。设备切换可能短暂外放，请先小音量测试。"
    }
    @objc private func awake() { check(afterWake: wake) }
    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        retry?.cancel()
        retry = nil
        for id in Set(observers.map(\.0)) { detach(id) }
        lastID = nil
        policy.reset(nil)
        pausedPID = nil
        notice.dismiss()
        device = "未监听"
    }
    private func check(afterWake: Bool = false, again: Bool = true) {
        guard observing, enabled, app.modules.allows(.audio) else { return }
        let (id, route) = output()
        if id != lastID {
            if let lastID { detach(lastID) }
            lastID = id
            if let id {
                observe(id, kAudioDevicePropertyDataSource, output: true)
                observe(id, kAudioDevicePropertyJackIsConnected, output: true)
            }
        }
        if again && (route == nil || afterWake) {
            retry?.cancel()
            retry = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                self?.check(afterWake: afterWake && route == nil, again: false)
            }
        }
        guard let id, let route else {
            device = "正在切换"
            return
        }
        device =
            switch route {
            case .wireless: "蓝牙音频"
            case .wired: "有线耳机"
            case .speakers: "内置扬声器"
            case .usb: "USB 音频"
            case .other: "其他音频输出"
            }
        switch policy.update(route, wake: afterWake) {
        case .unchanged: return
        case .protect:
            let silenced = mute(id)
            let front = NSWorkspace.shared.frontmostApplication
            let paused = pause && !app.deskGuard.active && ForegroundPlayer.pause(front)
            pausedPID = paused ? front?.processIdentifier : nil
            status = (silenced ? "系统已静音" : "此设备未确认静音，请检查音量") + (paused ? " · 已暂停播放" : "")
            inform(silenced ? "已切到 " + device : "请留意外放", status, restore: false)
        case .reconnected:
            status = "耳机已连接，未自动播放或解除静音。"
            inform("耳机回来啦", pausedPID == nil ? "音量和播放由你控制" : "准备好后，回到播放器确认继续。", restore: pausedPID != nil)
        }
    }
    private func inform(_ title: String, _ text: String, restore: Bool) {
        guard !app.pet.capturing, !app.deskGuard.active, !app.pet.temporarilyHidden else { return }
        notice.changed = { [weak self] in
            guard let self else { return }
            notice.place(
                near: app.pet.panel, above: true, gap: 6,
                hidden: app.pet.capturing || app.deskGuard.active || app.pet.temporarilyHidden)
        }
        notice.present(
            PartnerNotice(
                title, text, action: restore ? "继续播放" : "查看",
                open: { [weak self] in
                    guard let self else { return }
                    notice.dismiss()
                    guard !app.deskGuard.active, app.modules.allows(.audio) else { return }
                    if restore {
                        let front = NSWorkspace.shared.frontmostApplication
                        if let route = output().1, policy.personal(route), let pid = pausedPID,
                            front?.processIdentifier == pid, ForegroundPlayer.pause(front, resume: true)
                        {
                            pausedPID = nil
                            return
                        }
                        status = "请回到原播放器手动继续。"
                    }
                    show()
                }, close: { [weak self] in self?.notice.dismiss() }), duration: 14)
    }
    func show() {
        app.workbench.windows.present("audio", "Life Partner · 耳机防外放", 510, 394) { AudioPanel(guarder: self) }
    }
}
private struct AudioPanel: View {
    @ObservedObject var guarder: AudioGuard
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeskTitle("耳机防外放", "headphones", "只监听音频输出设备变化，不读取麦克风和播放内容。")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(
                        "蓝牙音频断开后，尝试静音新输出", isOn: Binding(get: { guarder.enabled }, set: { guarder.setEnabled($0) })
                    ).toggleStyle(.switch)
                    HStack {
                        Text("当前输出")
                        Spacer()
                        Text(guarder.device).foregroundStyle(Color.lpGreen)
                    }
                    Divider()
                    Toggle("同时保护系统可识别的有线耳机", isOn: $guarder.wired)
                    Toggle("将 USB 音频也视为耳机", isOn: $guarder.usb)
                    Toggle("Mac 唤醒时，若使用内置扬声器则静音", isOn: $guarder.wake)
                    Toggle("同时尝试暂停前台播放器（需辅助功能）", isOn: $guarder.pause)
                }.sheetCard()
                Text(guarder.status.isEmpty ? "设备切换可能短暂外放。部分显示器和数字音频设备不允许系统静音。重新连接后不会自动播放或解除静音。" : guarder.status)
                    .font(.callout).foregroundStyle(Color.lpMuted).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
                Text("蓝牙音箱也按蓝牙音频处理。手动切换到扬声器同样会触发保护。")
                    .font(.caption).foregroundStyle(Color.lpMuted).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 7)
            }
        }.padding(18)
    }
}
