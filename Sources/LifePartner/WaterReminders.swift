import AppKit
import BuddyCore

/// Only one outstanding timer while the app is in the menu bar. The reminder never takes keyboard focus.
@MainActor
final class WaterReminders: NSObject {
    private static let settingsKey = "waterSchedule"
    private let defaults: UserDefaults?
    private(set) var schedule = WaterSchedule()
    let notice = FloatingNotice()
    private(set) var due: Date?
    private var timer: Timer?
    private var suspended = false
    private var lastAlert: Date?
    private var covered = false
    private(set) var pendingPresentation = false
    var clearDeferred: () -> Void = {}
    var moduleEnabled = true {
        didSet {
            if moduleEnabled != oldValue {
                updateObservers()
                restart()
                changed()
            }
        }
    }
    var record: () -> Void = {}
    var postpone: () -> Bool = { false }
    var changed: () -> Void = {}

    init(defaults: UserDefaults?, moduleEnabled: Bool = true) {
        self.moduleEnabled = moduleEnabled
        self.defaults = defaults
        super.init()
        if let data = defaults?.data(forKey: Self.settingsKey),
            let saved = try? JSONDecoder().decode(WaterSchedule.self, from: data), saved.isValid
        {
            schedule = saved
        }
        updateObservers()
        restart()
    }
    private func updateObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        suspended = false
        guard moduleEnabled, schedule.enabled else { return }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(suspend), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(resume), name: name, object: nil)
        }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(clockChanged), name: name, object: nil)
        }
    }

    func apply(_ value: WaterSchedule) {
        guard value.isValid else { return }
        let changedState = schedule.enabled != value.enabled
        schedule = value
        if changedState { updateObservers() }
        defaults?.set(try? JSONEncoder().encode(value), forKey: Self.settingsKey)
        restart()
        changed()
    }

    func didDrink(at date: Date) {
        // Editing a note or backfilling an old drink must not postpone today's reminder.
        let now = Date()
        guard moduleEnabled, date <= now, date >= (lastAlert ?? .distantPast),
            let next = schedule.next(after: date), next > now,
            now.timeIntervalSince(date) <= 60 || next >= (due ?? .distantPast)
        else { return }
        restart(from: date)
    }

    // Hold one notice, not a running, invisible 45-second banner behind a selection.
    func setCovered(_ value: Bool) {
        covered = value
        if value && notice.panel != nil {
            pendingPresentation = true
            dismiss()
        }
        if !value { flushPending() }
    }
    private func flushPending() {
        guard !suspended, !covered, pendingPresentation else { return }
        pendingPresentation = false
        if moduleEnabled, schedule.allows(Date()), !postpone() { show() }
    }

    @objc private func suspend() {
        suspended = true
        timer?.invalidate()
        dismiss()
    }
    @objc private func resume() {
        suspended = false
        guard let due else { return }
        if due <= Date() {
            fire()
        } else {
            arm(due)
            flushPending()
        }
    }
    @objc private func clockChanged() { restart() }

    private func restart(from date: Date = Date(), delay: Int? = nil) {
        clearDeferred()
        lastAlert = nil
        pendingPresentation = false
        dismiss()
        arm(schedule.next(after: date, delay: delay))
    }
    private func arm(_ next: Date?) {
        timer?.invalidate()
        timer = nil
        guard moduleEnabled else {
            due = nil
            return
        }
        due = next
        guard let next, !suspended else { return }
        let alarm = Timer(
            fireAt: next, interval: 0, target: self, selector: #selector(fire), userInfo: nil, repeats: false)
        alarm.tolerance = 1
        RunLoop.main.add(alarm, forMode: .common)
        timer = alarm
    }

    @objc func fire() {
        guard moduleEnabled, !suspended else { return }
        let now = Date()
        // Never queue missed reminders or present one during quiet hours after wake.
        arm(schedule.next(after: now))
        pendingPresentation = schedule.allows(now)
        lastAlert = pendingPresentation ? now : nil
        flushPending()
    }

    func dismiss() { notice.dismiss() }
    @objc func show() {
        guard moduleEnabled else { return }
        guard !covered else {
            pendingPresentation = true
            return
        }
        let view = WaterBanner()
        view.drink.actionBlock = { [weak self] in
            self?.dismiss()
            self?.record()
        }
        view.later.actionBlock = { [weak self] in self?.restart(delay: 10) }
        view.close.actionBlock = { [weak self] in self?.dismiss() }
        notice.present(view)
    }

    func makeButton() -> ActionButton {
        let button = ActionButton("喝水提醒 · 设置间隔和时段")
        button.paint = { [weak self] r, hover in
            if hover { box(r, 10, NSColor(0x202D25, 0.065)) }
            symbol(self?.moduleEnabled == true && self?.schedule.enabled == true ? "bell" : "bell.slash", r, 15)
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
        @discardableResult func add(_ title: String, _ action: Selector?) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = action != nil
            return item
        }
        add("喝水提醒", #selector(toggle)).state = schedule.enabled ? .on : .off
        if let due {
            let date = Calendar.current.isDateInToday(due) ? "今天" : Dates.label(due)
            add("下次提醒　" + date + " " + Dates.time(due), nil)
        }
        menu.addItem(.separator())
        let intervals = [30, 45, 60, 90, 120]
        for minutes in intervals {
            let item = add("每 \(minutes) 分钟", #selector(chooseInterval(_:)))
            item.tag = minutes
            item.state = minutes == schedule.minutes ? .on : .off
        }
        let custom = intervals.contains(schedule.minutes) ? "" : "（\(schedule.minutes) 分钟）"
        add("自定义间隔" + custom + "…", #selector(configure)).state = custom.isEmpty ? .off : .on
        func time(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
        let hours = schedule.start == schedule.end ? "全天" : time(schedule.start) + " – " + time(schedule.end)
        add("提醒时段　" + hours + "…", #selector(configure))
        menu.addItem(.separator())
        add("立即提醒一次", #selector(show)).isEnabled = schedule.enabled
        return menu
    }
    @objc private func toggle() {
        var value = schedule
        value.enabled.toggle()
        apply(value)
    }
    @objc private func chooseInterval(_ sender: NSMenuItem) {
        var value = schedule
        value.minutes = sender.tag
        value.enabled = true
        apply(value)
    }
    @objc private func configure() {
        let alert = NSAlert()
        alert.messageText = "喝水提醒"
        alert.informativeText = "记下喝水后重新计时。开始和结束相同表示全天提醒，也可以设置跨夜时段。"
        let form = WaterSettings(schedule)
        alert.accessoryView = form
        alert.addButton(withTitle: "保存并开启")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = form.minutes
        NSApp.activate()
        while alert.runModal() == .alertFirstButtonReturn {
            if let value = form.value() {
                apply(value)
                return
            }
            alert.informativeText = "请输入 1 到 1440 之间的整数分钟。"
            form.minutes.selectText(nil)
        }
    }
}

@MainActor
final class WaterSettings: NSView {
    let minutes = NSTextField()
    let from = NSDatePicker()
    let to = NSDatePicker()

    init(_ value: WaterSchedule) {
        super.init(frame: NSRect(x: 0, y: 0, width: 298, height: 94))
        func label(_ text: String, x: CGFloat, y: CGFloat) {
            let field = NSTextField(labelWithString: text)
            field.sizeToFit()
            field.frame.origin = NSPoint(x: x, y: y)
            addSubview(field)
        }
        label("每隔", x: 3, y: 63)
        minutes.frame = NSRect(x: 52, y: 59, width: 82, height: 25)
        minutes.stringValue = String(value.minutes)
        minutes.setAccessibilityLabel("提醒间隔，单位分钟")
        minutes.maximumNumberOfLines = 1
        addSubview(minutes)
        label("分钟提醒一次", x: 143, y: 63)
        label("从", x: 3, y: 18)
        label("到", x: 153, y: 18)
        for (picker, time, x) in [(from, value.start, 49), (to, value.end, 187)] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = .hourMinute
            picker.locale = Locale(identifier: "zh_CN")
            picker.frame = NSRect(x: x, y: 10, width: 106, height: 30)
            picker.dateValue = Calendar.current.date(
                from: DateComponents(
                    year: 2001, month: 1, day: 15,
                    hour: time / 60, minute: time % 60))!
            picker.setAccessibilityLabel(picker === from ? "开始提醒" : "结束提醒")
            addSubview(picker)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func value() -> WaterSchedule? {
        let raw =
            minutes.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? ""
        guard let interval = Int(raw), WaterSchedule.intervalRange.contains(interval) else { return nil }
        func time(_ picker: NSDatePicker) -> Int {
            let parts = Dates.parts(picker.dateValue)
            return parts.hour! * 60 + parts.minute!
        }
        var result = WaterSchedule()
        result.minutes = interval
        result.start = time(from)
        result.end = time(to)
        return result
    }
}

@MainActor
final class WaterBanner: CanvasView {
    let drink = ActionButton("喝了，记录一次")
    let later = ActionButton("10 分钟后再提醒")
    let close = iconButton("xmark", "跳过这次提醒")
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 332, height: 132))
        appearance = NSAppearance(named: .aqua)
        drink.frame = NSRect(x: 88, y: 81, width: 99, height: 34)
        drink.paint = { r, hover in
            box(r, 11, hover ? .accent : .ink)
            text("喝了 +1", r, 13, .semibold, .white, .center)
        }
        later.frame = NSRect(x: 196, y: 81, width: 113, height: 34)
        later.paint = { r, hover in
            box(r, 11, hover ? .white : .white.withAlphaComponent(0.73))
            text("10 分钟后", r, 13, .medium, .ink, .center)
        }
        close.frame = NSRect(x: 293, y: 9, width: 30, height: 30)
        for button in [drink, later, close] { addSubview(button) }
        setAccessibilityLabel("Life Partner 喝水提醒")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        box(bounds.insetBy(dx: 1, dy: 1), 21, Kind.water.tint, border: NSColor.white.withAlphaComponent(0.75))
        Buddy.drop.draw(NSRect(x: 9, y: 24, width: 72, height: 72), decorated: true)
        text("休息一下，喝口水吧", NSRect(x: 89, y: 16, width: 199, height: 29), 17, .bold)
        text("放松一下肩膀，给自己充充电。", NSRect(x: 89, y: 47, width: 225, height: 21), 12, .regular, .muted)
    }
}
