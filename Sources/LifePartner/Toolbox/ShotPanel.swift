import AppKit
import UniformTypeIdentifiers

enum MarkTool: String {
    case pen = "画笔"
    case arrow = "箭头"
    case box = "矩形"
    case text = "文字"
    case mask = "打码"
    var icon: String {
        switch self {
        case .pen: "pencil.tip"
        case .arrow: "arrow.up.right"
        case .box: "rectangle"
        case .text: "textformat"
        case .mask: "rectangle.fill"
        }
    }
}

// Store paths in source pixel coordinates so resizing the panel cannot resample an export.
struct ShotMark {
    let tool: MarkTool
    let color: NSColor
    let thickness: CGFloat
    var points: [NSPoint]
    var label = ""
    var masks: [NSRect] = []

    var rectangle: NSRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    func draw() {
        if tool == .mask {
            // A mask always overwrites entire source pixels, regardless of the selected pen color.
            NSColor.black.setFill()
            for rect in masks.isEmpty ? [rectangle] : masks where !rect.isEmpty {
                rect.integral.fill(using: .copy)
            }
            return
        }
        guard let a = points.first, let b = points.last else { return }
        color.setStroke()
        let path = NSBezierPath()
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.lineWidth = thickness
        switch tool {
        case .pen:
            path.move(to: a)
            for point in points.dropFirst() { path.line(to: point) }
            if points.count == 1 { path.line(to: NSPoint(x: a.x + 0.01, y: a.y)) }
        case .box: path.appendRect(rectangle)
        case .mask: return
        case .arrow:
            path.move(to: a)
            path.line(to: b)
            let angle = atan2(b.y - a.y, b.x - a.x)
            let length = min(hypot(b.y - a.y, b.x - a.x) * 0.55, thickness * 5)
            for side: CGFloat in [-0.51, 0.51] {
                path.move(to: b)
                path.line(to: NSPoint(x: b.x - length * cos(angle + side), y: b.y - length * sin(angle + side)))
            }
        case .text:
            let shadow = NSShadow()
            shadow.shadowBlurRadius = thickness
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            (label as NSString).draw(
                at: NSPoint(x: a.x, y: a.y - thickness * 4),
                withAttributes: [.font: font(thickness * 7, .semibold), .foregroundColor: color, .shadow: shadow])
        }
        path.stroke()
    }
}

@MainActor
final class ShotCanvas: NSView {
    let image: NSImage
    var tool: MarkTool = .arrow
    var color = NSColor(0xFA5146)
    var pinned = false {
        didSet { draft = nil }
    }
    var changed: () -> Void = {}
    var willDraw: () -> Void = {}
    var selectRegion: ((NSRect) -> Void)? {
        didSet {
            draft = nil
            needsDisplay = true
        }
    }
    var requestMenu: (NSEvent) -> Void = { _ in }
    var unpin: () -> Void = {}
    private(set) var marks = [ShotMark]()
    private var draft: ShotMark?
    var drawingMask: Bool { draft?.tool == .mask }
    private var scale: CGFloat { min(bounds.width / image.size.width, bounds.height / image.size.height) }
    private var target: NSRect {
        let w = image.size.width * scale
        let h = image.size.height * scale
        return NSRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }

    init(_ bitmap: NSBitmapImageRep) {
        let size = NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        image = NSImage(size: size)
        image.addRepresentation(bitmap)
        super.init(frame: .zero)
        setAccessibilityLabel("截图标注区域")
    }
    required init?(coder: NSCoder) { fatalError() }

    private func render(in rect: NSRect, preview: Bool) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        image.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
        context.translateBy(x: rect.minX, y: rect.minY)
        let factor = rect.width / image.size.width
        context.scaleBy(x: factor, y: factor)
        for mark in marks { mark.draw() }
        if preview, let draft {
            if selectRegion != nil {
                let selection = NSBezierPath(rect: draft.rectangle)
                NSColor.white.setStroke()
                selection.lineWidth = 2 / factor
                selection.stroke()
                NSColor.accent.setStroke()
                selection.setLineDash([5 / factor, 4 / factor], count: 2, phase: 0)
                selection.stroke()
            } else {
                draft.draw()
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        render(in: target, preview: true)
    }

    func thumbnail(_ rect: NSRect) {
        let ratio = min(rect.width / image.size.width, rect.height / image.size.height)
        let w = image.size.width * ratio
        let h = image.size.height * ratio
        render(in: NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h), preview: false)
    }

    private func flattened() throws -> NSBitmapImageRep {
        let w = Int(image.size.width)
        let h = Int(image.size.height)
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0),
            let graphics = NSGraphicsContext(bitmapImageRep: bitmap)
        else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        render(in: NSRect(origin: .zero, size: image.size), preview: false)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    func analysisImage() throws -> CGImage {
        if marks.isEmpty, let source = (image.representations.first as? NSBitmapImageRep)?.cgImage {
            return source
        }
        guard let snapshot = try flattened().cgImage else { throw CocoaError(.fileReadUnknown) }
        return snapshot
    }

    func png() throws -> Data {
        guard let data = try flattened().representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }

    override func resetCursorRects() {
        addCursorRect(target, cursor: pinned ? .openHand : .crosshair)
    }
    // Keep AppKit's background drag from taking over an annotation gesture.
    // Pinned images start their own window drag in mouseDown.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { requestMenu(event) }

    private func pixel(_ event: NSEvent) -> NSPoint {
        let point = convert(event.locationInWindow, from: nil)
        return NSPoint(
            x: max(0, min(image.size.width, (point.x - target.minX) / scale)),
            y: max(0, min(image.size.height, (point.y - target.minY) / scale)))
    }

    override func mouseDown(with event: NSEvent) {
        if pinned {
            if event.clickCount > 1 { unpin() } else { window?.performDrag(with: event) }
            return
        }
        guard target.contains(convert(event.locationInWindow, from: nil)) else { return }
        if selectRegion == nil { willDraw() }
        let origin = pixel(event)
        var mark = ShotMark(
            tool: selectRegion == nil ? tool : .box, color: color, thickness: 2.8 / scale, points: [origin])
        if mark.tool == .text {
            let alert = NSAlert()
            alert.messageText = "添加文字"
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 308, height: 27))
            field.placeholderString = "输入要标注的文字"
            alert.accessoryView = field
            alert.addButton(withTitle: "添加")
            alert.addButton(withTitle: "取消")
            alert.window.initialFirstResponder = field
            if alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty {
                mark.label = field.stringValue
                append(mark)
            }
        } else {
            draft = mark
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        updateDraft(to: pixel(event))
    }

    private func updateDraft(to point: NSPoint) {
        guard draft != nil, draft?.points.last != point else { return }
        if draft?.tool == .pen || draft?.points.count == 1 {
            draft?.points.append(point)
        } else {
            draft?.points[1] = point
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        // The release can be farther along than the last coalesced drag event.
        updateDraft(to: pixel(event))
        guard let mark = draft else { return }
        draft = nil
        needsDisplay = true
        if let selectRegion {
            if mark.rectangle.width >= 2, mark.rectangle.height >= 2 { selectRegion(mark.rectangle.integral) }
            return
        }
        if mark.tool == .mask && mark.rectangle.isEmpty { return }
        if mark.points.count > 1 || mark.tool == .pen { append(mark) }
    }

    func append(_ mark: ShotMark) {
        marks.append(mark)
        needsDisplay = true
        changed()
    }

    func undoMark() {
        guard !marks.isEmpty else { return }
        marks.removeLast()
        needsDisplay = true
        changed()
    }
}

@MainActor
private final class ShotToolbar: CanvasView {
    // Child buttons handle their own clicks. Only the free space moves the editor.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }

    private var grip: NSRect {
        // The gap between Undo and Pin stays open even at the minimum window width.
        NSRect(x: 257, y: 0, width: max(0, bounds.width - 257 - 185), height: 48)
    }
    override func resetCursorRects() { addCursorRect(grip, cursor: .openHand) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.line.setFill()
        NSRect(x: 13, y: 47, width: bounds.width - 26, height: 1).fill()
        for x: CGFloat in [-5, 0, 5] {
            for y: CGFloat in [-2.5, 2.5] {
                box(
                    NSRect(x: grip.midX + x - 1.25, y: grip.midY + y - 1.25, width: 2.5, height: 2.5),
                    1.25, .muted.withAlphaComponent(0.6))
            }
        }
    }
}

@MainActor
final class ShotPanel: NSPanel, NSWindowDelegate {
    weak var memory: MemoryCenter?
    var deskToken = UUID()
    private static let toolbarHeight: CGFloat = 103
    private static let editorMinimum = NSSize(width: 478, height: 109 + toolbarHeight)
    let canvas: ShotCanvas
    let library: WordLibrary
    private let root = CanvasView(frame: .zero)
    let dragHandle = CarryView(frame: NSRect(x: 218, y: 8, width: 37, height: 32))
    private let tools = ShotToolbar(frame: .zero)
    private let pinButton = iconButton("pin", "钉在桌面上　⌘P")
    private let undoButton = iconButton("arrow.uturn.backward", "撤销标注　⌘Z")
    private let colorButton = ActionButton("选择标注颜色")
    private let copyButton = ActionButton("复制　⌘C")
    private let saveButton = iconButton("square.and.arrow.down", "另存为 PNG　⌘S")
    private let actions = ShotActionsBar(frame: .zero)
    private(set) var result: ShotResultPanel?
    private var scan: Task<Void, Never>?
    private var maskingInProgress = false {
        didSet {
            dragHandle.alphaValue = maskingInProgress ? 0.35 : 1
            for button in [copyButton, saveButton, pinButton] {
                button.isEnabled = !maskingInProgress
                button.alphaValue = maskingInProgress ? 0.4 : 1
            }
        }
    }
    private var canShare: Bool { !maskingInProgress && !canvas.drawingMask }
    private var previousSize = NSSize.zero
    var didClose: () -> Void = {}
    var extraMenu: (NSMenu) -> Void {
        get { actions.extraMenu }
        set { actions.extraMenu = newValue }
    }
    func carryPNG() throws -> Data {
        guard canShare, canvas.image.size.width * canvas.image.size.height <= 8_000_000 else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        return try canvas.png()
    }
    func companionImage() -> CGImage? {
        guard canShare else { return nil }
        endAnalysis()
        return try? canvas.analysisImage()
    }
    var imageTool: (ImageTool, CGImage) -> Void = { _, _ in }
    var regionTool: (RegionTool) -> Void = { _ in }
    override var canBecomeKey: Bool { true }

    init(_ image: NSBitmapImageRep, library: WordLibrary) {
        self.library = library
        canvas = ShotCanvas(image)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let area = screen.visibleFrame
        let size = canvas.image.size
        let scale = min(
            1 / screen.backingScaleFactor, area.width * 0.78 / size.width, area.height * 0.72 / size.height)
        let w = max(Self.editorMinimum.width, round(size.width * scale))
        let h = max(Self.editorMinimum.height, round(size.height * scale) + Self.toolbarHeight)
        super.init(
            contentRect: NSRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h),
            styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Life Partner · 截图"
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .aqua)
        minSize = Self.editorMinimum
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.paper.cgColor
        root.layer?.cornerRadius = 13
        root.layer?.masksToBounds = true
        contentView = root
        root.addSubview(canvas)
        root.addSubview(tools)
        canvas.changed = { [weak self] in
            guard let self else { return }
            dragHandle.needsDisplay = true
            undoButton.isEnabled = !canvas.marks.isEmpty
            endAnalysis()
        }
        canvas.willDraw = { [weak self] in self?.endAnalysis() }
        canvas.requestMenu = { [weak self] in self?.contextMenu($0) }
        canvas.unpin = { [weak self] in self?.togglePin() }
        for (index, tool) in [MarkTool.pen, .arrow, .box, .text].enumerated() {
            let button = ActionButton(tool.rawValue)
            button.frame = NSRect(x: 9 + 34 * index, y: 8, width: 32, height: 32)
            button.paint = { [weak self] r, hover in
                let active = self?.canvas.tool == tool
                if active || hover { box(r, 9, active ? NSColor(0xD8F3DF) : .line) }
                symbol(tool.icon, r, 15, active ? .accent : .ink)
            }
            button.actionBlock = { [weak self] in self?.select(tool) }
            tools.addSubview(button)
        }
        colorButton.paint = { [weak self] r, hover in
            if hover { box(r, 10, .line) }
            box(r.insetBy(dx: 7, dy: 7), 9, self?.canvas.color ?? .systemRed, border: .lightGray)
        }
        colorButton.actionBlock = { [weak self] in self?.chooseColor() }
        colorButton.frame = NSRect(x: 147, y: 8, width: 32, height: 32)
        tools.addSubview(colorButton)
        undoButton.isEnabled = false
        undoButton.actionBlock = { [weak self] in self?.canvas.undoMark() }
        undoButton.frame = NSRect(x: 182, y: 8, width: 32, height: 32)
        tools.addSubview(undoButton)
        dragHandle.toolTip = "拖出标注后的 PNG 文件 · 可放入 Finder 或网页上传区"
        dragHandle.setAccessibilityLabel("拖出成品截图")
        dragHandle.preview = { [weak canvas] rect in canvas?.thumbnail(rect) }
        dragHandle.picture = { [weak self] in
            guard let self, canShare, !dragHandle.isHidden else { return nil }
            return .png(try canvas.png())
        }
        tools.addSubview(dragHandle)
        tools.frame = NSRect(x: 0, y: 0, width: w, height: Self.toolbarHeight)
        tools.toolTip = "拖动工具栏空白处移动截图"
        actions.frame = NSRect(x: (w - 420) / 2, y: 52, width: 420, height: 46)
        actions.autoresizingMask = [.minXMargin, .maxXMargin]
        actions.onRead = { [weak self] in self?.analyze($0) }
        actions.onImage = { [weak self] tool in
            guard let self, canShare else { return }
            endAnalysis()
            do { imageTool(tool, try canvas.analysisImage()) } catch { NSApp.presentError(error) }
        }
        actions.onRegion = { [weak self] tool in
            guard let self else { return }
            endAnalysis()
            guard !canvas.marks.contains(where: { $0.tool == .mask }) else {
                actions.status = "实时画面不含打码，请重新框选不含隐私的区域"
                return
            }
            regionTool(tool)
        }
        actions.onMask = { [weak self] in self?.select(.mask) }
        actions.onCancel = { [weak self] in self?.endAnalysis() }
        tools.addSubview(actions)
        let close = iconButton("xmark", "关闭截图　Esc")
        close.actionBlock = { [weak self] in self?.close() }
        saveButton.actionBlock = { [weak self] in self?.saveFile() }
        pinButton.actionBlock = { [weak self] in self?.togglePin() }
        copyButton.actionBlock = { [weak self] in self?.copyImage() }
        copyButton.paint = { r, hover in
            box(r, 10, hover ? .accent : .ink)
            text("复制", r, 13, .semibold, .white, .center)
        }
        for (button, offset, width) in [
            (close, 41, 32), (copyButton, 110, 64), (saveButton, 150, 32), (pinButton, 185, 32),
        ] {
            button.frame = NSRect(x: w - CGFloat(offset), y: 8, width: CGFloat(width), height: 32)
            button.autoresizingMask = [.minXMargin]
            tools.addSubview(button)
        }
        delegate = self
        layoutContents()
    }

    func select(_ tool: MarkTool) {
        endAnalysis()
        canvas.tool = tool
        actions.masking = tool == .mask
        for view in tools.subviews { view.needsDisplay = true }
    }

    func endAnalysis() {
        maskingInProgress = false
        scan?.cancel()
        scan = nil
        if let result {
            let containedText = result.action == .text
            removeChildWindow(result)
            result.close()
            self.result = nil
            if containedText { memory?.changed(.ocr) }
        }
        if canvas.selectRegion != nil { canvas.selectRegion = nil }
        actions.status = nil
        actions.active = nil
    }

    func chooseRegion(for action: ShotAction) {
        endAnalysis()
        actions.status = "在图上拖动框选「\(action.rawValue)」范围　Esc 取消"
        canvas.selectRegion = { [weak self] in self?.analyze(action, region: $0) }
        makeKey()
    }

    func analyze(_ action: ShotAction, region: NSRect? = nil) {
        endAnalysis()
        guard !canvas.pinned else { return }
        if action == .translate, let manager = memory?.app.modules, !manager.allows(.language) {
            manager.show("translate")
            return
        }
        if action == .redact {
            select(.mask)
            maskingInProgress = true
            actions.status = "正在本机查找人脸、手机号和邮箱…"
        } else {
            actions.active = action
            let panel = ShotResultPanel(editor: self, action: action, cropped: region != nil)
            result = panel
            addChildWindow(panel, ordered: .above)
            panel.position()
            panel.makeKeyAndOrderFront(nil)
        }
        do {
            let snapshot = try canvas.analysisImage()
            scan = Task { [weak self] in
                do {
                    let reading = try await ShotScanner.shared.read(action, image: snapshot, region: region)
                    guard !Task.isCancelled, let self else { return }
                    self.scan = nil
                    if action == .redact {
                        self.maskingInProgress = false
                        if !reading.masks.isEmpty {
                            self.canvas.append(
                                ShotMark(
                                    tool: .mask, color: .black, thickness: 0,
                                    points: [], masks: reading.masks))
                        }
                        let count = reading.masks.count
                        self.actions.status = count == 0 ? "未找到人脸、手机号或邮箱，请手动框选打码" : "已打码 \(count) 处，请核对并拖动补漏　⌘Z 撤销"
                    } else {
                        self.result?.show(reading)
                        if action == .text { self.memory?.changed(.ocr) }
                    }
                } catch {
                    if !Task.isCancelled { self?.scanFailed() }
                }
            }
        } catch { scanFailed() }
    }

    private func scanFailed() {
        endAnalysis()
        actions.status = "识别失败，请重试或换一张清晰的图片"
    }

    func windowWillClose(_ notification: Notification) {
        endAnalysis()
        didClose()
    }

    func windowDidResize(_ notification: Notification) { layoutContents() }
    func windowDidMove(_ notification: Notification) { result?.position() }
    private func layoutContents() {
        let top: CGFloat = canvas.pinned ? 0 : Self.toolbarHeight
        tools.frame.size.width = root.bounds.width
        canvas.frame = NSRect(x: 0, y: top, width: root.bounds.width, height: max(1, root.bounds.height - top))
        canvas.needsDisplay = true
        result?.position()
    }

    @objc func togglePin() {
        guard canShare else { return }
        endAnalysis()
        let pinned = !canvas.pinned
        canvas.pinned = pinned
        tools.isHidden = pinned
        root.layer?.cornerRadius = pinned ? 0 : 13
        root.layer?.backgroundColor = (pinned ? NSColor.clear : NSColor.paper).cgColor
        canvas.toolTip = pinned ? "拖动移位，双击继续编辑，右键复制或保存" : nil
        var rect = frame
        if pinned {
            previousSize = rect.size
            let image = canvas.image.size
            let scale = min(rect.width / image.width, (rect.height - Self.toolbarHeight) / image.height)
            minSize = NSSize(width: 1, height: 1)
            rect.size = NSSize(
                width: max(1, round(image.width * scale)), height: max(1, round(image.height * scale)))
            rect.origin = NSPoint(
                x: frame.midX - rect.width / 2, y: frame.midY - Self.toolbarHeight / 2 - rect.height / 2)
        } else {
            rect.origin = NSPoint(
                x: frame.midX - previousSize.width / 2,
                y: frame.midY + Self.toolbarHeight / 2 - previousSize.height / 2)
            rect.size = previousSize
            minSize = Self.editorMinimum
            if let visible = screen?.visibleFrame {
                rect.origin.x = max(visible.minX, min(rect.minX, visible.maxX - rect.width))
                rect.origin.y = max(visible.minY, min(rect.minY, visible.maxY - rect.height))
            }
        }
        setFrame(rect, display: true)
        layoutContents()
        invalidateCursorRects(for: canvas)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard canvas.pinned else { return frameSize }
        let ratio = canvas.image.size.width / canvas.image.size.height
        return NSSize(width: frameSize.width, height: max(1, frameSize.width / ratio))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            cancelOperation(nil)
            return true
        }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "c": copyImage()
        case "s": saveFile()
        case "p": togglePin()
        case "z": canvas.undoMark()
        case "w": close()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        if result != nil || actions.status != nil { endAnalysis() } else { close() }
    }

    private func contextMenu(_ event: NSEvent) {
        let menu = NSMenu()
        for (title, action) in [
            (canvas.pinned ? "继续编辑" : "钉在桌面上", #selector(togglePin)), ("复制", #selector(copyImage)),
            ("另存为 PNG…", #selector(saveFile)), ("关闭截图", #selector(close)),
        ] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        NSMenu.popUpContextMenu(menu, with: event, for: canvas)
    }

    private func chooseColor() {
        let menu = NSMenu()
        for (label, color) in [
            ("红色", 0xFA5146), ("橙色", 0xFFAD21), ("绿色", 0x14AE72),
            ("蓝色", 0x3286FE), ("白色", 0xFFFFFF), ("黑色", 0x161616),
        ] {
            let item = menu.addItem(withTitle: label, action: #selector(selectColor(_:)), keyEquivalent: "")
            item.tag = color
            item.target = self
            if canvas.color == NSColor(color) { item.state = .on }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 33), in: colorButton)
    }

    @objc private func selectColor(_ item: NSMenuItem) {
        canvas.color = NSColor(item.tag)
        colorButton.needsDisplay = true
    }

    @objc private func saveFile() {
        guard canShare else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue =
            "截图 " + Date().formatted(.iso8601).replacingOccurrences(of: ":", with: "-") + ".png"
        panel.beginSheetModal(for: self) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do { try self.canvas.png().write(to: url, options: .atomic) } catch { NSApp.presentError(error) }
        }
    }

    @objc private func copyImage() {
        guard canShare else { return }
        do {
            try copy(to: .general)
            copyButton.paint = { r, _ in
                box(r, 10, .accent)
                text("已复制", r, 12, .semibold, .white, .center)
            }
            copyButton.needsDisplay = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.copyButton.paint = { r, hover in
                    box(r, 10, hover ? .accent : .ink)
                    text("复制", r, 13, .semibold, .white, .center)
                }
                self?.copyButton.needsDisplay = true
            }
        } catch { NSApp.presentError(error) }
    }

    func copy(to pasteboard: NSPasteboard) throws {
        guard canShare else { throw CocoaError(.userCancelled) }
        let data = try canvas.png()
        pasteboard.clearContents()
        guard pasteboard.setData(data, forType: .png) else { throw CocoaError(.fileWriteUnknown) }
    }
}
