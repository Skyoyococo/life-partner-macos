import AppKit
import BuddyCore

@MainActor
final class QuickView: CanvasView {
    static let panelHeight: CGFloat = 478
    unowned let app: AppDelegate
    let packButton: PackButton
    let bell: ActionButton
    let camera = iconButton("camera", "截图")
    let tools = toolboxButton()
    let customize = iconButton("slider.horizontal.3", "自定义快记面板")
    private(set) var layoutEditor: QuickLayoutEditor?
    private(set) var toolButtons = [String: ActionButton]()
    private let cardScroll = NSScrollView()
    private let grid = CanvasView(frame: .zero)
    private let empty = ActionButton("添加常用卡片")
    private var homeHeight: CGFloat = QuickView.panelHeight
    private(set) var toolboxView: ToolboxView?
    let statusButton: MacStatusButton?
    private(set) var statusPage: MacStatusPage?
    private var showingCards: Bool { !editing && toolboxView == nil && statusPage == nil }
    let goalButton: ActionButton
    let lastSmoke = LastTimeButton()
    var timeEditor: QuickTimeEditor?
    let cards = Kind.allCases.map { RecordCard($0, compact: true) }
    let undoButton = iconButton("arrow.uturn.backward", "撤销上一次操作")
    let stats = ActionButton("查看统计")
    let more = iconButton("ellipsis.circle", "更多选项")
    var editor: EntryEditor?
    var packEditor: PackEditor?
    var editing: Bool { editor != nil || packEditor != nil || timeEditor != nil || layoutEditor != nil }
    var today = Date()

    init(_ app: AppDelegate) {
        self.app = app
        statusButton = app.modules.allows(.macStatus) ? MacStatusButton() : nil
        packButton = PackButton(app)
        bell = app.reminders.makeButton()
        goalButton = app.smokingGoal.makeButton(compact: true)
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: Self.panelHeight))
        appearance = NSAppearance(named: .aqua)
        canDrawSubviewsIntoLayer = true
        cardScroll.hasVerticalScroller = true
        cardScroll.scrollerStyle = .overlay
        cardScroll.drawsBackground = false
        cardScroll.documentView = grid
        addSubview(cardScroll)
        if let statusButton {
            statusButton.actionBlock = { [weak self] in self?.showMacStatus() }
            addSubview(statusButton)
        }
        for card in cards {
            card.actionBlock = { [weak self, kind = card.kind] in self?.record(kind) }
            grid.addSubview(card)
        }
        empty.paint = { r, hover in
            box(r.insetBy(dx: 1, dy: 1), 17, hover ? NSColor(0xE5F2E9) : .white, border: .line)
            symbol("plus.circle", NSRect(x: 97, y: 0, width: 27, height: r.height), 16, .accent)
            text("添加常用卡片", NSRect(x: 130, y: 0, width: 150, height: r.height), 14, .semibold, .accent)
        }
        empty.actionBlock = { [weak self] in self?.showLayoutEditor() }
        grid.addSubview(empty)
        packButton.edit = { [weak self] in self?.editPack($0) }
        grid.addSubview(packButton)
        grid.addSubview(goalButton)
        lastSmoke.actionBlock = { [weak self] in
            guard let self else { return }
            self.app.editLastSmoke(on: self.today) { self.editTime($0) }
        }
        grid.addSubview(lastSmoke)
        customize.frame = NSRect(x: 199, y: 17, width: 34, height: 34)
        customize.actionBlock = { [weak self] in self?.showLayoutEditor() }
        addSubview(customize)
        camera.frame = NSRect(x: 236, y: 17, width: 34, height: 34)
        camera.toolTip = "区域截图　" + app.toolbox.title("area")
        camera.isHidden = !app.toolbox.allowed("area")
        camera.actionBlock = { [weak app] in app?.toolbox.run("area") }
        addSubview(camera)
        bell.frame = NSRect(x: 273, y: 17, width: 34, height: 34)
        addSubview(bell)
        more.frame = NSRect(x: 310, y: 17, width: 34, height: 34)
        more.actionBlock = { [weak self] in
            guard let self else { return }
            self.app.options(from: self.more)
        }
        addSubview(more)
        undoButton.frame = NSRect(x: 16, y: 0, width: 78, height: 36)
        undoButton.paint = { [weak self] r, hover in
            let color: NSColor = self?.undoButton.isEnabled == true ? .muted : NSColor(0xB7BFBA)
            if hover { box(r, 10, .line) }
            symbol("arrow.uturn.backward", NSRect(x: 3, y: 0, width: 25, height: 36), 12, color)
            text("撤销", NSRect(x: 31, y: 0, width: 42, height: 36), 13, .medium, color)
        }
        undoButton.actionBlock = { [weak app] in app?.undoRecord() }
        addSubview(undoButton)
        tools.frame = NSRect(x: 115, y: 0, width: 92, height: 36)
        tools.actionBlock = { [weak self] in self?.showTools() }
        addSubview(tools)
        stats.frame = NSRect(x: 223, y: 0, width: 121, height: 36)
        stats.paint = { r, hover in
            box(r, 12, hover ? .accent : .ink)
            symbol("chart.bar.fill", NSRect(x: 12, y: 0, width: 31, height: 36), 12, .white)
            text("查看统计", NSRect(x: 47, y: 0, width: 68, height: 36), 13, .semibold, .white)
        }
        stats.actionBlock = { [weak app] in app?.openStatistics() }
        addSubview(stats)
        arrangeCards()
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh() throws {
        today = Date()
        let current = try app.ledger.days(ending: today, count: 1)[0]
        for card in cards { card.update(current) }
        packButton.refresh()
        lastSmoke.update(current.latest[.smoking])
        if cards[Kind.smoking.rawValue].isHidden { lastSmoke.isHidden = true }
        undoButton.isEnabled = app.ledger.canUndo
        needsDisplay = true
    }

    func updateStatusSampling() {
        guard let statusButton else { return }
        guard app.quick === self, app.popover?.isShown == true, app.modules.allows(.macStatus),
            !editing, toolboxView == nil
        else {
            statusButton.stop()
            return
        }
        statusButton.start(page: statusPage)
    }

    func showMacStatus() {
        guard showingCards, let statusButton, app.modules.allows(.macStatus) else { return }
        app.finishPendingCount()
        let page = MacStatusPage(source: statusButton)
        page.back.actionBlock = { [weak self] in self?.hideMacStatus() }
        statusPage = page
        presentPage(page)
        window?.makeFirstResponder(page.back)
    }

    func hideMacStatus() {
        guard let statusPage else { return }
        statusPage.removeFromSuperview()
        self.statusPage = nil
        restoreCards()
        window?.makeFirstResponder(statusButton)
    }

    func showTools() {
        guard !editing, toolboxView == nil else { return }
        app.finishPendingCount()
        statusPage?.removeFromSuperview()
        statusPage = nil
        let view = ToolboxView(app.toolbox) { [weak app] tool in
            let location = app?.quick?.toolboxView?.location
            app?.toolbox.configure(tool)
            app?.openToolbox()
            if let location { app?.quick?.toolboxView?.restore(location) }
        }
        view.back.actionBlock = { [weak self] in self?.hideTools() }
        view.widget.actionBlock = { [weak self, weak view] in
            guard let view, let self else { return }
            self.app.toolDesktop.menu().popUp(
                positioning: nil, at: NSPoint(x: 0, y: view.widget.bounds.maxY + 2), in: view.widget)
        }
        toolboxView = view
        presentPage(view)
    }

    func hideTools() {
        guard let toolboxView else { return }
        toolboxView.removeFromSuperview()
        self.toolboxView = nil
        restoreCards()
    }

    func record(_ kind: Kind) {
        guard showingCards else { return }
        if kind != .expense {
            app.recordCount(cards[kind.rawValue])
            return
        }
        app.finishPendingCount()
        let form = EntryEditor(quick: true, kind: .expense, date: Date())
        form.onSave = { [weak self] entry in
            self?.closeEditor()
            self?.app.save(entry)
        }
        form.onCancel = { [weak self] in self?.closeEditor() }
        editor = form
        presentPage(form)
        form.focus()
    }

    private func editPack(_ previous: SmokePack?) {
        let form = PackEditor(app, previous: previous, quick: true)
        form.onCancel = { [weak self] in self?.closeEditor() }
        packEditor = form
        presentPage(form)
        window?.makeFirstResponder(form.fields.brand)
    }

    private func editTime(_ entry: Entry) {
        let form = QuickTimeEditor(entry)
        form.onCancel = { [weak self] in self?.closeEditor() }
        form.onSave = { [weak self] entry in
            self?.closeEditor()
            self?.app.save(entry, editing: true)
        }
        timeEditor = form
        presentPage(form)
        form.input.selectTime()
    }

    private func closeEditor() {
        timeEditor?.removeFromSuperview()
        timeEditor = nil
        packEditor?.removeFromSuperview()
        packEditor = nil
        editor?.removeFromSuperview()
        editor = nil
        restoreCards()
    }

    private func restoreCards() {
        for view in subviews { view.isHidden = false }
        camera.isHidden = !app.toolbox.allowed("area")
        resizePanel(to: homeHeight)
        updateStatusSampling()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        // The live page covers the panel. A second full-size background behind it
        // can allocate additional GPU surfaces for each popover on Retina displays.
        guard statusPage == nil else { return }
        NSColor.paper.setFill()
        bounds.fill()
        guard showingCards else { return }
        QingBrand.draw(NSRect(x: 12, y: 9, width: 48, height: 48))
        let label = Dates.weekday(today)
        text(label, NSRect(x: 66, y: 10, width: 66, height: 25), 17, .bold)
        text(Dates.label(today), NSRect(x: 129, y: 11, width: 120, height: 25), 13, .medium, .muted)
        text(
            Dates.greeting(today), NSRect(x: 66, y: 34, width: 132, height: 20), 12, .regular, .muted, .left,
            fit: true)
    }
}

extension QuickView {
    private func resizePanel(to height: CGFloat) {
        let size = NSSize(width: 360, height: height)
        if frame.size != size { setFrameSize(size) }
        if app.quick === self, app.popover?.contentSize != size { app.popover?.contentSize = size }
    }

    private func presentPage(_ page: NSView) {
        for child in subviews { child.isHidden = true }
        resizePanel(to: page.frame.height)
        addSubview(page)
        updateStatusSampling()
        needsDisplay = true
    }

    func showLayoutEditor() {
        guard !editing, toolboxView == nil else { return }
        app.finishPendingCount()
        statusPage?.removeFromSuperview()
        statusPage = nil
        let page = QuickLayoutEditor(layout: app.quickLayout, model: app.toolbox)
        page.cancel.actionBlock = { [weak self] in self?.endLayoutEdit(save: false) }
        page.done.actionBlock = { [weak self] in self?.endLayoutEdit(save: true) }
        layoutEditor = page
        presentPage(page)
    }

    private func endLayoutEdit(save: Bool) {
        guard let page = layoutEditor else { return }
        page.removeFromSuperview()
        layoutEditor = nil
        if save {
            app.saveQuickLayout(page.draft)
            arrangeCards()
        }
        restoreCards()
    }

    private func arrangeCards() {
        for card in cards { card.isHidden = true }
        for button in toolButtons.values { button.removeFromSuperview() }
        toolButtons.removeAll()
        var display = app.quickLayout
        for tile in display.visible {
            if case .tool(let id) = tile, !app.toolbox.allowed(id) { display.toggle(tile) }
        }
        let rows = display.rows
        empty.isHidden = !rows.isEmpty
        empty.frame = NSRect(x: 14, y: 0, width: 332, height: 78)
        var y: CGFloat = 0
        for row in rows {
            let paired = row.count == 2
            let hasRecord = row.contains {
                if case .record = $0 { return true }
                return false
            }
            let h: CGFloat = hasRecord ? (paired ? 122 : 86) : (paired ? 86 : 68)
            for (column, tile) in row.enumerated() {
                let rect = NSRect(x: 14 + CGFloat(column) * 170, y: y, width: paired ? 162 : 332, height: h)
                switch tile {
                case .record(let kind):
                    let card = cards[kind.rawValue]
                    card.frame = rect
                    card.isHidden = false
                case .tool(let id):
                    guard let i = app.toolbox.items.firstIndex(where: { $0.id == id }) else { continue }
                    let button = toolCard(app.toolbox.items[i], index: i)
                    button.frame = rect
                    toolButtons[id] = button
                    grid.addSubview(button)
                }
            }
            y += h + 8
        }
        let smoking = cards[Kind.smoking.rawValue]
        let top = smoking.frame.minY
        goalButton.frame = NSRect(x: 64, y: top + 9, width: 73, height: 27)
        lastSmoke.frame = NSRect(x: 267, y: top + 9, width: 65, height: 27)
        packButton.frame = NSRect(x: 185, y: top + 45, width: 147, height: 29)
        goalButton.isHidden = smoking.isHidden
        packButton.isHidden = smoking.isHidden
        lastSmoke.isHidden = smoking.isHidden || smoking.value == 0
        let height = rows.isEmpty ? empty.frame.height : y - 8
        // Keep the summary fixed above the footer even when the card list scrolls.
        let extra: CGFloat = statusButton == nil ? 0 : 46
        let visible = min(height, 418 - extra)
        grid.frame = NSRect(x: 0, y: 0, width: 360, height: height)
        cardScroll.frame = NSRect(x: 0, y: 69, width: 360, height: visible)
        cardScroll.contentView.scroll(to: .zero)
        cardScroll.reflectScrolledClipView(cardScroll.contentView)
        statusButton?.frame = NSRect(x: 15, y: 69 + visible + 9, width: 330, height: 38)
        let footer = 69 + visible + 12 + extra
        for button in [undoButton, tools, stats] { button.frame.origin.y = footer }
        homeHeight = footer + 51
        resizePanel(to: homeHeight)
    }

    private func toolCard(_ tool: Tool, index: Int) -> ActionButton {
        let color = toolColors(index)
        let button = ActionButton(tool.title) { [weak app] in app?.toolbox.run(tool.id) }
        button.toolTip = tool.help
        button.paint = { [weak app] r, hover in
            let wide = r.width > 220
            box(r.insetBy(dx: 1, dy: 1), 17, color.tint, border: hover ? color.ink : NSColor(0x2F312C, 0.05))
            let arrow = NSRect(x: r.maxX - 35, y: wide ? r.midY - 12 : 11, width: 24, height: 24)
            if wide || tool.title.count <= 4 { symbol("arrow.up.right", arrow, 13, color.ink, .semibold) }
            let icon = NSRect(x: 14, y: wide ? r.midY - 19 : 12, width: 38, height: 38)
            box(icon, 12, .white.withAlphaComponent(hover ? 1 : 0.8))
            symbol(tool.symbol, icon, 18, color.ink, .semibold)
            let key = app?.toolbox.title(tool.id) ?? "未设置"
            let label = key == "未设置" ? "点按使用" : key
            let titleRect = NSRect(
                x: wide ? 65 : 60, y: wide ? r.midY - 13 : 12, width: wide ? 123 : 84, height: wide ? 26 : 37)
            text(tool.title, titleRect, wide ? 15 : 14, .semibold, .ink, .left, fit: true)
            let keyRect = NSRect(
                x: wide ? 180 : 16, y: wide ? r.midY - 12 : r.height - 32, width: wide ? 108 : 130, height: 23)
            text(label, keyRect, 12, .medium, color.ink, wide ? .right : .left, fit: true)
        }
        return button
    }
}
