import AppKit

@MainActor
final class ToolboxView: CanvasView, NSSearchFieldDelegate {
    let boxModel: Toolbox
    private let configure: (Tool) -> Void
    let back = iconButton("chevron.left", "返回今日记录")
    let modules = ActionButton("模块管理与资源占用")
    let widget = ActionButton("工具箱小组件")
    let search = NSSearchField()
    private let scroll = NSScrollView()
    private let grid = CanvasView(frame: .zero)
    private(set) var tabs = [ToolScope: ActionButton]()
    private var scope = ToolScope.all
    private var previous: (ToolScope, String)?
    struct Location {
        let scope: ToolScope
        let filter: String
        let point: NSPoint
    }
    var location: Location {
        Location(scope: scope, filter: search.stringValue, point: scroll.contentView.bounds.origin)
    }
    func restore(_ location: Location) {
        scope = location.scope
        search.stringValue = location.filter
        reload()
        grid.scroll(location.point)
    }
    private(set) var commands = [String: ActionButton]()
    private(set) var keyButtons = [String: ActionButton]()

    init(_ model: Toolbox, configure: @escaping (Tool) -> Void) {
        boxModel = model
        self.configure = configure
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: QuickView.panelHeight))
        appearance = NSAppearance(named: .aqua)
        back.frame = NSRect(x: 12, y: 14, width: 34, height: 34)
        search.frame = NSRect(x: 150, y: 16, width: 193, height: 30)
        search.placeholderString = "搜索工具或快捷键"
        search.setAccessibilityLabel("搜索工具或快捷键")
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.target = self
        search.action = #selector(reload)
        for (i, type) in ToolScope.allCases.enumerated() {
            let tab = ActionButton(type.rawValue + "工具") { [weak self] in
                guard let self else { return }
                search.stringValue = ""
                scope = type
                reload()
                grid.scroll(.zero)
            }
            tab.frame = NSRect(x: 16 + i * 47, y: 52, width: 45, height: 26)
            tab.paint = { [weak self] r, hover in
                let active = self?.scope == type
                if active || hover { box(r, 9, active ? .accent : NSColor(0xDCEFE5)) }
                text(type.rawValue, r, 12, active ? .bold : .medium, active ? .white : .ink, .center)
            }
            tabs[type] = tab
            addSubview(tab)
        }
        scroll.frame = NSRect(x: 0, y: 85, width: 360, height: bounds.height - 125)
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.documentView = grid
        modules.frame = NSRect(x: 14, y: bounds.height - 36, width: 105, height: 28)
        modules.paint = { r, hover in
            box(r, 9, hover ? NSColor(0xCFEDDC) : NSColor(0xE2F2E9))
            symbol("slider.horizontal.3", NSRect(x: 8, y: 0, width: 20, height: 28), 12, .accent)
            text("模块管理", NSRect(x: 31, y: 0, width: 66, height: 28), 12, .semibold, .accent)
        }
        modules.actionBlock = { [weak model] in model?.run("modules") }
        addSubview(modules)
        widget.frame = NSRect(x: 235, y: bounds.height - 36, width: 110, height: 28)
        widget.paint = { r, hover in
            box(r, 9, hover ? NSColor(0xCFEDDC) : NSColor(0xE2F2E9))
            symbol("rectangle.on.rectangle", NSRect(x: 6, y: 0, width: 21, height: 28), 12, .accent)
            text("桌面小组件", NSRect(x: 30, y: 0, width: 69, height: 28), 12, .semibold, .accent)
            symbol("chevron.down", NSRect(x: 91, y: 0, width: 14, height: 28), 9, .accent)
        }
        for view in [back, search, scroll, widget] as [NSView] { addSubview(view) }
        reload()
    }
    required init?(coder: NSCoder) { fatalError() }

    func controlTextDidChange(_ notification: Notification) { reload() }
    @objc func reload() {
        let filter = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !filter.isEmpty { scope = .all }
        let position = previous?.0 == scope && previous?.1 == filter ? scroll.contentView.bounds.origin : .zero
        previous = (scope, filter)
        for (type, tab) in tabs {
            tab.setAccessibilitySelected(scope == type)
            tab.needsDisplay = true
        }
        for view in grid.subviews { view.removeFromSuperview() }
        commands.removeAll()
        keyButtons.removeAll()
        var y = 0
        for group in boxModel.groups where scope == .all || group.scope == scope {
            let items = group.items.filter {
                boxModel.allowed($0.id)
                    && (filter.isEmpty
                        || [group.title, $0.title, $0.help, boxModel.title($0.id)].joined()
                            .localizedCaseInsensitiveContains(filter))
            }
            guard !items.isEmpty else { continue }
            let label = NSTextField(labelWithString: group.title)
            label.font = font(14, .semibold)
            label.textColor = .ink
            label.frame = NSRect(x: 20, y: y + 5, width: 155, height: 23)
            grid.addSubview(label)
            if let menu = group.menu, let name = group.menuTitle {
                let manager = ActionButton(name())
                manager.frame = NSRect(x: 207, y: y, width: 136, height: 27)
                manager.paint = { r, hover in
                    if hover { box(r, 9, .line) }
                    text(name(), NSRect(x: 0, y: 0, width: 115, height: 27), 12, .medium, .accent, .right)
                    symbol("chevron.down", NSRect(x: 115, y: 0, width: 20, height: 27), 10, .accent)
                }
                manager.actionBlock = { [weak manager] in
                    guard let manager else { return }
                    menu().popUp(positioning: nil, at: NSPoint(x: 0, y: manager.bounds.maxY + 2), in: manager)
                    manager.needsDisplay = true
                }
                grid.addSubview(manager)
            }
            y += 32
            for (i, tool) in items.enumerated() {
                let index = boxModel.items.firstIndex { $0.id == tool.id } ?? 0
                addTool(
                    tool, index: index, x: 16 + (i % 2) * 169, y: y + (i / 2) * 92,
                    wide: i % 2 == 0 && i == items.count - 1)
            }
            y += (items.count + 1) / 2 * 92 + 4
        }
        if commands.isEmpty {
            let empty = NSTextField(labelWithString: "没有匹配的工具")
            empty.frame = NSRect(x: 30, y: 137, width: 300, height: 25)
            empty.font = font(15, .medium)
            empty.textColor = .muted
            empty.alignment = .center
            grid.addSubview(empty)
        }
        grid.frame = NSRect(x: 0, y: 0, width: 360, height: max(Int(scroll.frame.height), y))
        grid.scroll(position)
    }

    private func addTool(_ tool: Tool, index: Int, x: Int, y: Int, wide: Bool) {
        let color = toolColors(index)
        let shortcut = boxModel.title(tool.id)
        let canRestore = boxModel.available(tool.id)
        let button = ActionButton(tool.title) { [weak boxModel] in boxModel?.run(tool.id) }
        button.toolTip = tool.help
        button.frame = NSRect(x: x, y: y, width: wide ? 328 : 159, height: 85)
        button.paint = { r, hover in
            box(r.insetBy(dx: 1, dy: 1), 15, .white, border: hover ? color.ink : .line)
            let badge = NSRect(x: 11, y: 8, width: 34, height: 34)
            box(badge, 11, color.tint)
            symbol(tool.symbol, badge, 16, color.ink, .semibold)
            text(tool.title, NSRect(x: 53, y: 7, width: 97, height: 36), 14, .semibold, .ink, .left, fit: true)
            if wide {
                box(NSRect(x: 160, y: 12, width: 1, height: 61), 0, .line)
                text("桌宠跟随，拦住点击", NSRect(x: 175, y: 9, width: 143, height: 21), 12, .medium)
                text(
                    canRestore ? "再按 \(shortcut) 恢复" : "请先设置可用快捷键", NSRect(x: 175, y: 31, width: 143, height: 21),
                    12, .semibold, .accent, .left, fit: true)
                text("保留桌面，限制切换", NSRect(x: 175, y: 54, width: 143, height: 21), 11, .regular, .muted)
            }
        }
        commands[tool.id] = button
        grid.addSubview(button)
        let key = ActionButton("设置\(tool.title)快捷键，当前\(shortcut)") { [configure] in configure(tool) }
        key.frame = NSRect(x: x + 11, y: y + 47, width: 137, height: 29)
        key.paint = { r, hover in
            box(r, 9, hover ? color.tint : NSColor(0xF5F6F3))
            symbol("keyboard", NSRect(x: 6, y: 0, width: 21, height: 29), 11, .muted)
            text(
                shortcut, NSRect(x: 32, y: 0, width: 84, height: 29), 12, .medium,
                shortcut == "未设置" ? .muted : .ink, .left, fit: true)
            symbol("pencil", NSRect(x: 112, y: 0, width: 20, height: 29), 10, .muted)
        }
        keyButtons[tool.id] = key
        grid.addSubview(key)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.paper.setFill()
        bounds.fill()
        text("工具箱", NSRect(x: 52, y: 13, width: 92, height: 35), 20, .bold)
        text(
            "点键盘改快捷键", NSRect(x: 120, y: bounds.height - 36, width: 112, height: 28), 11, .regular, .muted, .center
        )
    }
}

func toolColors(_ index: Int) -> (tint: NSColor, ink: NSColor) {
    let colors = [
        (0xDDF1FF, 0x277BBE), (0xEAE6FC, 0x7755BE), (0xD8F3DF, 0x227759),
        (0xFFF1BE, 0xA4650C), (0xFFE4D3, 0xB35534), (0xDDF3F2, 0x177C80),
    ]
    let pair = colors[index % colors.count]
    return (NSColor(pair.0), NSColor(pair.1))
}

@MainActor func toolboxButton() -> ActionButton {
    let action = ActionButton("工具箱")
    action.paint = { r, hover in
        box(r, 11, hover ? NSColor(0xD5EBDC) : NSColor(0xE5F2E9))
        symbol("wrench.and.screwdriver", NSRect(x: 10, y: 0, width: 22, height: r.height), 13, .accent)
        text("工具箱", NSRect(x: 36, y: 0, width: 47, height: r.height), 13, .semibold, .accent)
    }
    return action
}
