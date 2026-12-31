import AppKit
import BuddyCore
import SwiftUI

@MainActor final class Countdown: NSObject, ObservableObject {
    static let durations = [1, 5, 10, 15, 20, 25, 30, 45, 60, 90, 120]
    private static let key = "countdown.action"
    private unowned let app: AppDelegate
    private var work: Workbench { app.workbench }
    private var timer: Timer?
    private var target: PlaybackTarget?
    private var routine: Routine?
    private(set) var firedAction = ""
    private let notice = FloatingNotice()
    @Published var minutes = 15
    @Published var choice = "restore"
    @Published private(set) var quick: String?
    @Published private(set) var deadline: Date?
    @Published private(set) var summary = ""
    @Published private(set) var message = ""
    var running: Bool { timer != nil }
    var choices: [(String, String)] {
        var list = [("restore", "询问是否恢复现场")]
        if app.modules.allows(.reading) { list.append(("stopReading", "停止自动阅读")) }
        if app.modules.allows(.live) { list.append(("pauseScreen", "暂停屏幕助手")) }
        if app.modules.allows(.gestures) { list.append(("stopCamera", "停止摄像头手势")) }
        if app.modules.allows(.player) {
            list += PlaybackApp.allCases.map { ($0.rawValue, "暂停 " + $0.label) }
        }
        list += work.routines.items.filter(\.validForTimer).map { ($0.id, "组合 · " + $0.title) }
        return list
    }
    func name(_ id: String) -> String? { choices.first { $0.0 == id }?.1 }
    var wheelTitle: String {
        if running { return "管理计时" }
        guard let quick, let title = name(quick) else { return "选择动作" }
        return title.replacingOccurrences(of: "询问是否恢复现场", with: "询问恢复").replacingOccurrences(
            of: "自动阅读", with: "阅读")
    }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        quick = defaults?.string(forKey: Self.key)
        let value = defaults?.integer(forKey: "countdown.minutes") ?? 0
        if (1...720).contains(value) { minutes = value }
        super.init()
    }
    func connect() {
        app.modules.register(
            .countdown,
            state: { [weak self] in
                self?.deadline.map { Dates.time($0) + " 到时" }
            }, change: { [weak self] on in if !on { self?.stop() } })
    }
    func show() {
        guard app.modules.allows(.countdown), !app.deskGuard.active else { return }
        if !running && work.windows["countdown"] == nil {
            if let quick, name(quick) != nil { choice = quick }
            if name(choice) == nil { choice = "restore" }
        }
        work.windows.present("countdown", "定时动作", 472, 427) {
            CountdownPanel(model: self, routines: work.routines, modules: app.modules)
        }
    }
    func saveQuick(_ id: String?) {
        if let id, name(id) == nil { return }
        quick = id
        work.defaults?.set(id, forKey: Self.key)
        work.defaults?.set(minutes, forKey: "countdown.minutes")
    }
    func launch(_ value: Int?) {
        guard !running, let value else {
            show()
            return
        }
        minutes = value
        if let quick, name(quick) != nil, begin(quick, minutes: value) {
            app.pet.handFeedback(summary, heading: "计时已开始")
        } else {
            show()
        }
    }
    @discardableResult func begin(_ id: String, minutes: Int) -> Bool {
        guard !running, (1...720).contains(minutes), let title = name(id), app.modules.allows(.countdown),
            !app.deskGuard.active, !app.pet.capturing
        else { return false }
        var selected: PlaybackTarget?
        if let player = PlaybackApp(rawValue: id) {
            selected = PlaybackTarget.resolve(player)
            guard selected != nil else {
                message = "请先打开一个「" + player.label + "」实例。"
                return false
            }
        }
        self.minutes = minutes
        routine = work.routines.items.first { $0.id == id && $0.validForTimer }
        target = selected
        firedAction = id
        let due = Date().addingTimeInterval(Double(minutes) * 60)
        deadline = due
        summary = "\(minutes) 分钟后 · " + title
        message = ""
        notice.dismiss()
        work.defaults?.set(minutes, forKey: "countdown.minutes")
        let event = Timer(
            fireAt: due, interval: 0, target: self, selector: #selector(fire), userInfo: nil, repeats: false)
        timer = event
        RunLoop.main.add(event, forMode: .common)
        return true
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        deadline = nil
        target = nil
        routine = nil
        firedAction = ""
        notice.dismiss()
    }
    func revalidate() {
        if name(choice) == nil { choice = "restore" }
        let routineChanged = routine.map { !work.routines.items.contains($0) } ?? false
        if running && (name(firedAction) == nil || routineChanged) {
            stop()
            message = "原来的动作已更改或停用，已取消计时。"
        }
    }
    func dismissNotice() { notice.dismiss() }
    @objc func fire() {
        guard let deadline else { return }
        let snapshot = routine
        let selected = target
        let id = firedAction
        stop()
        guard app.modules.allows(.countdown), !app.deskGuard.active, !app.pet.capturing, NSApp.modalWindow == nil,
            name(id) != nil, deadline.timeIntervalSinceNow >= -90
        else {
            message = "已到时，但当前状态不适合执行，已跳过。"
            return
        }
        var success = true
        switch id {
        case "restore":
            message = "已到时间。请确认后再恢复个人窗口。"
            notice.present(
                PartnerNotice(
                    "计时结束", "现在恢复之前收起的窗口吗？", action: "恢复",
                    open: { [weak self] in
                        guard let self, app.modules.allows(.countdown), !app.deskGuard.active, !app.pet.capturing
                        else { return }
                        notice.dismiss()
                        work.routines.restore()
                        message = "已恢复现场"
                    }, close: { [weak self] in self?.notice.dismiss() }), duration: 50)
            return
        case "stopReading": work.reader.stop()
        case "pauseScreen": app.capture.live.pauseAll()
        case "stopCamera": app.handRemote.stop()
        default:
            if let selected {
                success = work.defaults != nil && selected.control(pauseOnly: true)
            } else if let snapshot, snapshot.validForTimer, work.routines.items.contains(snapshot) {
                success = work.routines.run(snapshot.id, via: .timer)
            } else {
                success = false
            }
        }
        message = success ? "已到时 · " + (name(id) ?? "") : "未执行完毕，请确认目标、权限或组合是否变化。"
        if !work.rest.deferMessage(message) { app.pet.handFeedback(message, heading: "定时动作") }
    }
}

private struct CountdownPanel: View {
    @ObservedObject var model: Countdown
    @ObservedObject var routines: RoutineCenter
    @ObservedObject var modules: ModuleManager
    @ShotState private var typedMinutes: String?
    private var amount: Binding<String> {
        Binding(
            get: { typedMinutes ?? String(model.minutes) },
            set: { text in
                typedMinutes = text
                if let value = valid(text) { model.minutes = value }
            })
    }
    private func valid(_ value: String) -> Int? {
        guard value.allSatisfy({ $0.isASCII && $0.isNumber }), let v = Int(value), (1...720).contains(v) else {
            return nil
        }
        return v
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeskTitle("定时动作", "timer", "只在这次运行生效。定时暂停只认启动计时时的播放器。")
            if let deadline = model.deadline {
                VStack(alignment: .leading, spacing: 10) {
                    Text(model.summary).font(.headline)
                    Text(deadline, style: .timer).font(.system(size: 38, weight: .semibold, design: .rounded))
                        .monospacedDigit().foregroundStyle(Color.lpGreen)
                    Text("将在 " + Dates.time(deadline) + " 执行 · 可以关掉这个窗口。")
                }.frame(maxWidth: .infinity, alignment: .leading).sheetCard()
                Spacer()
                Button("取消计时", role: .destructive) { model.stop() }
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    Picker("到时执行", selection: $model.choice) {
                        ForEach(model.choices, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    HStack {
                        TextField("时长", text: amount).frame(width: 65)
                        Text("分钟")
                        Spacer()
                        ForEach([5, 15, 20, 30, 60], id: \.self) { m in
                            Button("\(m)") { amount.wrappedValue = String(m) }
                        }
                    }
                    Toggle(
                        "在轮盘滑到「定时动作」时直接用此动作",
                        isOn: Binding(
                            get: { model.quick == model.choice },
                            set: { model.saveQuick($0 ? model.choice : nil) }))
                    if valid(amount.wrappedValue) == nil {
                        Text("时长请输入 1 至 720 的整数。").font(.caption).foregroundStyle(.red)
                    } else if let id = model.quick, let title = model.name(id) {
                        Text("轮盘当前动作 · \(title)  ·  滚动选时长，松手启动。")
                            .font(.caption).foregroundStyle(Color.lpMuted).lineLimit(2)
                    } else {
                        Text("轮盘会先打开此设置。指定动作后可滚动选时长，松手启动。")
                            .font(.caption).foregroundStyle(Color.lpMuted)
                    }
                }.sheetCard()
                Text("定时组合仅允许移动桌宠、捎话、静休、调低音量、停止摄像头或暂停屏幕助手等本地步骤。")
                    .font(.caption).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
                if !model.message.isEmpty { Text(model.message).font(.callout).foregroundStyle(Color.lpGreen) }
                Spacer(minLength: 0)
                HStack {
                    Button("编辑组合…") { routines.app.workbench.editRoutines() }
                    Spacer()
                    Button("开始计时") {
                        if let value = valid(amount.wrappedValue) { model.begin(model.choice, minutes: value) }
                    }
                    .buttonStyle(.borderedProminent).disabled(
                        valid(amount.wrappedValue) == nil || model.name(model.choice) == nil)
                }
            }
        }.padding(17).onChange(of: model.deadline) { _, _ in typedMinutes = nil }
    }
}
