import AppKit
import BuddyCore

enum Pastime: String, CaseIterable, Identifiable {
    case quiet = "安静等待"
    case words = "复习三词"
    case game = "一分钟游戏"
    case reading = "稍后阅读"
    var id: String { rawValue }
}
struct WatchSettings {
    let rule: WatchRule
    let seconds: Int
    let preview: Bool
    var pastime: Pastime = .quiet
    var flowID: String?
    var family: String {
        switch rule {
        case .change: "change"
        case .appears: "appears"
        case .disappears: "disappears"
        }
    }
    var message: String {
        switch rule {
        case .change: "你盯着的画面有变化了"
        case .appears(let word): "「\(word)」出现了"
        case .disappears(let word): "「\(word)」消失了"
        }
    }
}

@MainActor final class WatchForm: CanvasView {
    let mode = NSPopUpButton()
    let during = NSPopUpButton()
    let after = NSPopUpButton()
    var flowIDs = [String]()
    let interval = NSPopUpButton()
    let sensitivity = NSPopUpButton()
    let target = NSTextField()
    let preview = NSButton(checkboxWithTitle: "把变化后的画面带到提醒里", target: nil, action: nil)
    private let help = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let times = [2, 5, 10, 15, 30, 60, 120, 300]
    private let thresholds = [0.005, 0.03, 0.12]

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 330, height: 261))
        mode.addItems(withTitles: ["画面变化", "文字出现", "文字消失"])
        mode.target = self
        mode.action = #selector(update)
        interval.addItems(withTitles: times.map { "每 \($0) 秒" })
        interval.selectItem(at: 1)
        sensitivity.addItems(withTitles: ["细微变化 · 0.5%", "明显变化 · 3%", "大幅变化 · 12%"])
        sensitivity.selectItem(at: 1)
        target.placeholderString = "例如  任务完成"
        preview.state = .on
        during.addItems(withTitles: Pastime.allCases.map(\.rawValue))
        after.addItem(withTitle: "仅提醒")
        for (i, label) in [
            NSTextField(labelWithString: "触发条件"), detail, NSTextField(labelWithString: "检测频率"),
            NSTextField(labelWithString: "等待期间"), NSTextField(labelWithString: "完成之后"),
        ]
        .enumerated() {
            label.frame = NSRect(x: 0, y: 6 + i * 34, width: 75, height: 24)
            addSubview(label)
        }
        for (control, i) in [(mode, 0), (sensitivity, 1), (interval, 2), (during, 3), (after, 4)] {
            control.frame = NSRect(x: 76, y: i * 34, width: 251, height: 30)
            addSubview(control)
        }
        target.frame = NSRect(x: 78, y: 36, width: 247, height: 25)
        help.frame = NSRect(x: 1, y: 207, width: 324, height: 53)
        help.textColor = .secondaryLabelColor
        help.font = font(12)
        preview.frame = NSRect(x: 0, y: 172, width: 326, height: 27)
        addSubview(preview)
        addSubview(target)
        addSubview(help)
        update()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func update() {
        let choice = mode.indexOfSelectedItem
        detail.stringValue = choice == 0 ? "变化范围" : "目标文字"
        target.isHidden = choice == 0
        sensitivity.isHidden = choice != 0
        help.stringValue =
            [
                "相对开始时的画面检测。尽量避开光标、时间和广告。提醒一次后停止。",
                "首次识别到目标文字时提醒，忽略大小写和空白。请尽量只框住状态文字。",
                "先识别到目标文字，再连续两次没有识别到才提醒。识别可能有误，请核对原窗口。",
            ][choice]
    }
    var value: WatchSettings? {
        let text = target.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let choice = mode.indexOfSelectedItem
        if choice != 0 && text.isEmpty { return nil }
        let rule: WatchRule =
            choice == 0
            ? .change(thresholds[sensitivity.indexOfSelectedItem])
            : (choice == 1 ? .appears(text) : .disappears(text))
        return WatchSettings(
            rule: rule, seconds: times[interval.indexOfSelectedItem], preview: preview.state == .on,
            pastime: Pastime.allCases[during.indexOfSelectedItem],
            flowID: after.indexOfSelectedItem > 0 ? flowIDs[after.indexOfSelectedItem - 1] : nil)
    }

    func restore(_ saved: WatchSettings) {
        switch saved.rule {
        case .appears(let text):
            mode.selectItem(at: 1)
            target.stringValue = text
        case .disappears(let text):
            mode.selectItem(at: 2)
            target.stringValue = text
        case .change(let value):
            mode.selectItem(at: 0)
            sensitivity.selectItem(at: thresholds.firstIndex(of: value) ?? 1)
        }
        interval.selectItem(at: times.firstIndex(of: saved.seconds) ?? 1)
        preview.state = saved.preview ? .on : .off
        during.selectItem(at: Pastime.allCases.firstIndex(of: saved.pastime) ?? 0)
        update()
    }
    func request(source: String, workflows: [(String, String)] = []) -> WatchSettings? {
        flowIDs = workflows.map(\.0)
        for (i, opt) in workflows.enumerated() { after.addItem(withTitle: "\(i+1). \(opt.1)") }
        let alert = NSAlert()
        alert.messageText = "帮我盯着 · \(source)"
        alert.informativeText = "达到条件后，桌宠会带着提醒来找你。"
        alert.accessoryView = self
        alert.addButton(withTitle: "开始监测")
        alert.addButton(withTitle: "取消")
        NSApp.activate()
        while alert.runModal() == .alertFirstButtonReturn {
            if let value { return value }
            alert.informativeText = "请输入需要监测的文字。"
            alert.window.initialFirstResponder = target
        }
        return nil
    }
}

@MainActor final class WatchNotice: CanvasView {
    init(_ title: String, image: CGImage?, source: String? = nil, close: @escaping () -> Void) {
        let wraps = source != nil && image == nil
        let style = font(15, .semibold)
        let textHeight: CGFloat =
            wraps
            ? max(
                27,
                min(
                    175,
                    ceil(
                        (title as NSString).boundingRect(
                            with: CGSize(width: 273, height: 175),
                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                            attributes: [.font: style]
                        ).height) + 5)) : 27
        let height: CGFloat = image == nil ? 49 + textHeight : 206
        super.init(frame: NSRect(x: 0, y: 0, width: 305, height: height))
        let button = iconButton("xmark", "关闭提醒")
        button.actionBlock = close
        button.frame = NSRect(x: 265, y: 8, width: 30, height: 30)
        addSubview(button)
        let heading = NSTextField(labelWithString: source ?? "帮我盯着")
        heading.textColor = .accent
        heading.font = font(12, .semibold)
        heading.frame = NSRect(x: 15, y: 12, width: 220, height: 20)
        let text = wraps ? NSTextField(wrappingLabelWithString: title) : NSTextField(labelWithString: title)
        text.lineBreakMode = wraps ? .byCharWrapping : .byTruncatingTail
        text.toolTip = title
        text.font = style
        text.textColor = .ink
        text.frame = NSRect(x: 15, y: 37, width: 279, height: textHeight)
        addSubview(heading)
        addSubview(text)
        if let image {
            let view = NSImageView(frame: NSRect(x: 12, y: 70, width: 281, height: 124))
            view.imageScaling = .scaleProportionallyUpOrDown
            view.image = NSImage(cgImage: image, size: .zero)
            addSubview(view)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) { box(bounds, 16, NSColor(0xFAFCFB)) }
}
