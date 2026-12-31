import AppKit
import BuddyCore

/// Separate from the record button so picking a price never adds a cigarette.
@MainActor
final class PackButton: ActionButton {
    unowned let app: AppDelegate
    var edit: (SmokePack?) -> Void = { _ in }

    init(_ app: AppDelegate) {
        self.app = app
        super.init("选择品牌和价格")
        paint = { [weak app] r, hover in
            box(r, 10, NSColor.white.withAlphaComponent(hover ? 1 : 0.8))
            let area = r.insetBy(dx: 9, dy: 0)
            symbol("chevron.down", NSRect(x: area.maxX - 11, y: 0, width: 11, height: r.height), 10)
            var label = area
            label.size.width -= 16
            if let pack = app?.packs.selected {
                let price = "¥" + Money.format(pack.price)
                let width = min(
                    label.width * 0.65,
                    ceil((price as NSString).size(withAttributes: [.font: LifePartner.font(12, .semibold)]).width)
                        + 2)
                text(
                    price, NSRect(x: label.maxX - width, y: 0, width: width, height: r.height), 12, .semibold,
                    .ink, .right, fit: true)
                label.size.width -= width + 4
                text(pack.brand, label, 12, .medium)
            } else {
                text("选择品牌和价格", label, 12, .medium, .ink, .left, fit: true)
            }
        }
        actionBlock = { [weak self] in self?.openMenu() }
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        let description = app.packs.selected?.label ?? "仅记支数"
        toolTip = description + "，点击选择品牌和每包价格"
        setAccessibilityLabel(toolTip)
        needsDisplay = true
    }

    private func openMenu() {
        app.finishPendingCount()
        if app.packs.items.isEmpty {
            edit(nil)
            return
        }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            return item
        }
        for pack in [nil] + app.packs.items.map(Optional.some) {
            let item = add(pack?.label ?? "仅记支数", #selector(selectPack(_:)))
            item.representedObject = pack
            item.state = app.packs.selected == pack ? .on : .off
        }
        menu.addItem(.separator())
        _ = add("添加品牌或价格…", #selector(addPack))
        if app.packs.selected != nil {
            _ = add("编辑当前品牌和价格…", #selector(editPack))
            _ = add("从常用中移除当前选项", #selector(removePack))
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 3), in: self)
    }
    @objc private func selectPack(_ sender: NSMenuItem) { app.choosePack(sender.representedObject as? SmokePack) }
    @objc private func addPack() { edit(nil) }
    @objc private func editPack() { edit(app.packs.selected) }
    @objc private func removePack() { app.choosePack(nil, replacing: app.packs.selected) }
}

@MainActor
final class PackFields: CanvasView {
    let brand = NSTextField()
    let price = NSTextField()
    let sticks = NSTextField()
    private let titles = ["品牌", "每包价格（元）", "每包支数"]

    init(width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 124))
        let half = floor((width - 14) / 2)
        brand.frame = NSRect(x: 0, y: 24, width: width, height: 30)
        price.frame = NSRect(x: 0, y: 92, width: half, height: 30)
        sticks.frame = NSRect(x: half + 14, y: 92, width: half, height: 30)
        brand.placeholderString = "输入品牌或款式"
        price.placeholderString = "0.00"
        for (index, field) in [brand, price, sticks].enumerated() {
            field.bezelStyle = .roundedBezel
            field.setAccessibilityLabel(titles[index])
            field.maximumNumberOfLines = 1
            field.cell?.isScrollable = true
            addSubview(field)
        }
        fill(nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    func fill(_ pack: SmokePack?) {
        brand.stringValue = pack?.brand ?? ""
        price.stringValue = pack.map { Money.format($0.price) } ?? ""
        sticks.stringValue = String(pack?.sticks ?? 20)
    }

    func value() throws -> SmokePack {
        let count =
            sticks.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? ""
        return try SmokePack(
            brand: brand.stringValue, price: Money.parse(price.stringValue) ?? 0,
            sticks: Int(count) ?? 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, field) in [brand, price, sticks].enumerated() {
            text(
                titles[index],
                NSRect(
                    x: field.frame.minX + 3, y: field.frame.minY - 26,
                    width: field.frame.width, height: 22), 13, .medium, .muted)
        }
    }
}

@MainActor
final class PackEditor: CanvasView, NSTextFieldDelegate {
    let fields = PackFields(width: 308)
    var onCancel: () -> Void = {}
    private let app: AppDelegate
    private let previous: SmokePack?
    private var errorText = ""

    init(_ app: AppDelegate, previous: SmokePack?, quick: Bool) {
        self.app = app
        self.previous = previous
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: quick ? QuickView.panelHeight : 386))
        fields.frame.origin = NSPoint(x: 26, y: quick ? 116 : 82)
        fields.fill(previous)
        for field in [fields.brand, fields.price, fields.sticks] {
            field.delegate = self
            field.target = self
            field.action = #selector(commit)
        }
        addSubview(fields)
        let cancel = ActionButton("取消") { [weak self] in self?.onCancel() }
        cancel.frame = NSRect(x: 103, y: bounds.height - 65, width: 75, height: 39)
        cancel.keyEquivalent = "\u{1b}"
        cancel.paint = { r, hover in
            if hover { box(r, 12, .line) }
            text("取消", r, 14, .medium, .muted, .center)
        }
        let save = ActionButton("保存并选用") { [weak self] in self?.commit() }
        save.frame = NSRect(x: 190, y: bounds.height - 65, width: 144, height: 39)
        save.keyEquivalent = "\r"
        save.paint = { r, hover in
            box(r, 12, hover ? .accent : .ink)
            text("保存并选用", r, 14, .semibold, .white, .center)
        }
        addSubview(cancel)
        addSubview(save)
    }
    required init?(coder: NSCoder) { fatalError() }

    func controlTextDidChange(_ notification: Notification) {
        errorText = ""
        needsDisplay = true
    }

    @objc func commit() {
        do {
            if app.choosePack(try fields.value(), replacing: previous) { onCancel() }
        } catch {
            errorText = error.localizedDescription
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.paper.setFill()
        bounds.fill()
        let top = fields.frame.minY - 70
        Buddy.cloud.draw(NSRect(x: 22, y: top, width: 54, height: 54))
        text(previous == nil ? "添加品牌和价格" : "编辑品牌和价格", NSRect(x: 87, y: top, width: 240, height: 54), 20, .bold)
        let y = fields.frame.maxY + 18
        let estimate =
            (try? fields.value()).map {
                "每支约 ¥" + Money.format(($0.price + $0.sticks / 2) / $0.sticks)
            } ?? "按每包价格和支数估算烟费"
        text(estimate, NSRect(x: 29, y: y, width: 308, height: 24), 14, .semibold)
        text("仅用于之后的记录，不计入记账支出。", NSRect(x: 29, y: y + 25, width: 308, height: 21), 12, .regular, .muted)
        text(
            errorText, NSRect(x: 29, y: bounds.height - 99, width: 304, height: 22), 13, .medium, NSColor(0xB84334)
        )
    }
}
