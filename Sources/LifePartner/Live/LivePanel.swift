import AppKit

@MainActor final class LivePanel: NSPanel, NSWindowDelegate {
    private let imageView = NSImageView()
    private let header = CanvasView(frame: .zero)
    private let pause = ActionButton("暂停刷新")
    private let pin = ActionButton("固定在最前")
    private let options = iconButton("ellipsis.circle", "透明度、缩放、帧率与点击穿透")
    private let titleField = NSTextField(labelWithString: "")
    private let aspect: CGFloat
    private let originalWidth: CGFloat
    private let root = CanvasView(frame: .zero)
    var onPause: () -> Void = {}
    var onMenu: () -> NSMenu = { NSMenu() }
    var onClose: () -> Void = {}
    var paused = false {
        didSet {
            pause.needsDisplay = true
            pause.toolTip = paused ? "继续刷新" : "暂停刷新"
        }
    }
    var fixed = true {
        didSet {
            level = fixed ? .floating : .normal
            pin.needsDisplay = true
        }
    }
    private static let bar: CGFloat = 32
    override var canBecomeKey: Bool { true }
    init(size: NSSize, title: String) {
        aspect = max(0.07, min(24, size.width / max(size.height, 1)))
        originalWidth = max(1, size.width)
        let region = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!)
            .visibleFrame
        let width = min(
            max(205, size.width), min(region.width * 0.65, max(205, (region.height * 0.72 - 32) * aspect)))
        let height = min(region.height * 0.72, 32 + width / aspect)
        super.init(
            contentRect: NSRect(
                x: region.maxX - width - 20, y: region.maxY - height - 20, width: width, height: height),
            styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .aqua)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        minSize = NSSize(width: 205, height: 55)
        self.title = "动态贴图 · " + title
        contentView = root
        root.wantsLayer = true
        root.layer?.cornerRadius = 10
        root.layer?.masksToBounds = true
        root.layer?.backgroundColor = NSColor(0x17201E).cgColor
        header.wantsLayer = true
        header.layer?.backgroundColor = NSColor.paper.cgColor
        titleField.stringValue = title
        titleField.font = font(11, .semibold)
        titleField.textColor = .ink
        titleField.lineBreakMode = .byTruncatingTail
        root.addSubview(header)
        root.addSubview(imageView)
        header.addSubview(titleField)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        pause.paint = { [weak self] r, over in
            if over { box(r, 7, .line) }
            symbol(self?.paused == true ? "play.fill" : "pause.fill", r, 12, .accent)
        }
        pause.actionBlock = { [weak self] in self?.onPause() }
        pin.paint = { [weak self] r, over in
            if over { box(r, 7, .line) }
            symbol(self?.fixed == true ? "pin.fill" : "pin", r, 13, .accent)
        }
        pin.actionBlock = { [weak self] in self?.fixed.toggle() }
        options.actionBlock = { [weak self] in
            guard let self else { return }
            onMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: 30), in: options)
        }
        let close = iconButton("xmark", "关闭动态贴图")
        close.actionBlock = { [weak self] in self?.close() }
        header.frame = NSRect(x: 0, y: 0, width: width, height: 32)
        for (i, b) in [close, options, pin, pause].enumerated() {
            b.frame = NSRect(x: width - 32 - CGFloat(30 * i), y: 2, width: 28, height: 28)
            b.autoresizingMask = [.minXMargin]
            header.addSubview(b)
        }
        delegate = self
        layout()
    }
    func setImage(_ image: CGImage) { imageView.image = NSImage(cgImage: image, size: .zero) }
    func scaleImage(by factor: CGFloat) {
        let area = (screen ?? NSScreen.main!).visibleFrame
        let width = min(area.width, max(205, originalWidth * factor))
        let height = min(area.height, max(55, width / aspect + Self.bar))
        setFrame(
            NSRect(
                x: max(area.minX, min(frame.minX, area.maxX - width)),
                y: max(area.minY, min(frame.maxY - height, area.maxY - height)),
                width: width, height: height), display: true)
    }
    func passThrough(_ value: Bool) {
        ignoresMouseEvents = value
        header.isHidden = value
        layout()
    }
    private func layout() {
        let top = ignoresMouseEvents ? 0 : Self.bar
        header.frame.size.width = root.bounds.width
        titleField.frame = NSRect(x: 10, y: 8, width: max(0, root.bounds.width - 137), height: 18)
        imageView.frame = NSRect(x: 0, y: top, width: root.bounds.width, height: max(1, root.bounds.height - top))
    }
    func windowDidResize(_ notification: Notification) { layout() }
    func windowWillClose(_ notification: Notification) { onClose() }
    override func cancelOperation(_ sender: Any?) { close() }
}
