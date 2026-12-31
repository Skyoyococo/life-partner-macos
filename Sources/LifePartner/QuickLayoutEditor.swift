import AppKit
import BuddyCore

/// Edits a local copy. Dismissing the popover discards unsaved changes.
@MainActor
final class QuickLayoutEditor: CanvasView, NSSearchFieldDelegate {
    let search = NSSearchField()
    private let model: Toolbox
    private(set) var draft: QuickLayout
    let cancel = iconButton("chevron.left", "取消并返回快记")
    let done = ActionButton("完成")
    let standard = ActionButton("恢复默认")
    let work = ActionButton("办公常用")
    private let scroll = NSScrollView()
    private let list = CanvasView(frame: .zero)
    private let marker = NSBox()
    private var dropIndex: Int?
    private let pitch: CGFloat = 48
    private let firstRow: CGFloat = 27
    private(set) var toggles = [QuickTile: ActionButton]()

    init(layout: QuickLayout, model: Toolbox) {
        draft = layout
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: QuickView.panelHeight))
        appearance = NSAppearance(named: .aqua)
        cancel.frame = NSRect(x: 10, y: 12, width: 34, height: 34)
        cancel.keyEquivalent = "\u{1b}"
        search.frame = NSRect(x: 154, y: 14, width: 115, height: 29)
        search.delegate = self
        search.placeholderString = "查找卡片"
        search.setAccessibilityLabel("搜索快记卡片或工具")
        search.target = self
        search.action = #selector(searchNow)
        search.sendsSearchStringImmediately = true
        done.frame = NSRect(x: 278, y: 13, width: 65, height: 33)
        done.keyEquivalent = "\r"
        done.paint = { r, hover in
            box(r, 11, hover ? .accent : .ink)
            text("完成", r, 14, .semibold, .white, .center)
        }
        scroll.frame = NSRect(x: 0, y: 79, width: 360, height: 341)
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.documentView = list
        marker.boxType = .custom
        marker.borderWidth = 0
        marker.fillColor = .accent
        marker.cornerRadius = 1
        for (i, button) in [standard, work].enumerated() {
            let isWork = i == 1
            let title = isWork ? "办公常用" : "恢复默认"
            button.frame = NSRect(x: 16 + i * 168, y: 431, width: 160, height: 33)
            button.paint = { r, hover in
                let ink: NSColor = isWork ? .accent : .ink
                box(
                    r.insetBy(dx: 0.5, dy: 0.5), 11, hover ? .line : isWork ? NSColor(0xE1F2E8) : .white,
                    border: .line)
                symbol(
                    isWork ? "briefcase" : "arrow.counterclockwise", NSRect(x: 31, y: 0, width: 22, height: 33),
                    13, ink)
                text(title, NSRect(x: 59, y: 0, width: 86, height: 33), 13, .semibold, ink)
            }
            button.actionBlock = { [weak self] in
                self?.search.stringValue = ""
                self?.draft.reset(work: isWork)
                self?.reload(top: true)
            }
        }
        work.toolTip = "显示喝水、花钱、区域截图、剪贴板、召唤桌宠和离席守护"
        for view in [cancel, search, done, scroll, standard, work] as [NSView] { addSubview(view) }
        reload(top: true)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.paper.setFill()
        bounds.fill()
        text("自定义快记", NSRect(x: 49, y: 10, width: 104, height: 36), 19, .bold)
        text(
            "拖动排序，点加减号显示或隐藏。历史记录不变。", NSRect(x: 18, y: 49, width: 328, height: 23), 12, .medium, .muted, .left,
            fit: true)
        box(NSRect(x: 17, y: 421, width: 326, height: 1), 0, .line)
    }

    func controlTextDidChange(_ notification: Notification) { searchNow() }
    @objc func searchNow() { reload(top: true) }
    private var query: String { search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ tile: QuickTile) -> Bool {
        if query.isEmpty { return true }
        switch tile {
        case .record(let kind): return kind.name.localizedCaseInsensitiveContains(query)
        case .tool(let id):
            guard let t = model.items.first(where: { $0.id == id }) else { return false }
            return [t.title, t.help, model.title(id)].joined().localizedCaseInsensitiveContains(query)
        }
    }
    private func reload(top: Bool = false) {
        let oldOffset = scroll.contentView.bounds.minY
        for view in list.subviews { view.removeFromSuperview() }
        toggles.removeAll()
        var y: CGFloat = 0
        for (isShown, all) in [(true, draft.visible), (false, draft.hidden)] {
            let tiles = all.filter { matches($0) }
            guard !tiles.isEmpty || (isShown && query.isEmpty) else { continue }
            let label = NSTextField(labelWithString: (isShown ? "已显示" : "可添加") + "  \(tiles.count)")
            label.font = font(13, .semibold)
            label.textColor = .muted
            label.frame = NSRect(x: 21, y: y + 4, width: 310, height: 20)
            list.addSubview(label)
            y += firstRow
            for (index, tile) in tiles.enumerated() {
                addRow(tile, shown: isShown, index: index, y: y)
                y += pitch
            }
            y += 6
        }
        if toggles.isEmpty && !query.isEmpty {
            let label = NSTextField(labelWithString: "没有匹配的卡片")
            label.alignment = .center
            label.textColor = .muted
            label.frame = NSRect(x: 20, y: 127, width: 320, height: 25)
            list.addSubview(label)
        }
        list.frame = NSRect(x: 0, y: 0, width: 360, height: max(y, scroll.bounds.height))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top ? 0 : min(oldOffset, max(0, y - scroll.bounds.height))))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func addRow(_ tile: QuickTile, shown: Bool, index: Int, y: CGFloat) {
        let name: String
        let shortcut: String
        let icon: (NSRect) -> Void
        switch tile {
        case .record(let kind):
            name = kind.name
            shortcut = "⌘\(kind.rawValue+1)"
            icon = { r in
                box(r, 9, kind.tint)
                Buddy(kind).draw(r.insetBy(dx: 1, dy: 1))
            }
        case .tool(let key):
            guard let i = model.items.firstIndex(where: { $0.id == key }) else { return }
            let tool = model.items[i]
            let color = toolColors(i)
            name = tool.title
            shortcut = model.allowed(key) ? model.title(key) : "模块停用"
            icon = { r in
                box(r, 9, color.tint)
                symbol(tool.symbol, r, 14, color.ink, .semibold)
            }
        }
        let reorder = shown && query.isEmpty
        let row = LayoutRow(frame: NSRect(x: 16, y: y, width: 328, height: 43))
        row.paint = { r in
            box(r.insetBy(dx: 0.5, dy: 0.5), 12, .white, border: .line)
            if reorder { symbol("line.3.horizontal", NSRect(x: 5, y: 0, width: 24, height: r.height), 12, .muted) }
            icon(NSRect(x: reorder ? 33 : 9, y: 6, width: 31, height: 31))
            text(name, NSRect(x: reorder ? 74 : 50, y: 0, width: 94, height: r.height), 14, .semibold)
            text(
                shortcut, NSRect(x: 164, y: 0, width: reorder ? 55 : 110, height: r.height), 11, .medium, .muted,
                .right, fit: true)
        }
        if reorder {
            row.onDrag = { [weak self] event, finished in
                self?.drag(tile, from: index, event: event, finished: finished)
            }
            for (i, delta) in [-1, 1].enumerated() where draft.visible.indices.contains(index + delta) {
                let button = iconButton(
                    delta < 0 ? "chevron.up" : "chevron.down", (delta < 0 ? "上移" : "下移") + name)
                button.frame = NSRect(x: 226 + i * 31, y: 6, width: 29, height: 31)
                button.actionBlock = { [weak self] in self?.move(tile, to: index + delta) }
                row.addSubview(button)
            }
        }
        let toggle = ActionButton((shown ? "隐藏" : "添加") + name) { [weak self] in
            self?.draft.toggle(tile)
            self?.reload()
        }
        toggle.frame = NSRect(x: 289, y: 4, width: 34, height: 35)
        toggle.paint = { r, hover in
            let color = shown ? NSColor(0xC36A59) : .accent
            if hover { box(r, 10, color.withAlphaComponent(0.1)) }
            symbol(shown ? "minus.circle" : "plus.circle.fill", r, 17, color)
        }
        row.addSubview(toggle)
        toggles[tile] = toggle
        list.addSubview(row)
    }
    func move(_ tile: QuickTile, to index: Int) {
        draft.move(tile, to: index)
        reload()
        list.scrollToVisible(NSRect(x: 0, y: firstRow + CGFloat(index) * pitch, width: 350, height: pitch))
    }
    private func drag(_ tile: QuickTile, from index: Int, event: NSEvent, finished: Bool) {
        if finished {
            marker.removeFromSuperview()
            if let dropIndex, dropIndex != index { move(tile, to: dropIndex) }
            dropIndex = nil
            return
        }
        _ = list.autoscroll(with: event)
        let y = list.convert(event.locationInWindow, from: nil).y
        let dest = max(0, min(draft.visible.count - 1, Int(floor((y - firstRow) / pitch))))
        dropIndex = dest
        let line = firstRow + CGFloat(dest > index ? dest + 1 : dest) * pitch - 4
        marker.frame = NSRect(x: 21, y: line, width: 318, height: 3)
        marker.isHidden = dest == index
        if marker.superview == nil { list.addSubview(marker) }
    }
}

@MainActor
private final class LayoutRow: CanvasView {
    var paint: (NSRect) -> Void = { _ in }
    var onDrag: ((NSEvent, Bool) -> Void)?
    override func draw(_ dirtyRect: NSRect) { paint(bounds) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() {
        if onDrag != nil { addCursorRect(NSRect(x: 0, y: 0, width: 220, height: 43), cursor: .openHand) }
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) { onDrag?(event, false) }
    override func mouseUp(with event: NSEvent) { onDrag?(event, true) }
}
