import AppKit
import BuddyCore

/// This short-lived AppKit surface is released on close. The guide and the module
/// manager share the same catalog and apply exactly the same policy transition.
@MainActor
final class WelcomeView: CanvasView {
    enum Lesson: Int, CaseIterable {
        case hold, file, capture
        var icon: String {
            switch self {
            case .hold: "hand.tap"
            case .file: "doc.on.doc"
            case .capture: "viewfinder"
            }
        }
        var title: String {
            switch self {
            case .hold: "长按，叫出轮盘"
            case .file: "拖一个文件给小青"
            case .capture: "双击，试试截图"
            }
        }
        var hint: String {
            switch self {
            case .hold: "按住小青，滑到一个工具上再松手。"
            case .file: "把左下方的示例文件拖到小青身上。"
            case .capture: "双击小青，用示例图体验真实编辑器。"
            }
        }
    }
    unowned let app: AppDelegate
    let firstRun: Bool
    private(set) var practicing: Bool
    private(set) var selected: WorkspacePreset
    private(set) var completed = Set<Lesson>()
    private(set) var choices = [WorkspacePreset: ActionButton]()
    private(set) var lessons = [Lesson: ActionButton]()
    private let changeLayout = NSButton(checkboxWithTitle: "同时替换快记卡片和顺序", target: nil, action: nil)
    let next = WelcomeButton("继续")
    let skip = WelcomeButton("直接使用")
    let field: PracticeField
    private var applied = false
    private var primary: String {
        if practicing { return app.workbench.windows["modules"] == nil ? "进入菜单栏" : "完成练习" }
        return firstRun ? "试试小青" : "应用预设"
    }
    private var secondary: String { practicing ? "返回预设" : firstRun ? "直接使用" : "只看练习" }
    private var hint = ""
    private let x: CGFloat = 366
    private let width: CGFloat = 358

    init(_ app: AppDelegate, firstRun: Bool, practice: Bool) {
        self.app = app
        self.firstRun = firstRun
        self.practicing = practice
        self.selected = WorkspacePreset.matching(app.modules.policy) ?? .light
        self.field = PracticeField(app)
        super.init(frame: NSRect(x: 0, y: 0, width: 754, height: 486))
        appearance = NSAppearance(named: .aqua)
        wantsLayer = true
        field.wantsLayer = true
        addSubview(field)
        field.done = { [weak self] lesson, note in
            guard let self else { return }
            if let lesson { completed.insert(lesson) }
            hint = note
            update()
        }
        for (index, preset) in WorkspacePreset.allCases.enumerated() {
            let button = WelcomeButton(preset.title + "，" + preset.summary)
            button.frame = .init(x: x, y: 103 + CGFloat(index) * 68, width: width, height: 61)
            button.paint = { [weak self] r, hover in
                let chosen = self?.selected == preset
                Self.card(
                    r, hover, chosen, symbolName: preset.symbol, title: preset.title,
                    subtitle: preset.summary, detail: "\(preset.modules.count) 项")
            }
            button.actionBlock = { [weak self] in
                self?.selected = preset
                self?.update()
            }
            choices[preset] = button
            addSubview(button)
        }
        for lesson in Lesson.allCases {
            let button = WelcomeButton(lesson.title + "，" + lesson.hint)
            button.frame = .init(x: x, y: 112 + CGFloat(lesson.rawValue) * 83, width: width, height: 74)
            button.paint = { [weak self] r, hover in
                let done = self?.completed.contains(lesson) == true
                Self.card(
                    r, hover, done, symbolName: lesson.icon, title: lesson.title,
                    subtitle: lesson.hint, detail: nil)
            }
            button.actionBlock = { [weak self] in self?.field.demonstrate(lesson) }
            lessons[lesson] = button
            addSubview(button)
        }
        for button in Array(choices.values) + Array(lessons.values) + [next, skip] {
            button.wantsLayer = true
        }
        changeLayout.frame = NSRect(x: x, y: 380, width: width, height: 22)
        changeLayout.font = font(12)
        addSubview(changeLayout)
        next.frame = NSRect(x: x + width - 148, y: 420, width: 148, height: 42)
        next.paint = { [weak self] r, hover in
            guard let self else { return }
            box(r, 14, hover ? NSColor(0x104632) : .accent)
            text(primary, .init(x: 9, y: 0, width: 111, height: r.height), 14, .semibold, .white, .center)
            symbol("arrow.right", .init(x: r.maxX - 38, y: 0, width: 22, height: r.height), 13, .white, .semibold)
        }
        next.actionBlock = { [weak self] in self?.advance() }
        next.keyEquivalent = "\r"
        addSubview(next)
        skip.frame = NSRect(x: x, y: 420, width: 101, height: 42)
        skip.paint = { [weak self] r, hover in
            if hover { box(r, 12, .paper) }
            text(self?.secondary ?? "", r, 13, .medium, .muted, .center)
        }
        skip.actionBlock = { [weak self] in self?.alternate() }
        addSubview(skip)
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func card(
        _ r: NSRect, _ hover: Bool, _ chosen: Bool, symbolName: String,
        title: String, subtitle: String, detail: String?
    ) {
        box(
            r.insetBy(dx: 1, dy: 1), 15, chosen ? NSColor(0xE8F7EF) : hover ? NSColor(0xF4F9F6) : .white,
            border: chosen ? NSColor(0x23966B) : hover ? NSColor(0x9ACBB7) : .line)
        let icon = NSRect(x: 14, y: r.midY - 18, width: 36, height: 36)
        box(icon, 12, chosen ? NSColor(0xCCEFDB) : NSColor(0xEFF4F1))
        symbol(symbolName, icon, 16, chosen ? .accent : NSColor(0x476558), .medium)
        text(title, .init(x: 62, y: r.midY - 21, width: 183, height: 21), 14, .semibold)
        if let detail {
            text(detail, .init(x: 110, y: r.midY - 20, width: 64, height: 20), 11, .medium, .muted)
        }
        text(subtitle, .init(x: 62, y: r.midY + 1, width: 250, height: 20), 12, .regular, .muted, .left, fit: true)
        let mark = chosen ? "checkmark.circle.fill" : detail == nil ? "play.circle" : "circle"
        symbol(
            mark, NSRect(x: r.maxX - 41, y: r.midY - 13, width: 26, height: 26), 17,
            chosen ? .accent : NSColor(0x96ABA3))
    }

    private func update() {
        for (preset, button) in choices {
            button.isHidden = practicing
            button.setAccessibilityValue(selected == preset)
            button.needsDisplay = true
        }
        for (lesson, button) in lessons {
            button.isHidden = !practicing
            button.setAccessibilityValue(completed.contains(lesson))
            button.needsDisplay = true
        }
        if field.practice != practicing { field.practice = practicing }
        changeLayout.isHidden = practicing || (firstRun && !applied)
        for (button, title) in [(next, primary), (skip, secondary)] {
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.needsDisplay = true
        }
        needsDisplay = true
    }
    private func apply() -> Bool {
        let fresh = firstRun && !applied
        guard app.modules.use(selected, replaceTiles: fresh || changeLayout.state == .on, firstRun: fresh) else {
            return false
        }
        applied = true
        return true
    }
    private func advance() {
        if practicing {
            finish()
        } else if apply() {
            if firstRun {
                practicing = true
                update()
            } else {
                window?.close()
            }
        }
    }
    private func alternate() {
        if !practicing && firstRun {
            if apply() { finish() }
        } else {
            practicing.toggle()
            update()
        }
    }
    private func finish() {
        window?.close()
        if app.workbench.windows["modules"] == nil && app.popover?.isShown != true { app.toggleMenu() }
    }
    func stop() { field.stop() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { renderBitmapLayer(self, paint: drawContent) }
    override func draw(_ dirtyRect: NSRect) { drawContent() }
    private func drawContent() {
        NSColor.white.setFill()
        bounds.fill()

        let title = practicing ? "试试这三个动作" : firstRun ? "今天，怎么陪你？" : "选择一套预设"
        text(title, .init(x: x, y: 25, width: width, height: 38), 25, .bold)
        let intro =
            practicing
            ? "可以直接在左侧练习，也可以点下方卡片。"
            : firstRun
                ? "先选一套常用工具，之后可以随时调整。"
                : "当前为「" + (WorkspacePreset.matching(app.modules.policy)?.title ?? "自定义") + "」。只切换模块，保留个人设置。"
        text(intro, .init(x: x, y: 63, width: width, height: 22), 13, .regular, .muted, .left, fit: true)
        if practicing {
            text(
                hint.isEmpty ? "练习不截取真实屏幕，也不会读取你的文件。" : hint,
                NSRect(x: x, y: 376, width: width, height: 25), 12, .medium, .accent, .left, fit: true)
        } else if changeLayout.isHidden {
            let note = selected == .full ? "应用前会再次确认鼠标侧键和防休眠设置。" : "权限在使用相关工具时单独询问。"
            text(note, .init(x: x, y: 378, width: width, height: 24), 12, .regular, .muted, .left, fit: true)
        }
    }
}
