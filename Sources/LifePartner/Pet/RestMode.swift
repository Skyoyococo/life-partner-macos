import AppKit
import SwiftUI

struct RestPreferences: Codable, Equatable {
    var minutes = 0
    var pausePins = true
    var stopCamera = false
    var immediateWatch = false
}

@MainActor final class RestMode: NSObject, ObservableObject {
    private let defaults: UserDefaults?
    unowned let app: AppDelegate
    @Published var options: RestPreferences {
        didSet {
            defaults?.set(try? JSONEncoder().encode(options), forKey: "pet.rest")
            if !manual && options.minutes == 0 { wake() }
            schedule()
        }
    }
    @Published private(set) var sleeping = false
    @Published private(set) var manual = false
    private var pendingWater = false
    private var messages = [String: Int]()
    private var timer: Timer?
    private var thumbnail: CGImage?
    @Published private(set) var summary = [String]()
    private var ready = false
    var onChange: (Bool) -> Void = { _ in }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        options =
            defaults?.data(forKey: "pet.rest").flatMap {
                try? JSONDecoder().decode(RestPreferences.self, from: $0)
            } ?? RestPreferences()
        super.init()
    }
    func connect() {
        ready = true
        app.reminders.postpone = { [weak self] in
            guard let self, sleeping else { return false }
            pendingWater = true
            return true
        }
        app.reminders.clearDeferred = { [weak self] in self?.pendingWater = false }
        app.smokingGoal.postpone = { [weak self] in self?.deferMessage("吸烟间隔目标已达成") == true }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(check), name: NSWorkspace.screensDidWakeNotification, object: nil)
        schedule()
    }
    func stop() {
        ready = false
        timer?.invalidate()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    private var idle: TimeInterval {
        guard let event = CGEventType(rawValue: UInt32.max) else { return 0 }
        let t = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: event)
        return t.isFinite && t >= 0 ? t : 0
    }
    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard ready, !manual, options.minutes > 0, defaults != nil else { return }
        let seconds = sleeping ? 1.25 : max(4, Double(options.minutes) * 60 - idle)
        let t = Timer(
            timeInterval: seconds, target: self, selector: #selector(check), userInfo: nil, repeats: false)
        t.tolerance = sleeping ? 0.3 : 2
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }
    @objc func check() {
        defer { schedule() }
        guard !manual, options.minutes > 0, !app.deskGuard.active else { return }
        if idle >= Double(options.minutes) * 60 {
            if !sleeping && !app.pet.capturing && NSApp.modalWindow == nil { sleep(manual: false) }
        } else if sleeping {
            wake()
        }
    }
    func toggle() { if sleeping { wake() } else { sleep(manual: true) } }
    func sleep(manual: Bool) {
        guard !sleeping else { return }
        sleeping = true
        self.manual = manual
        app.pet.greeting.dismiss()
        app.pet.view?.sleeping = true
        if app.reminders.notice.panel != nil {
            app.reminders.dismiss()
            pendingWater = true
        }
        if app.smokingGoal.notice.panel != nil {
            app.smokingGoal.notice.dismiss()
            _ = deferMessage("吸烟间隔目标已达成")
        }
        if options.pausePins {
            let pins = app.capture.live.sessions.filter { $0.panel != nil && !$0.paused }
            for pin in pins { pin.pause() }
            if !pins.isEmpty { _ = deferMessage("动态贴图已暂停，可从眼睛菜单继续") }
        }
        if options.stopCamera && app.handRemote.mode != nil {
            app.handRemote.stop()
            _ = deferMessage("已停止手势遥控")
        }
        onChange(true)
        schedule()
    }
    @discardableResult func deferMessage(_ message: String, watch: Bool = false, image: CGImage? = nil) -> Bool {
        guard sleeping, !(watch && options.immediateWatch) else { return false }
        let label = String(message.prefix(140))
        let key = messages.count < 12 || messages[label] != nil ? label : "其他提醒"
        messages[key, default: 0] += 1
        if let image { thumbnail = image }
        return true
    }
    func wake() {
        guard sleeping else { return }
        sleeping = false
        manual = false
        app.pet.view?.sleeping = false
        app.pet.view?.react("wake")
        summary = messages.keys.sorted().map { (messages[$0] ?? 0) > 1 ? "\($0) × \(messages[$0]!)" : $0 }
        if pendingWater && app.reminders.schedule.allows(Date()) { summary.insert("喝水提醒", at: 0) }
        pendingWater = false
        let count = messages.values.reduce(0, +) + (summary.count - messages.count)
        let preview = thumbnail
        messages.removeAll()
        thumbnail = nil
        if count > 0 {
            app.pet.watcher.present(
                RestSummary(lines: summary, count: count, preview: preview, pet: app.pet), duration: 32)
        } else if app.pet.settings.enabled {
            app.pet.handFeedback("回来啦，继续陪你。", heading: "小青醒了")
        }
        onChange(false)
        schedule()
    }
}

@MainActor private final class RestSummary: CanvasView {
    init(lines: [String], count: Int, preview: CGImage?, pet: DesktopPet) {
        let rows = min(lines.count, 3)
        let height = 54 + rows * 23 + (preview == nil ? 0 : 106)
        super.init(frame: NSRect(x: 0, y: 0, width: 312, height: height))
        let close = iconButton("xmark", "收起")
        close.frame = NSRect(x: 275, y: 6, width: 30, height: 30)
        close.actionBlock = { [weak pet] in pet?.watcher.dismiss() }
        addSubview(close)
        let head = ActionButton("查看全部") { [weak pet] in
            pet?.app.workbench.showRest()
            pet?.watcher.dismiss()
        }
        head.paint = { _, _ in
            text(
                "回来啦 · \(count) 条提醒    查看全部  ›", NSRect(x: 0, y: 0, width: 254, height: 30), 13, .semibold, .accent
            )
        }
        head.frame = NSRect(x: 14, y: 6, width: 254, height: 30)
        addSubview(head)
        for (i, s) in lines.prefix(rows).enumerated() {
            let label = NSTextField(labelWithString: s)
            label.frame = NSRect(x: 14, y: 38 + i * 23, width: 282, height: 21)
            label.textColor = .ink
            label.lineBreakMode = .byTruncatingTail
            label.toolTip = s
            addSubview(label)
        }
        if let preview {
            let v = NSImageView(frame: NSRect(x: 14, y: 40 + rows * 23, width: 284, height: 104))
            v.image = NSImage(cgImage: preview, size: .zero)
            v.imageScaling = .scaleProportionallyUpOrDown
            addSubview(v)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) { box(bounds, 16, .paper) }
}

private struct RestView: View {
    @ObservedObject var rest: RestMode
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeskTitle(
                "小青睡眠模式", rest.sleeping ? "moon.zzz.fill" : "sun.max",
                rest.manual ? "手动睡眠中 · 点桌宠即可唤醒" : "自动睡眠后，移动鼠标或打字就会唤醒小青。")
            VStack(alignment: .leading, spacing: 12) {
                Picker("空闲多久后睡觉", selection: $rest.options.minutes) {
                    Text("不自动睡觉").tag(0)
                    ForEach([1, 3, 5, 10, 15, 30, 60], id: \.self) { m in Text("\(m) 分钟").tag(m) }
                }
                Toggle("监测结果立即提醒", isOn: $rest.options.immediateWatch)
                Toggle("暂停动态贴图、放大镜和字幕", isOn: $rest.options.pausePins)
                Toggle("停止摄像头手势遥控", isOn: $rest.options.stopCamera)
                Text("自动睡眠只查询系统空闲时长。普通提醒会合并，监测继续。暂停的屏幕任务和摄像头需手动恢复。")
                    .font(.caption).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
            }.sheetCard()
            if !rest.summary.isEmpty {
                Text("上次醒来时").font(.headline)
                ScrollView {
                    Text(rest.summary.joined(separator: "\n")).frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(rest.sleeping ? "叫醒小青" : "现在就睡") { rest.toggle() }.buttonStyle(.borderedProminent)
            }
        }.padding(18)
    }
}
extension Workbench {
    func showRest() { windows.present("rest", "桌宠 · 睡眠设置", 410, 451) { RestView(rest: rest) } }
}
