import AppKit
import BuddyCore

/// A single milestone based on the latest actual record, even if it was on a previous day.
@MainActor
final class SmokingGoal: NSObject {
    private let defaults: UserDefaults?
    private(set) var minutes = 0
    private(set) var notify = false
    private(set) var last: Date?
    var deadline: Date? { minutes > 0 ? last?.addingTimeInterval(Double(minutes) * 60) : nil }
    var reached: Bool { deadline.map { $0 <= Date() } ?? false }
    let notice = FloatingNotice()
    private var timer: Timer?
    var moduleEnabled = true {
        didSet {
            if moduleEnabled != oldValue {
                updateObservers()
                reset()
            }
        }
    }
    var postpone: () -> Bool = { false }
    var changed: () -> Void = {}

    init(defaults: UserDefaults?, moduleEnabled: Bool = true) {
        self.moduleEnabled = moduleEnabled
        self.defaults = defaults
        super.init()
        let stored = defaults?.integer(forKey: "smokingInterval") ?? 0
        if (1...1440).contains(stored) { minutes = stored }
        notify = defaults?.bool(forKey: "smokingMilestone") ?? false
        updateObservers()
    }
    private func updateObservers() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        guard moduleEnabled, minutes > 0 else { return }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(suspend), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(reset), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(reset), name: .NSSystemClockDidChange, object: nil)
    }

    func observe(_ date: Date?) {
        guard last != date else { return }
        last = date
        reset()
    }

    func apply(minutes: Int, notify: Bool) {
        guard (0...1440).contains(minutes) else { return }
        self.minutes = minutes
        self.notify = minutes > 0 && notify
        updateObservers()
        defaults?.set(minutes, forKey: "smokingInterval")
        defaults?.set(self.notify, forKey: "smokingMilestone")
        reset()
    }

    @objc private func suspend() {
        timer?.invalidate()
        timer = nil
        notice.dismiss()
    }

    @objc private func reset() {
        suspend()
        changed()
        guard moduleEnabled, let deadline, deadline > Date() else { return }
        let alarm = Timer(
            fireAt: deadline, interval: 0, target: self, selector: #selector(milestone), userInfo: nil,
            repeats: false)
        alarm.tolerance = 1
        RunLoop.main.add(alarm, forMode: .common)
        timer = alarm
    }

    @objc private func milestone() {
        timer = nil
        changed()
        guard moduleEnabled, notify, reached, !postpone() else { return }
        let view = GoalBanner(minutes: minutes)
        view.close.actionBlock = { [weak self] in self?.notice.dismiss() }
        notice.present(view, offset: 145)
    }

    func makeButton(compact: Bool) -> ActionButton {
        let button = ActionButton("吸烟间隔 · 设置目标和达标提醒")
        button.paint = { [weak self] r, hover in
            guard let self else { return }
            let color: NSColor = self.moduleEnabled ? (self.reached ? .accent : .ink) : .muted
            box(r, 9, .white.withAlphaComponent(hover ? 1 : 0.63))
            let icon = compact ? NSRect(x: 3, y: 0, width: 22, height: r.height) : r
            symbol(self.reached ? "checkmark.circle" : "timer", icon, 12, color)
            if compact {
                let title =
                    !self.moduleEnabled
                    ? "停用" : self.minutes == 0 ? "间隔" : (self.reached ? "已达标" : "\(self.minutes)分")
                text(
                    title, NSRect(x: 25, y: 0, width: r.width - 30, height: r.height), 11, .medium, color, .center,
                    fit: true)
            }
        }
        button.actionBlock = { [weak self, weak button] in
            guard let self, let button else { return }
            self.menu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 3), in: button)
        }
        return button
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if !moduleEnabled {
            menu.addItem(withTitle: "请先开启「模块管理 → 生活提醒」", action: nil, keyEquivalent: "").isEnabled = false
            return menu
        }
        @discardableResult func add(_ title: String, _ action: Selector? = nil) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = action != nil
            return item
        }
        if let last {
            add("距上次吸烟已过 \(max(0, Int(-last.timeIntervalSinceNow / 60))) 分钟")
            if let deadline {
                let day = Calendar.current.isDateInToday(deadline) ? "今天" : Dates.label(deadline)
                add(reached ? "已达到 \(minutes) 分钟的目标" : "目标时间　" + day + " " + Dates.time(deadline))
            }
        } else {
            add("从下一条吸烟记录开始计时")
        }
        menu.addItem(.separator())
        let presets = [0, 30, 60, 90, 120, 180]
        for n in presets {
            let item = add(n == 0 ? "关闭间隔目标" : "至少间隔 \(n) 分钟", #selector(choose(_:)))
            item.tag = n
            item.state = n == minutes ? .on : .off
        }
        let custom = presets.contains(minutes) ? "" : "（\(minutes) 分钟）"
        add("自定义间隔" + custom + "…", #selector(configure)).state = custom.isEmpty ? .off : .on
        menu.addItem(.separator())
        let reminder = add("达到目标时提醒一次", #selector(toggleNotice))
        reminder.state = notify ? .on : .off
        reminder.isEnabled = minutes > 0
        return menu
    }

    @objc private func toggleNotice() { apply(minutes: minutes, notify: !notify) }
    @objc private func choose(_ sender: NSMenuItem) { apply(minutes: sender.tag, notify: notify) }
    @objc private func configure() {
        let alert = NSAlert()
        alert.messageText = "吸烟间隔目标"
        alert.informativeText = "从上一次吸烟开始计算，跨天继续。填写目标分钟数（1–1440）。"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 26))
        input.stringValue = minutes > 0 ? String(minutes) : ""
        input.placeholderString = "分钟"
        input.setAccessibilityLabel("间隔分钟数")
        alert.accessoryView = input
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = input
        NSApp.activate()
        while alert.runModal() == .alertFirstButtonReturn {
            let raw =
                input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? ""
            if let n = Int(raw), (1...1440).contains(n) {
                apply(minutes: n, notify: notify)
                return
            }
            alert.informativeText = "请输入 1 到 1440 之间的整数分钟。"
            input.selectText(nil)
        }
    }
}

@MainActor
private final class GoalBanner: CanvasView {
    let close = iconButton("xmark", "关闭")
    let minutes: Int
    init(minutes: Int) {
        self.minutes = minutes
        super.init(frame: NSRect(x: 0, y: 0, width: 332, height: 93))
        close.frame = NSRect(x: 293, y: 9, width: 30, height: 30)
        addSubview(close)
        setAccessibilityLabel("已达到 \(minutes) 分钟的吸烟间隔目标")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        box(bounds.insetBy(dx: 1, dy: 1), 21, Kind.smoking.tint, border: .white)
        Buddy.smokingSprout.draw(NSRect(x: 10, y: 13, width: 66, height: 66))
        text("已坚持 \(minutes) 分钟", NSRect(x: 95, y: 19, width: 196, height: 26), 17, .bold)
        text("达到了吸烟间隔目标，继续保持。", NSRect(x: 95, y: 49, width: 224, height: 22), 12, .medium, .muted)
    }
}
