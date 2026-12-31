import AppKit
import BuddyCore

@MainActor
final class Dashboard: CanvasView {
    unowned let app: AppDelegate
    let packButton: PackButton
    let bell: ActionButton
    let tools = toolboxButton()
    let goalButton: ActionButton
    let lastSmoke = LastTimeButton()
    let cards = Kind.allCases.map { RecordCard($0, compact: false) }
    let trend = TrendView()
    let history = HistoryView()
    let menuButton = iconButton("ellipsis.circle", "更多选项")
    let undoButton = iconButton("arrow.uturn.backward", "撤销上一次操作  ⌘Z")
    let back = iconButton("chevron.left", "前一天")
    let forward = iconButton("chevron.right", "后一天")
    let dateLabel = ActionButton("选择日期")
    let toToday = ActionButton("回到今天")
    private var calendarPopover: NSPopover?
    private var date = Date()
    private var followsToday = true
    var day: Date { followsToday ? Date() : date }

    init(_ app: AppDelegate) {
        self.app = app
        packButton = PackButton(app)
        bell = app.reminders.makeButton()
        goalButton = app.smokingGoal.makeButton(compact: false)
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: 673))
        appearance = NSAppearance(named: .aqua)
        canDrawSubviewsIntoLayer = true
        for (i, card) in cards.enumerated() {
            card.actionBlock = { [weak self] in self?.record(Kind.allCases[i]) }
            addSubview(card)
        }
        packButton.edit = { [weak self] in self?.editPack($0) }
        addSubview(packButton)
        addSubview(goalButton)
        lastSmoke.actionBlock = { [weak self] in
            guard let self else { return }
            self.app.editLastSmoke(on: self.day) { self.openEditor(kind: .smoking, previous: $0) }
        }
        addSubview(lastSmoke)
        addSubview(bell)
        tools.actionBlock = { [weak app] in app?.openToolbox() }
        addSubview(tools)
        trend.reload = { [weak app] in app?.refresh() }
        history.sentence.actionBlock = { [weak self] in
            guard let self else { return }
            self.app.workbench.quickLog.show(day: self.day)
        }
        history.add.actionBlock = { [weak self] in self?.openEditor(kind: .water) }
        history.edit = { [weak self] entry in self?.openEditor(kind: entry.kind, previous: entry) }
        menuButton.actionBlock = { [weak self] in
            guard let self else { return }
            self.app.options(from: self.menuButton)
        }
        undoButton.actionBlock = { [weak app] in app?.undoRecord() }
        back.actionBlock = { [weak self] in self?.offset(-1) }
        forward.actionBlock = { [weak self] in self?.offset(1) }
        dateLabel.actionBlock = { [weak self] in self?.pickDate() }
        dateLabel.paint = { [weak self] r, hovered in
            guard let self else { return }
            if hovered { box(r, 9, .paper) }
            let day = self.day
            let prefix = self.followsToday ? "今天 · " : "\(Dates.parts(day).year!)年"
            text(prefix + Dates.label(day), r, 14, .semibold, .ink, .center, fit: true)
        }
        toToday.actionBlock = { [weak self] in self?.select(Date()) }
        toToday.paint = { r, hovered in
            if hovered { box(r, 10, .line) }
            text("回到今天", r, 13, .semibold, .accent, .center)
        }
        for item in [trend, history, menuButton, undoButton, back, forward, dateLabel, toToday] as [NSView] {
            addSubview(item)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh() throws {
        if day > Date() || Calendar.current.isDateInToday(date) { followsToday = true }
        let current = day
        let days = try app.ledger.days(ending: current, count: trend.count)
        trend.days = days
        packButton.refresh()
        lastSmoke.update(days.last?.latest[.smoking])
        for card in cards { card.update(days.last ?? Day(current)) }
        history.sentence.isHidden = !app.modules.allows(.quickLog)
        history.today = followsToday
        history.entries = try app.ledger.entries(on: current)
        forward.isEnabled = !followsToday
        toToday.isHidden = followsToday
        undoButton.isEnabled = app.ledger.canUndo
        dateLabel.needsDisplay = true
        dateLabel.setAccessibilityLabel("选择日期，\(Dates.label(current)) \(Dates.weekday(current))")
        needsDisplay = true
    }

    private func offset(_ delta: Int) {
        if let new = Calendar.current.date(byAdding: .day, value: delta, to: day) { select(new) }
    }
    func select(_ day: Date) {
        date = min(day, Date())
        followsToday = Calendar.current.isDateInToday(date)
        app.finishPendingCount()
        app.refresh()
    }

    func pickDate() {
        let popover = NSPopover()
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.locale = Locale(identifier: "zh_CN")
        picker.dateValue = day
        picker.maxDate = Date()
        picker.target = self
        picker.action = #selector(picked)
        picker.sizeToFit()
        let vc = NSViewController()
        let frame = NSRect(x: 0, y: 0, width: picker.bounds.width + 28, height: picker.bounds.height + 24)
        vc.view = NSView(frame: frame)
        picker.frame.origin = NSPoint(x: 14, y: 12)
        vc.view.addSubview(picker)
        popover.contentViewController = vc
        popover.behavior = .transient
        popover.show(relativeTo: dateLabel.bounds, of: dateLabel, preferredEdge: .maxY)
        calendarPopover = popover
    }
    @objc private func picked(_ picker: NSDatePicker) {
        calendarPopover?.performClose(nil)
        calendarPopover = nil
        select(picker.dateValue)
    }

    func record(_ kind: Kind) {
        guard window?.attachedSheet == nil else { return }
        if kind == .expense {
            openEditor(kind: kind)
        } else {
            app.recordCount(cards[kind.rawValue], on: followsToday ? nil : date)
        }
    }

    private func panel(_ editor: NSView) -> NSPanel {
        let sheet = NSPanel(
            contentRect: editor.bounds, styleMask: [.titled, .fullSizeContentView], backing: .buffered,
            defer: false)
        sheet.titleVisibility = .hidden
        sheet.titlebarAppearsTransparent = true
        sheet.isReleasedWhenClosed = false
        sheet.appearance = appearance
        sheet.contentView = editor
        return sheet
    }

    private func editPack(_ previous: SmokePack?) {
        guard let window, window.attachedSheet == nil else { return }
        let editor = PackEditor(app, previous: previous, quick: false)
        let sheet = panel(editor)
        editor.onCancel = { [weak sheet] in
            if let sheet { sheet.sheetParent?.endSheet(sheet) }
        }
        window.beginSheet(sheet)
        sheet.makeFirstResponder(editor.fields.brand)
    }

    func openEditor(kind: Kind, previous: Entry? = nil) {
        guard let window, window.attachedSheet == nil else { return }
        let editor = EntryEditor(
            quick: false, kind: kind, date: previous?.date ?? day, previous: previous, packs: app.packs)
        let sheet = panel(editor)
        editor.onCancel = { [weak sheet] in
            if let sheet { sheet.sheetParent?.endSheet(sheet) }
        }
        editor.onDelete = { [weak self, weak editor] entry in
            editor?.onCancel()
            self?.app.delete(entry)
        }
        editor.onSave = { [weak self, weak editor] entry in
            guard let self else { return }
            editor?.onCancel()
            self.date = entry.date
            self.followsToday = Calendar.current.isDateInToday(entry.date)
            self.app.save(entry, editing: previous != nil)
        }
        window.beginSheet(sheet)
        editor.focus()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let pad: CGFloat = 28
        let gap: CGFloat = 12
        let cardWidth = (w - pad * 2 - CGFloat(cards.count - 1) * gap) / CGFloat(cards.count)
        let height = min(224, max(182, round(bounds.height * 0.3)))
        for (i, card) in cards.enumerated() {
            card.frame =
                NSRect(x: pad + CGFloat(i) * (cardWidth + gap), y: 113, width: cardWidth, height: height).integral
        }
        let smoke = cards[Kind.smoking.rawValue].frame
        lastSmoke.frame = NSRect(x: smoke.maxX - 72, y: smoke.minY + 12, width: 61, height: 26)
        goalButton.frame = NSRect(x: smoke.minX + 54, y: smoke.minY + 12, width: 26, height: 26)
        packButton.frame = NSRect(x: smoke.minX + 11, y: smoke.maxY - 42, width: smoke.width - 22, height: 30)
        let top = height + 133
        let left = round((w - pad * 2 - 18) * 0.57)
        trend.frame = NSRect(x: pad, y: top, width: left, height: bounds.height - top - pad)
        history.frame = NSRect(
            x: trend.frame.maxX + 18, y: top, width: w - trend.frame.maxX - 18 - pad, height: trend.frame.height)
        menuButton.frame = NSRect(x: w - pad - 34, y: 52, width: 34, height: 34)
        undoButton.frame = menuButton.frame.offsetBy(dx: -39, dy: 0)
        bell.frame = menuButton.frame.offsetBy(dx: -78, dy: 0)
        tools.frame = NSRect(x: menuButton.frame.minX - 181, y: 52, width: 91, height: 34)
        forward.frame = menuButton.frame.offsetBy(dx: -231, dy: 0)
        dateLabel.frame = NSRect(x: forward.frame.minX - 138, y: 52, width: 138, height: 34)
        back.frame = forward.frame.offsetBy(dx: -172, dy: 0)
        toToday.frame = NSRect(x: back.frame.minX - 86, y: 52, width: 74, height: 34)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.paper.setFill()
        bounds.fill()
        text("Life Partner", NSRect(x: 0, y: 2, width: bounds.width, height: 26), 14, .bold, .muted, .center)
        QingBrand.draw(NSRect(x: 23, y: 36, width: 67, height: 67))
        let current = day
        let message = followsToday ? Dates.greeting(current) : "回顾这一天"
        text(
            Dates.weekday(current) + "，" + message,
            NSRect(x: 101, y: 43, width: (followsToday ? back.frame.minX : toToday.frame.minX) - 115, height: 50),
            26, .bold, .ink, .left, fit: true)
        box(NSRect(x: back.frame.minX - 3, y: 49, width: 212, height: 40), 13, .white, border: .line)
    }
}
