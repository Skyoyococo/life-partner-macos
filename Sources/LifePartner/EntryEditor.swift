import AppKit
import BuddyCore

@MainActor
final class EntryEditor: CanvasView, NSTextFieldDelegate {
    private let quick: Bool
    private let previous: Entry?
    let amount = NSTextField()
    let note = NSTextField()
    let category = NSPopUpButton()
    let type = NSPopUpButton()
    let packPicker = NSPopUpButton()
    let packFields = PackFields(width: 354)
    let when: RecordTimeView
    private let saveButton = ActionButton("保存")
    private let cancelButton = ActionButton("取消")
    private let deleteButton = ActionButton("删除")
    private var errorText = ""
    var onSave: (Entry) -> Void = { _ in }
    var onCancel: () -> Void = {}
    var onDelete: (Entry) -> Void = { _ in }
    private var kind: Kind { Kind(rawValue: type.indexOfSelectedItem) ?? .water }

    init(quick: Bool, kind: Kind, date: Date, previous: Entry? = nil, packs: PackList = PackList()) {
        self.quick = quick
        self.previous = previous
        when = RecordTimeView(date)
        super.init(
            frame: NSRect(x: 0, y: 0, width: quick ? 360 : 410, height: quick ? QuickView.panelHeight : 452))
        appearance = NSAppearance(named: .aqua)
        type.addItems(withTitles: Kind.allCases.map(\.name))
        type.selectItem(at: kind.rawValue)
        type.target = self
        type.action = #selector(update)
        type.frame = NSRect(x: 89, y: 81, width: 294, height: 30)
        if !quick {
            addSubview(type)
            when.frame.origin = NSPoint(x: 91, y: 127)
            when.time.target = self
            when.time.action = #selector(commit)
            when.time.delegate = self
            addSubview(when)
            let current = previous?.kind == .smoking ? previous?.pack : packs.selected
            var items = packs.items
            if let current, !items.contains(current) { items.insert(current, at: 0) }
            packPicker.frame = NSRect(x: 89, y: 176, width: 294, height: 30)
            packPicker.addItem(withTitle: "仅记支数")
            for pack in items {
                packPicker.addItem(withTitle: pack.label)
                packPicker.lastItem?.representedObject = pack
                if pack == current { packPicker.selectItem(at: packPicker.numberOfItems - 1) }
            }
            packPicker.addItem(withTitle: "自定义本次品牌和价格…")
            packPicker.setAccessibilityLabel("本次品牌和价格")
            packPicker.target = self
            packPicker.action = #selector(update)
            packFields.frame.origin = NSPoint(x: 28, y: 216)
            packFields.fill(current)
            addSubview(packPicker)
            addSubview(packFields)
        }
        category.addItems(withTitles: LogDraft.categories)
        let start: CGFloat = quick ? 109 : 176
        let width = bounds.width
        amount.frame = NSRect(x: 70, y: start + 6, width: width - 108, height: 42)
        amount.isBordered = false
        amount.drawsBackground = false
        amount.focusRingType = .none
        amount.placeholderString = "0.00"
        amount.font = font(30, .bold)
        category.frame = NSRect(x: 87, y: start + 77, width: width - 110, height: 30)
        note.frame = NSRect(x: 92, y: start + 127, width: width - 120, height: 30)
        note.placeholderString = "选填"
        note.bezelStyle = .roundedBezel
        for field in [amount, note] {
            field.textColor = .ink
            field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
            field.cell?.isScrollable = true
            field.delegate = self
            field.target = self
            field.action = #selector(commit)
        }
        amount.setAccessibilityLabel("金额，单位元")
        type.setAccessibilityLabel("类型")
        category.setAccessibilityLabel("分类")
        note.setAccessibilityLabel("备注")
        if let previous {
            if previous.kind == .expense {
                amount.stringValue = Money.format(previous.cents)
                category.selectItem(withTitle: previous.category)
            }
            note.stringValue = previous.note
        }
        let bottom = bounds.height - 63
        saveButton.frame = NSRect(x: width - 151, y: bottom, width: 126, height: 39)
        saveButton.keyEquivalent = "\r"
        saveButton.actionBlock = { [weak self] in self?.commit() }
        saveButton.paint = { r, hover in
            box(r, 12, hover ? .accent : .ink)
            text("保存", r, 15, .semibold, .white, .center)
        }
        cancelButton.frame = NSRect(x: width - 236, y: bottom, width: 73, height: 39)
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.actionBlock = { [weak self] in self?.onCancel() }
        cancelButton.paint = { r, hover in
            if hover { box(r, 12, .line) }
            text("取消", r, 14, .medium, .muted, .center)
        }
        deleteButton.frame = NSRect(x: 20, y: bottom, width: 68, height: 39)
        deleteButton.actionBlock = { [weak self] in
            if let entry = self?.previous { self?.onDelete(entry) }
        }
        deleteButton.paint = { r, hover in
            if hover { box(r, 12, NSColor(0xFFE7E0)) }
            text("删除", r, 14, .medium, NSColor(0xBF4239), .center)
        }
        for view in [amount, category, note, saveButton, cancelButton] as [NSView] { addSubview(view) }
        if previous != nil { addSubview(deleteButton) }
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    func focus() {
        if !quick && kind == .smoking {
            when.selectTime()
            return
        }
        if kind == .expense { window?.makeFirstResponder(amount) } else { window?.makeFirstResponder(type) }
    }

    @objc private func update() {
        amount.isHidden = kind != .expense
        category.isHidden = kind != .expense
        packPicker.isHidden = kind != .smoking
        let custom = kind == .smoking && packPicker.indexOfSelectedItem == packPicker.numberOfItems - 1
        packFields.isHidden = !custom
        note.frame.origin.y = (quick ? 109 : 176) + (kind == .expense ? 127 : 2)
        if kind == .smoking { note.frame.origin.y = custom ? 355 : 224 }
        if !quick {
            let newHeight: CGFloat = note.frame.minY + (kind == .expense ? 149 : 150)
            if newHeight != bounds.height {
                let size = NSSize(width: bounds.width, height: newHeight)
                if let window { window.setContentSize(size) } else { setFrameSize(size) }
                for button in [saveButton, cancelButton, deleteButton] { button.frame.origin.y = newHeight - 63 }
            }
        }
        errorText = ""
        needsDisplay = true
    }

    func controlTextDidChange(_ notification: Notification) {
        guard !errorText.isEmpty else { return }
        errorText = ""
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onCancel()
            return true
        }
        return false
    }

    @objc func commit() {
        errorText = ""
        defer { needsDisplay = true }
        let date: Date
        do { date = quick ? Date() : try when.value() } catch {
            errorText = error.localizedDescription
            when.selectTime()
            return
        }
        let cents = Money.parse(amount.stringValue)
        if kind == .expense && cents == nil {
            errorText = "请输入正数金额，最多两位小数"
            window?.makeFirstResponder(amount)
            return
        }
        let noteText = note.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard noteText.count <= 120 else {
            errorText = "备注最多 120 个字"
            return
        }
        var pack = packPicker.selectedItem?.representedObject as? SmokePack
        if kind == .smoking && !packFields.isHidden {
            do { pack = try packFields.value() } catch {
                errorText = error.localizedDescription
                return
            }
        }
        onSave(
            Entry(
                id: previous?.id ?? UUID(), kind: kind, date: date,
                cents: kind == .expense ? cents! : 0,
                category: kind == .expense ? (category.titleOfSelectedItem ?? "未分类") : "", note: noteText,
                pack: pack))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.paper.setFill()
        bounds.fill()
        Buddy(kind).draw(NSRect(x: 21, y: 14, width: 51, height: 51))
        let heading = previous != nil ? "编辑记录" : (kind == .expense ? "记一笔支出" : "补记")
        text(heading, NSRect(x: 82, y: 14, width: 220, height: 51), 20, .bold)
        func caption(_ label: String, _ y: CGFloat) {
            text(label, NSRect(x: 30, y: y, width: 58, height: 28), 14, .medium, .muted)
        }
        if !quick {
            caption("类型", 81)
            caption("时间", 127)
        }
        if kind == .expense {
            let top: CGFloat = quick ? 109 : 176
            box(NSRect(x: 25, y: top, width: bounds.width - 50, height: 56), 13, .white, border: .line)
            text("¥", NSRect(x: 41, y: top, width: 30, height: 56), 26, .bold)
            caption("分类", top + 77)
        }
        if kind == .smoking { caption("计价", 176) }
        caption("备注", note.frame.minY)
        text(
            errorText, NSRect(x: 27, y: bounds.height - 98, width: bounds.width - 52, height: 22),
            13, .medium, NSColor(0xB84334))
    }
}
