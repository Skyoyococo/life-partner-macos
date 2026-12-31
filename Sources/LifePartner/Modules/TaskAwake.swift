import AppKit
import BuddyCore
import IOKit.ps
import IOKit.pwr_mgt
import SwiftUI

@MainActor final class TaskAwake: NSObject, ObservableObject {
    private let defaults: UserDefaults?
    private var request: IOPMAssertionID = 0
    private var observer: CFRunLoopSource?
    private var timer: Timer?
    private var activity = TaskActivity()
    private var enabled = false
    @Published private(set) var status = ""
    @Published private(set) var jobs = 0
    @Published var pluggedOnly: Bool {
        didSet {
            defaults?.set(pluggedOnly, forKey: "awake.ac")
            reconcile()
        }
    }
    @Published var minutes: Int {
        didSet {
            defaults?.set(minutes, forKey: "awake.minutes")
            reconcile()
        }
    }
    var idle: Bool { observer == nil && timer == nil && request == 0 }
    init(_ defaults: UserDefaults?) {
        self.defaults = defaults
        pluggedOnly = defaults?.object(forKey: "awake.ac") as? Bool ?? true
        let duration = defaults?.integer(forKey: "awake.minutes") ?? 0
        minutes = [10, 30, 60, 120, 240].contains(duration) ? duration : 30
        super.init()
    }
    func configure(_ on: Bool, board: DutyBoard) {
        stop()
        enabled = on
        if on {
            for task in board.items where task.pulse.phase.active && task.pulse.agent != .demo {
                activity.update(board, pulse: task.pulse, now: task.since)
            }
            reconcile()
        }
    }
    func update(_ board: DutyBoard, pulse: DutyPulse? = nil) {
        guard enabled else { return }
        activity.update(board, pulse: pulse)
        reconcile()
    }
    func cancelCurrent() {
        activity.cancelCurrent()
        reconcile()
    }
    func stop() {
        activity = TaskActivity()
        reconcile()
    }
    private func releaseRequest() {
        guard request != 0 else { return }
        IOPMAssertionRelease(request)
        request = 0
    }
    private var plugged: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return false }
        return IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSACPowerValue
    }
    @objc private func reconcile() {
        activity.expire(minutes: minutes)
        jobs = activity.heartbeats.count
        timer?.invalidate()
        timer = nil
        if let observer, jobs == 0 || !pluggedOnly {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), observer, .commonModes)
            self.observer = nil
        }
        guard let deadline = activity.deadline(minutes: minutes) else {
            releaseRequest()
            status = ""
            return
        }
        let t = Timer(
            fireAt: deadline, interval: 0, target: self, selector: #selector(reconcile), userInfo: nil,
            repeats: false)
        timer = t
        RunLoop.main.add(t, forMode: .common)
        guard defaults != nil else {
            status = "测试任务"
            return
        }
        if pluggedOnly {
            if observer == nil {
                observer = IOPSNotificationCreateRunLoopSource(
                    { ptr in
                        guard let ptr else { return }
                        let host = Unmanaged<TaskAwake>.fromOpaque(ptr).takeUnretainedValue()
                        MainActor.assumeIsolated { host.reconcile() }
                    }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
                if let observer { CFRunLoopAddSource(CFRunLoopGetMain(), observer, .commonModes) }
            }
            guard observer != nil, plugged else {
                releaseRequest()
                status = observer == nil ? "电源状态不可用" : "等待接入电源"
                return
            }
        }
        if request == 0 {
            var token: IOPMAssertionID = 0
            guard
                IOPMAssertionCreateWithName(
                    kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                    IOPMAssertionLevel(kIOPMAssertionLevelOn), "Life Partner · 小青值班任务" as CFString, &token)
                    == kIOReturnSuccess
            else {
                status = "未能申请防休眠"
                return
            }
            request = token
        }
        status = "保持唤醒 · \(jobs) 项"
    }
}

struct TaskAwakeView: View {
    @ObservedObject var power: TaskAwake
    @ObservedObject var modules: ModuleManager
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                ModuleToggle(modules, .awake, "任务工作时防止 Mac 自动休眠")
                Spacer()
                if power.jobs > 0 {
                    Text(power.status).foregroundStyle(Color.lpGreen)
                    Button("本次停止") { power.cancelCurrent() }
                }
            }
            if modules.allows(.awake) {
                HStack {
                    Toggle("仅接电时", isOn: $power.pluggedOnly)
                    Spacer()
                    Picker("无新事件后释放", selection: $power.minutes) {
                        ForEach([10, 30, 60, 120, 240], id: \.self) { Text("\($0) 分钟").tag($0) }
                    }.fixedSize()
                }
                Text("仅响应已接入的真实任务。等待确认、失败或完成即释放。显示器可熄灭，锁屏照常，不保证合盖运行。")
                    .font(.caption).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
            }
        }.sheetCard()
    }
}
