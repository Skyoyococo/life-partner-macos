import AppKit
import BuddyCore

@MainActor final class HandPanel: CanvasView {
    private let shapes = HandShape.allCases.filter { $0 != .palm }
    private let motions = HandMotion.allCases
    private let actions = RemoteAction.allCases
    private let sensitivities = HandSettings.Sensitivity.allCases
    private(set) var rows = [(shape: NSPopUpButton, motion: NSPopUpButton, action: NSPopUpButton)]()
    private let sensitivity = NSPopUpButton()
    private let duration = NSPopUpButton()
    private let feedback = NSButton(checkboxWithTitle: "桌宠气泡反馈", target: nil, action: nil)
    let reset = ActionButton("恢复默认")
    let practice = ActionButton("试手势")
    let start = ActionButton("开始遥控")
    let hide = ActionButton("收起面板")
    private var editors = [NSControl]()
    private var status = ""
    private var detail = ""
    private var badge = ""
    private var isError = false
    private var active = false
    private var trial = false
    private var lastShape: HandShape?
    var changed: (HandSettings) -> Void = { _ in }

    init(settings: HandSettings) {
        super.init(frame: NSRect(x: 0, y: 0, width: 520, height: 612))
        appearance = NSAppearance(named: .aqua)
        func prepare(_ popup: NSPopUpButton, _ titles: [String], _ name: String, _ x: Int, _ y: Int, _ w: Int) {
            popup.frame = NSRect(x: x, y: y, width: w, height: 28)
            popup.addItems(withTitles: titles)
            popup.font = font(13, .medium)
            popup.setAccessibilityLabel(name)
            popup.target = self
            popup.action = #selector(edit)
            addSubview(popup)
            editors.append(popup)
        }
        for i in settings.bindings.indices {
            let y = 177 + i * 39
            let row = (NSPopUpButton(), NSPopUpButton(), NSPopUpButton())
            prepare(row.0, shapes.map(\.title), "手势 \(i+1) 手型", 52, y, 177)
            prepare(row.1, motions.map(\.rawValue), "手势 \(i+1) 方向", 236, y, 91)
            prepare(row.2, actions.map(\.rawValue), "手势 \(i+1) 操作", 350, y, 140)
            rows.append(row)
        }
        prepare(sensitivity, sensitivities.map(\.rawValue), "识别灵敏度", 96, 423, 115)
        prepare(duration, HandSettings.durations.map { "\($0) 分钟" }, "自动关闭摄像头", 371, 423, 124)
        feedback.frame = NSRect(x: 26, y: 460, width: 182, height: 26)
        feedback.font = font(13, .medium)
        feedback.target = self
        feedback.action = #selector(edit)
        editors.append(feedback)
        addSubview(feedback)
        reset.frame = NSRect(x: 395, y: 459, width: 100, height: 28)
        reset.paint = { [weak self] r, hover in
            if hover { box(r, 9, .line) }
            text("恢复默认", r, 13, .medium, self?.active == true ? .muted : .accent, .right)
        }
        reset.actionBlock = { [weak self] in
            self?.load(HandSettings())
            self?.edit()
        }
        hide.frame = NSRect(x: 24, y: 548, width: 105, height: 42)
        hide.paint = { r, hover in
            if hover { box(r, 11, .line) }
            symbol("chevron.down", NSRect(x: 0, y: 0, width: 29, height: 42), 11, .muted)
            text("收起面板", NSRect(x: 29, y: 0, width: 76, height: 42), 14, .medium, .muted)
        }
        practice.frame = NSRect(x: 235, y: 548, width: 108, height: 42)
        practice.paint = { [weak self] r, hover in
            box(r, 13, hover ? NSColor(0xC9E9D6) : NSColor(0xE0F1E6))
            text("试手势", r, 14, .semibold, self?.practice.isEnabled == true ? .accent : .muted, .center)
        }
        start.frame = NSRect(x: 353, y: 548, width: 143, height: 42)
        start.paint = { [weak self] r, hover in
            guard let self else { return }
            let base: NSColor = self.active ? NSColor(0xAD4436) : .ink
            box(r, 13, self.start.isEnabled ? base.withAlphaComponent(hover ? 0.86 : 1) : .muted)
            symbol(
                self.active ? "stop.fill" : "hand.raised.fill", NSRect(x: 12, y: 0, width: 32, height: 42), 14,
                .white)
            text(self.active ? "停止并关闭" : "开始遥控", NSRect(x: 46, y: 0, width: 90, height: 42), 14, .semibold, .white)
        }
        for button in [hide, reset, practice, start] { addSubview(button) }
        load(settings)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func load(_ value: HandSettings) {
        for (row, binding) in zip(rows, value.bindings) {
            row.shape.selectItem(withTitle: binding.shape.title)
            row.motion.selectItem(at: motions.firstIndex(of: binding.motion)!)
            row.action.selectItem(withTitle: binding.action.rawValue)
        }
        sensitivity.selectItem(withTitle: value.sensitivity.rawValue)
        duration.selectItem(withTitle: "\(value.minutes) 分钟")
        feedback.state = value.feedback ? .on : .off
    }

    @objc func edit() {
        guard !active else { return }
        var value = HandSettings()
        value.bindings = rows.map {
            HandBinding(
                shapes[$0.shape.indexOfSelectedItem], motions[$0.motion.indexOfSelectedItem],
                actions[$0.action.indexOfSelectedItem])
        }
        value.sensitivity = sensitivities[sensitivity.indexOfSelectedItem]
        value.minutes = HandSettings.durations[duration.indexOfSelectedItem]
        value.feedback = feedback.state == .on
        changed(value)
    }

    func update(mode: HandRemote.Mode?, error: String? = nil, blocked: Bool = false) {
        active = mode != nil
        trial = mode == .practice
        for row in rows {
            let exits = row.action.titleOfSelectedItem == RemoteAction.stop.rawValue
            row.motion.item(at: 0)?.title = exits ? "保持 1.2s" : HandMotion.hold.rawValue
        }
        for control in editors { control.isEnabled = !active }
        reset.isEnabled = !active
        practice.isHidden = active
        practice.isEnabled = !blocked
        hide.isHidden = !active || trial
        start.isEnabled = active || !blocked
        let label = active ? "停止并关闭摄像头" : "开始遥控"
        start.setAccessibilityLabel(label)
        start.toolTip = label
        start.needsDisplay = true
        badge = trial ? "练习中" : active ? "遥控中" : "摄像头已关闭"
        isError = error != nil
        display(
            error ?? (active ? "正在启动摄像头…" : "张开手掌，保持 0.6 秒唤醒"),
            blocked
                ? "请修改冲突的设置，或点「恢复默认」。"
                : error != nil ? "解决后，可重新点「试手势」或「开始遥控」。" : active ? "仅使用 Mac 内置摄像头" : "手掌朝向镜头，指尖朝上。完成动作后再次张掌复位。")
    }

    func display(_ headline: String, _ subtitle: String, shape: HandShape? = nil) {
        guard status != headline || detail != subtitle || shape != lastShape else { return }
        status = headline
        detail = subtitle
        lastShape = shape
        setAccessibilityLabel(headline + "。" + subtitle)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.paper.setFill()
        bounds.fill()
        text("手势遥控", NSRect(x: 86, y: 5, width: 165, height: 37), 17, .bold)
        let color: NSColor = isError ? NSColor(0xA34829) : trial ? NSColor(0x7253A8) : .accent
        let badgeWidth: CGFloat = active ? 74 : 118
        let badgeX = bounds.width - 24 - badgeWidth
        box(
            NSRect(x: badgeX, y: 12, width: badgeWidth, height: 24), 12,
            active ? color.withAlphaComponent(0.10) : .line)
        box(NSRect(x: badgeX + 12, y: 21, width: 6, height: 6), 3, active ? color : .muted)
        text(
            badge, NSRect(x: badgeX + 24, y: 12, width: badgeWidth - 26, height: 24), 12, .medium,
            active ? color : .muted)
        box(
            NSRect(x: 22, y: 49, width: 476, height: 79), 19,
            isError ? NSColor(0xFFE6D7) : trial ? NSColor(0xEDE8FC) : NSColor(0xDEF2E5))
        let icon = NSRect(x: 36, y: 65, width: 47, height: 47)
        box(icon, 15, NSColor.white.withAlphaComponent(0.85))
        let sign: String =
            switch lastShape {
            case .fist: "hand.raised.fist.fill"
            case .index: "hand.point.up.fill"
            case .pair: "hand.wave.fill"
            default: "hand.raised.fill"
            }
        symbol(isError ? "exclamationmark.triangle.fill" : sign, icon, 23, color)
        text(status, NSRect(x: 96, y: 62, width: 389, height: 26), 16, .bold, .ink, .left, fit: true)
        text(detail, NSRect(x: 96, y: 89, width: 389, height: 24), 12, .medium, color, .left, fit: true)
        for (x, title) in [(55, "伸出的手指（忽略拇指）"), (240, "动作"), (354, "控制 Mac")] {
            text(title, NSRect(x: x, y: 139, width: 180, height: 25), 12, .semibold, .muted)
        }
        box(NSRect(x: 22, y: 166, width: 476, height: 242), 16, .white, border: .line)
        for i in rows.indices {
            let y = 177 + 39 * i
            text("\(i + 1)", NSRect(x: 28, y: y, width: 22, height: 26), 12, .semibold, .muted, .center)
            symbol("arrow.right", NSRect(x: 326, y: y, width: 22, height: 26), 11, .muted)
            if i > 0 { box(NSRect(x: 34, y: y - 7, width: 451, height: 1), 0, .line) }
        }
        text("灵敏度", NSRect(x: 26, y: 422, width: 65, height: 28), 13, .medium)
        text("自动关闭摄像头", NSRect(x: 266, y: 422, width: 103, height: 28), 13, .medium)
        box(NSRect(x: 24, y: 493, width: 472, height: 1), 0, .line)
        let tip =
            trial
            ? "练习只显示识别结果，不会控制电脑。停止后可以修改手势。"
            : active ? "收起后继续识别。点菜单栏的手掌可停止，关窗也会关闭摄像头。" : "试手势只显示识别结果。画面仅在本机处理，不录制、不上传。"
        text(tip, NSRect(x: 25, y: 503, width: 469, height: 29), 12, .medium, .muted, .left, fit: true)
        if !active {
            text("设置自动保存", NSRect(x: 26, y: 548, width: 164, height: 42), 12, .medium, .muted)
        }
    }
}
