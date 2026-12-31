import AppKit

@MainActor final class ShotActionsBar: CanvasView {
    var onImage: (ImageTool) -> Void = { _ in }
    var onRead: (ShotAction) -> Void = { _ in }
    var onRegion: (RegionTool) -> Void = { _ in }
    var onMask: () -> Void = {}
    var onCancel: () -> Void = {}
    var extraMenu: (NSMenu) -> Void = { _ in }
    var masking = false { didSet { refresh() } }
    var active: ShotAction? { didSet { refresh() } }
    var status: String? { didSet { refresh() } }
    private let dismiss = iconButton("xmark", "返回工具栏　Esc")

    override init(frame: NSRect) {
        super.init(frame: frame)
        let translate: String
        if #available(macOS 15, *) { translate = "translate" } else { translate = "character.bubble" }
        add(.text, "text.viewfinder", "提取截图文字，支持框选和合并换行")
        add(.qr, "qrcode", "识别二维码，仅显示内容")
        add(.translate, translate, "提取中英文并用系统翻译")
        add(nil, MarkTool.mask.icon, "拖动框选，使用不透明黑块遮挡")
        add(.redact, "wand.and.stars", "自动遮挡人脸、手机号和邮箱，请检查遗漏")
        add(nil, "eye", "监测画面变化、文字出现或消失", region: .watch)
        add(nil, "rectangle.on.rectangle", "实时悬浮显示框选区域", region: .live)
        let more = ActionButton("更多")
        more.frame = NSRect(x: 368, y: 0, width: 51, height: 46)
        more.paint = { r, hover in
            if hover { box(r, 9, .line) }
            symbol("ellipsis.circle", NSRect(x: 0, y: 2, width: r.width, height: 22), 14, .ink)
            text("更多", NSRect(x: 0, y: 24, width: r.width, height: 19), 11, .medium, .ink, .center)
        }
        more.actionBlock = { [weak self, weak more] in
            guard let self, let more else { return }
            imageMenu().popUp(positioning: nil, at: NSPoint(x: 1, y: more.bounds.maxY), in: more)
        }
        addSubview(more)
        dismiss.frame = NSRect(x: 388, y: 6, width: 32, height: 32)
        dismiss.actionBlock = { [weak self] in self?.onCancel() }
        addSubview(dismiss)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func imageMenu() -> NSMenu {
        let menu = NSMenu()
        for item in ImageTool.allCases {
            menu.addItem(CommandItem(item.rawValue) { [weak self] in self?.onImage(item) })
        }
        menu.addItem(.separator())
        for item in [RegionTool.subtitle, .scroll, .gif] {
            menu.addItem(CommandItem(item.rawValue) { [weak self] in self?.onRegion(item) })
        }
        extraMenu(menu)
        return menu
    }
    private func add(_ action: ShotAction?, _ icon: String, _ help: String, region: RegionTool? = nil) {
        let label = region?.rawValue ?? action?.rawValue ?? MarkTool.mask.rawValue
        let button = ActionButton(label)
        button.toolTip = help
        button.frame = NSRect(x: subviews.count * 52 + 1, y: 0, width: 51, height: 46)
        button.paint = { [weak self] r, hover in
            let selected = region == nil && (action == nil ? self?.masking == true : self?.active == action)
            let color: NSColor = (selected || region != nil) ? .accent : .ink
            if selected || hover { box(r, 9, selected ? NSColor(0xD8F3DF) : .line) }
            symbol(icon, NSRect(x: 0, y: 2, width: r.width, height: 22), 14, color)
            text(label, NSRect(x: 0, y: 24, width: r.width, height: 19), 11, .medium, color, .center)
        }
        button.actionBlock = { [weak self] in
            if let region {
                self?.onRegion(region)
            } else if let action {
                self?.onRead(action)
            } else {
                self?.onMask()
            }
        }
        addSubview(button)
    }

    private func refresh() {
        for button in subviews {
            button.isHidden = button === dismiss ? status == nil : status != nil
            button.needsDisplay = true
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if let status {
            text(status, NSRect(x: 8, y: 0, width: 380, height: 44), 12, .medium, .accent, .center)
        } else {
            NSColor.line.setFill()
            for x in [156, 260] { NSRect(x: x, y: 9, width: 1, height: 28).fill() }
        }
    }
}
