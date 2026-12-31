import AppKit
import BuddyCore

@MainActor
final class HistoryView: CanvasView, NSTableViewDataSource, NSTableViewDelegate {
    let add = ActionButton("补记")
    let sentence = ActionButton("一句话补记")
    var edit: (Entry) -> Void = { _ in }
    let scroll = NSScrollView()
    private let table = NSTableView()
    var today = true
    var entries: [Entry] = [] {
        didSet {
            table.reloadData()
            scroll.isHidden = entries.isEmpty
            if !entries.isEmpty { table.scrollRowToVisible(0) }
            needsDisplay = true
        }
    }
    init() {
        super.init(frame: .zero)
        add.paint = { r, hover in
            box(r, 10, hover ? NSColor(0xD8F3DF) : NSColor(0xEDF7EF))
            symbol("plus", NSRect(x: 8, y: 0, width: 20, height: 31), 11, .accent, .semibold)
            text("补记", NSRect(x: 31, y: 0, width: 38, height: 31), 13, .semibold, .accent)
        }
        addSubview(add)
        sentence.paint = { r, hovered in
            box(r, 10, hovered ? NSColor(0xD8F3DF) : NSColor(0xEDF7EF))
            text("一句话补记", r, 13, .semibold, .accent, .center)
        }
        addSubview(sentence)
        let column = NSTableColumn(identifier: .init("history"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.intercellSpacing = .zero
        table.rowHeight = 56
        table.dataSource = self
        table.delegate = self
        table.selectionHighlightStyle = .none
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = table
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError() }
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let key = NSUserInterfaceItemIdentifier("row")
        let cell = tableView.makeView(withIdentifier: key, owner: self) as? ActionButton ?? ActionButton("编辑记录")
        cell.identifier = key
        let entry = entries[row]
        let k = entry.kind
        let time = Dates.time(entry.date)
        let title: String
        switch k {
        case .expense: title = entry.category.isEmpty ? "花钱" : entry.category
        case .smoking: title = "吸烟 · " + (entry.pack?.brand ?? "仅记支数")
        default: title = k.name
        }
        let perPack = entry.pack.map { "¥\(Money.format($0.price))/包 · \($0.sticks) 支" } ?? ""
        let detail = [perPack, entry.note].filter { !$0.isEmpty }.joined(separator: "  ")
        let price = k == .expense ? "¥" + Money.format(entry.cents) : ""
        cell.actionBlock = { [weak self] in self?.edit(entry) }
        cell.toolTip = "编辑 · " + [time, title, price, detail].filter { !$0.isEmpty }.joined(separator: "  ")
        cell.setAccessibilityLabel(cell.toolTip)
        cell.paint = { r, hovered in
            if hovered { box(r, 11, .paper) }
            let badge = NSRect(x: 9, y: 10, width: 36, height: 36)
            box(badge, 13, k.tint)
            Buddy(k).draw(badge.insetBy(dx: 1, dy: 1))
            let w = r.width
            let labelWidth = w - (k == .expense ? 194 : 135)
            text(
                title, NSRect(x: 56, y: detail.isEmpty ? 14 : 5, width: labelWidth, height: 27), 14, .semibold)
            if !detail.isEmpty {
                text(detail, NSRect(x: 56, y: 28, width: w - 146, height: 20), 12, .regular, .muted)
            }
            if k == .expense {
                text(price, NSRect(x: w - 176, y: 13, width: 88, height: 27), 13, .bold, .ink, .right, fit: true)
            }
            text(time, NSRect(x: w - 80, y: 13, width: 47, height: 27), 13, .medium, .muted, .right)
            symbol("chevron.right", NSRect(x: w - 28, y: 13, width: 21, height: 27), 10, NSColor(0xADB4B0))
        }
        return cell
    }
    override func layout() {
        super.layout()
        sentence.frame = NSRect(x: bounds.width - 190, y: 20, width: 90, height: 31)
        add.frame = NSRect(x: bounds.width - 94, y: 20, width: 71, height: 31)
        scroll.frame = NSRect(x: 15, y: 65, width: bounds.width - 30, height: bounds.height - 81)
        table.tableColumns.first?.width = scroll.contentSize.width
    }
    override func draw(_ dirtyRect: NSRect) {
        box(bounds.insetBy(dx: 0.5, dy: 0.5), 22, .white, border: .line)
        text(today ? "今日明细" : "当日明细", NSRect(x: 24, y: 17, width: 146, height: 38), 18, .bold)
        if !entries.isEmpty {
            if sentence.isHidden || bounds.width >= 370 {
                text("\(entries.count) 条", NSRect(x: 110, y: 18, width: 76, height: 38), 13, .medium, .muted)
            }
            return
        }
        let x = bounds.midX
        let y = bounds.midY + 9
        box(NSRect(x: x - 56, y: y + 15, width: 112, height: 10), 6, NSColor(0xEDF0EB))
        Buddy.sprout.draw(.init(x: x - 49, y: y - 64, width: 98, height: 98), asleep: true)
        text("z", NSRect(x: x + 40, y: y - 42, width: 20, height: 20), 14, .heavy, .muted)
        text("Z", NSRect(x: x + 51, y: y - 56, width: 20, height: 20), 17, .heavy, .muted)
        text("还没有记录", NSRect(x: 0, y: y + 37, width: bounds.width, height: 23), 15, .semibold, .ink, .center)
        text(
            today ? "点一下上面的卡片，记下今天吧" : "点击「补记」添加这一天的记录",
            NSRect(x: 0, y: y + 63, width: bounds.width, height: 24), 13, .regular, .muted, .center)
    }
}
