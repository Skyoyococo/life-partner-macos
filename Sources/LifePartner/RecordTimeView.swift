import AppKit
import BuddyCore

@MainActor
final class RecordTimeView: CanvasView {
    let datePicker = NSDatePicker()
    let time = NSTextField()
    private let original: Date

    init(_ date: Date, large: Bool = false) {
        original = date
        super.init(frame: NSRect(x: 0, y: 0, width: large ? 306 : 290, height: large ? 135 : 30))
        datePicker.datePickerStyle = .textFieldAndStepper
        datePicker.datePickerElements = .yearMonthDay
        datePicker.locale = Locale(identifier: "zh_CN")
        datePicker.dateValue = date
        datePicker.frame = NSRect(x: large ? 55 : 0, y: large ? 103 : 0, width: 196, height: 30)
        datePicker.setAccessibilityLabel("记录日期")
        time.frame =
            large
            ? NSRect(x: 61, y: 15, width: 184, height: 52)
            : NSRect(x: 206, y: 0, width: 84, height: 30)
        time.maximumNumberOfLines = 1
        if large {
            time.isBordered = false
            time.isBezeled = false
            time.drawsBackground = false
            time.focusRingType = .none
        } else {
            time.bezelStyle = .roundedBezel
        }
        time.alignment = .center
        time.font = font(large ? 40 : 15, .semibold)
        time.textColor = .ink
        time.stringValue = Dates.time(date)
        time.placeholderString = "时:分"
        time.toolTip = "24 小时制，可输入 09:00 或 0900"
        time.setAccessibilityLabel("记录时间，24 小时制")
        addSubview(datePicker)
        addSubview(time)
    }
    required init?(coder: NSCoder) { fatalError() }

    func selectTime() {
        window?.makeFirstResponder(time)
        time.selectText(nil)
    }

    func value() throws -> Date {
        try RecordTime.resolve(time.stringValue, on: datePicker.dateValue, original: original)
    }
}

@MainActor
final class LastTimeButton: ActionButton {
    init() {
        super.init("修改上次吸烟时间")
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ date: Date?) {
        isHidden = date == nil
        guard let date else { return }
        let label = Dates.time(date)
        toolTip = "修改上次吸烟时间 · " + label
        setAccessibilityLabel(toolTip)
        paint = { r, hover in
            box(r, 9, .white.withAlphaComponent(hover ? 1 : 0.68))
            text(label, NSRect(x: 4, y: 0, width: r.width - 20, height: r.height), 11, .semibold, .ink, .center)
            symbol("pencil", NSRect(x: r.maxX - 18, y: 0, width: 15, height: r.height), 10, .muted)
        }
        needsDisplay = true
    }
}

@MainActor
final class QuickTimeEditor: CanvasView, NSTextFieldDelegate {
    let entry: Entry
    let input: RecordTimeView
    var onSave: (Entry) -> Void = { _ in }
    var onCancel: () -> Void = {}
    private var errorText = ""

    init(_ entry: Entry) {
        self.entry = entry
        input = RecordTimeView(entry.date, large: true)
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: QuickView.panelHeight))
        input.frame.origin = NSPoint(x: 27, y: 144)
        input.time.target = self
        input.time.action = #selector(commit)
        input.time.delegate = self
        addSubview(input)
        for (i, minutes) in [60, 30, 10, 0].enumerated() {
            let label = ["1 小时前", "30 分前", "10 分前", "现在"][i]
            let chip = ActionButton(label) { [weak self] in
                let date = Date().addingTimeInterval(-Double(minutes) * 60)
                self?.input.datePicker.dateValue = date
                self?.input.time.stringValue = Dates.time(date)
                self?.errorText = ""
                self?.needsDisplay = true
            }
            chip.frame = NSRect(x: 24 + i * 79, y: 307, width: 73, height: 31)
            chip.paint = { r, hover in
                box(r, 10, hover ? Kind.smoking.tint : .white, border: .line)
                text(label, r, 12, .medium, .ink, .center)
            }
            addSubview(chip)
        }
        let cancel = ActionButton("取消") { [weak self] in self?.onCancel() }
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 27, y: 412, width: 100, height: 41)
        cancel.paint = { r, hover in
            if hover { box(r, 12, .line) }
            text("取消", r, 14, .medium, .muted, .center)
        }
        let save = ActionButton("保存时间") { [weak self] in self?.commit() }
        save.frame = NSRect(x: 148, y: 412, width: 185, height: 41)
        save.keyEquivalent = "\r"
        save.paint = { r, hover in
            box(r, 12, hover ? .accent : .ink)
            text("保存时间", r, 14, .semibold, .white, .center)
        }
        addSubview(save)
        addSubview(cancel)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc func commit() {
        do { onSave(entry.retimed(to: try input.value())) } catch {
            errorText = error.localizedDescription
            needsDisplay = true
            input.selectTime()
        }
    }
    func controlTextDidChange(_ notification: Notification) {
        errorText = ""
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.paper.setFill()
        bounds.fill()
        Buddy.cloud.draw(NSRect(x: 20, y: 15, width: 64, height: 64))
        text("修改吸烟时间", NSRect(x: 93, y: 19, width: 234, height: 29), 19, .bold)
        text(entry.pack?.label ?? "仅记支数", NSRect(x: 93, y: 49, width: 238, height: 22), 12, .medium, .muted)
        box(NSRect(x: 24, y: 99, width: 312, height: 194), 19, Kind.smoking.tint)
        box(NSRect(x: 77, y: 149, width: 206, height: 68), 15, .white, border: .line)
        text(
            "原时间  " + Dates.label(entry.date) + "  " + Dates.time(entry.date),
            NSRect(x: 24, y: 110, width: 312, height: 25), 13, .medium, .ink, .center)
        text(
            errorText.isEmpty ? "24 小时制，可直接输入 09:00 或 0900" : errorText,
            NSRect(x: 18, y: 357, width: 324, height: 26), 12, .medium, errorText.isEmpty ? .muted : .systemRed,
            .center, fit: true)
    }
}
