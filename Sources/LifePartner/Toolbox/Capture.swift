import AppKit
import UniformTypeIdentifiers

@MainActor
final class Capture: NSObject {
    enum Mode: CaseIterable {
        case area, window, full, delayed
        var arguments: [String] {
            switch self {
            case .area: ["-i"]
            case .window: ["-i", "-w"]
            case .full: ["-m"]
            case .delayed: ["-m", "-T", "3"]
            }
        }
    }

    private let library: WordLibrary
    init(library: WordLibrary) { self.library = library }
    let live = LiveCenter()
    let attachments = AttachmentCache()
    var attachmentEnabled = true {
        didSet {
            for editor in editors { editor.dragHandle.isHidden = !attachmentEnabled }
            if !attachmentEnabled { attachments.clear() }
        }
    }
    var allowed: () -> Bool = { true }
    private var picker: RegionPicker?
    private var capturing = false
    var imageTool: (ImageTool, CGImage) -> Void = { _, _ in }
    var measured: (CGDirectDisplayID, CGRect) -> Void = { _, _ in }
    var captured: () -> Void = {}
    weak var memory: MemoryCenter?
    weak var companions: Companions?
    var activity: (Bool) -> Void = { _ in }
    private(set) var editors = [ShotPanel]()

    func begin(_ mode: Mode = .area) {
        guard allowed(), !capturing, NSApp.modalWindow == nil else { return }
        capturing = true
        activity(true)
        // Let the transient menu and popover disappear before selection begins.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            if mode == .area && CGPreflightScreenCaptureAccess() {
                self?.pick(nil)
            } else {
                self?.selectRegion(mode)
            }
        }
    }

    private weak var returnPanel: NSWindow?
    func beginLive(_ tool: RegionTool, preset: WatchSettings? = nil, hiding panel: NSWindow? = nil) {
        guard live.allowed(tool), !capturing, NSApp.modalWindow == nil else { return }
        returnPanel = panel
        panel?.orderOut(nil)
        capturing = true
        activity(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.pick(tool, preset: preset) }
    }

    /// A one-shot consumer uses the same picker and permission path as the editor.
    /// Cancellation restores the invoking window without accidentally opening a normal editor.
    // Reuse only the rubber-band overlay for AX picking. No pixels, recording
    // permission, fallback desktop clicks or handoff to the screenshot editor.
    private var pickingControl = false
    func selectControl(hiding panel: NSWindow?, completion: @escaping (CGPoint?) -> Void) -> Bool {
        guard !capturing, NSApp.modalWindow == nil else { return false }
        panel?.orderOut(nil)
        capturing = true
        pickingControl = true
        activity(true)
        picker = RegionPicker(hint: "框选播放器按钮 · 将按钮放在框的中心 · Esc 取消") { [weak self, weak panel] choice in
            guard let self else { return }
            picker = nil
            pickingControl = false
            finishCapture()
            let point: CGPoint?
            if case .region(let display, let r) = choice {
                let bounds = CGDisplayBounds(display)
                point = CGPoint(x: bounds.minX + r.midX, y: bounds.minY + r.midY)
            } else {
                point = nil
            }
            completion(point)
            if let panel, panel.contentView != nil { panel.makeKeyAndOrderFront(nil) }
        }
        return true
    }
    func cancelControl() { if pickingControl { picker?.finish(.cancel) } }
    private var handoff: ((CGImage?, RegionSource?) -> Void)?
    func frame(for label: String, hiding window: NSWindow?, _ consume: @escaping (CGImage?, RegionSource?) -> Void)
    {
        guard allowed(), !capturing, NSApp.modalWindow == nil else { return }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            explain("请允许录屏后重试", "在系统设置 → 隐私与安全性 → 录屏与系统录音中允许 Life Partner。")
            return
        }
        capturing = true
        handoff = { [weak window] image, source in
            window?.makeKeyAndOrderFront(nil)
            consume(image, source)
        }
        window?.orderOut(nil)
        activity(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.pick(nil, title: label) }
    }
    private func pick(_ tool: RegionTool?, title: String? = nil, preset: WatchSettings? = nil) {
        let hint = tool.map { $0.rawValue + "　拖动框选区域　Esc 取消" } ?? "拖动框选　空格切换窗口截图　Esc 取消"
        picker = RegionPicker(hint: title.map { $0 + "  ·  拖动框选  ·  Esc 取消" } ?? hint, ruler: tool == .ruler) {
            [weak self] choice in
            guard let self else { return }
            picker = nil
            switch choice {
            case .cancel: finishCapture()
            case .window:
                if tool == nil && handoff == nil { selectRegion(.window) } else { finishCapture() }
            case .region(let id, let rect):
                if tool == .ruler {
                    finishCapture()
                    measured(id, rect)
                    return
                }
                Task { @MainActor in
                    do {
                        try await Task.sleep(for: .milliseconds(100))
                        let (source, image) = try await RegionSource.resolve(
                            id: id, rect: rect, screenshot: tool == nil)
                        let deliver = handoff
                        handoff = nil
                        finishCapture()
                        if let deliver {
                            if image != nil { captured() }
                            deliver(image, source)
                        } else if let tool {
                            live.begin(tool, source: source, editor: nil, preset: preset)
                        } else if let image {
                            captured()
                            edit(NSBitmapImageRep(cgImage: image), source: source)
                        }
                    } catch {
                        let custom = handoff != nil
                        finishCapture()
                        if tool == nil && !custom && CGPreflightScreenCaptureAccess() {
                            // Keep the system's interactive screenshot path available on unsupported configurations.
                            capturing = true
                            activity(true)
                            selectRegion(.area)
                            return
                        }
                        let alert = NSAlert()
                        alert.messageText = "无法读取选区"
                        alert.informativeText = "请检查显示器和「隐私与安全 → 录屏与系统录音」中的 Life Partner 权限。"
                        alert.addButton(withTitle: "打开设置")
                        alert.addButton(withTitle: "取消")
                        if alert.runModal() == .alertFirstButtonReturn {
                            NSWorkspace.shared.open(
                                URL(
                                    string:
                                        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                                )!)
                        }
                    }
                }
            }
        }
    }

    private func selectRegion(_ mode: Mode) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent("Selection.png")
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = mode.arguments + ["-x", "-o", "-d", "-t", "png", file.path]
            task.terminationHandler = { [self] process in
                let success = process.terminationStatus == 0
                DispatchQueue.main.async {
                    defer {
                        self.finishCapture()
                        try? FileManager.default.removeItem(at: folder)
                    }
                    guard success, FileManager.default.fileExists(atPath: file.path) else { return }
                    do {
                        let data = try Data(contentsOf: file)
                        guard let image = NSBitmapImageRep(data: data) else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        self.captured()
                        self.edit(image)
                    } catch { NSApp.presentError(error) }
                }
            }
            try task.run()
        } catch {
            finishCapture()
            try? FileManager.default.removeItem(at: folder)
            NSApp.presentError(error)
        }
    }

    private func finishCapture() {
        capturing = false
        activity(false)
        returnPanel?.orderFrontRegardless()
        returnPanel = nil
        let cancel = handoff
        handoff = nil
        cancel?(nil, nil)
    }

    func edit(_ image: NSBitmapImageRep, pinned: Bool = false, source: RegionSource? = nil) {
        guard allowed() else { return }
        let editor = ShotPanel(image, library: library)
        editor.dragHandle.cache = attachments
        editor.dragHandle.isHidden = !attachmentEnabled
        editor.imageTool = imageTool
        editor.memory = memory
        editor.extraMenu = { [weak self, weak editor] menu in
            if let editor { self?.companions?.menu(menu, editor: editor, source: source) }
        }
        editor.regionTool = { [weak self, weak editor] tool in
            guard let self, let editor else { return }
            if let source { live.begin(tool, source: source, editor: editor) } else { beginLive(tool) }
        }
        editors.append(editor)
        editor.didClose = { [weak self, weak editor] in self?.editors.removeAll { $0 === editor } }
        if pinned {
            editor.togglePin()
            editor.orderFrontRegardless()
        } else {
            NSApp.activate()
            editor.makeKeyAndOrderFront(nil)
        }
    }
}

extension Capture {
    var groups: [ToolGroup] {
        [
            ToolGroup(
                scope: .screen, title: "屏幕截图",
                items: [
                    Tool(id: "area", title: "区域截图", symbol: "crop", help: "拖动选择截图区域") { self.begin(.area) },
                    Tool(id: "window", title: "窗口截图", symbol: "macwindow", help: "点选要截取的窗口") {
                        self.begin(.window)
                    },
                    Tool(id: "full", title: "全屏截图", symbol: "display", help: "截取整个主屏幕") { self.begin(.full) },
                    Tool(id: "delay", title: "延时截图", symbol: "timer", help: "3 秒后截取主屏幕") { self.begin(.delayed) },
                ]),
            ToolGroup(
                scope: .image, title: "图片与贴图",
                items: [
                    Tool(id: "paste", title: "剪贴板贴图", symbol: "doc.on.clipboard", help: "将剪贴板中的图片直接钉在桌面") {
                        if !self.pinClipboard(.general) {
                            let alert = NSAlert()
                            alert.messageText = "剪贴板里没有可用的图片"
                            alert.informativeText = "先拷贝一张图片，再使用剪贴板贴图。"
                            alert.addButton(withTitle: "知道了")
                            NSApp.activate()
                            alert.runModal()
                        }
                    },
                    Tool(id: "open", title: "打开图片", symbol: "photo", help: "选择本机图片进行标注、复制或贴图") {
                        self.openImage()
                    },
                ], menu: { self.imageMenu() }, menuTitle: { "图片管理（\(self.editors.count)）" }),
        ]
    }

    func pinClipboard(_ pasteboard: NSPasteboard) -> Bool {
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type), let image = NSBitmapImageRep(data: data) {
                edit(image, pinned: true)
                return true
            }
        }
        if let url =
            (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .first,
            url.isFileURL, let image = try? Self.readImage(url)
        {
            edit(image, pinned: true)
            return true
        }
        return false
    }

    static func readImage(_ url: URL) throws -> NSBitmapImageRep {
        guard url.isFileURL, let image = NSImage(contentsOf: url),
            let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data)
        else { throw CocoaError(.fileReadCorruptFile) }
        return bitmap
    }

    private func openImage() {
        let chooser = NSOpenPanel()
        chooser.title = "打开图片进行标注"
        chooser.allowedContentTypes = [.image]
        chooser.canChooseDirectories = false
        chooser.allowsMultipleSelection = false
        NSApp.activate()
        guard chooser.runModal() == .OK, let url = chooser.url else { return }
        do { edit(try Self.readImage(url)) } catch { NSApp.presentError(error) }
    }

    private func imageMenu() -> NSMenu {
        let menu = NSMenu()
        if editors.isEmpty {
            menu.addItem(withTitle: "还没有打开的图片", action: nil, keyEquivalent: "")
        }
        for (index, editor) in editors.enumerated().reversed() {
            let size = editor.canvas.image.size
            let state = editor.canvas.pinned ? (editor.isVisible ? "已钉住" : "已隐藏") : "编辑中"
            let item = menu.addItem(
                withTitle: "图片 \(index+1)　\(Int(size.width)) × \(Int(size.height))　\(state)",
                action: #selector(reveal(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = editor
        }
        let pins = editors.filter { $0.canvas.pinned }
        if !pins.isEmpty {
            menu.addItem(.separator())
            let hide = pins.contains(where: \.isVisible)
            menu.addItem(withTitle: hide ? "隐藏所有贴图" : "显示所有贴图", action: #selector(togglePins), keyEquivalent: "")
                .target = self
        }
        return menu
    }

    @objc private func reveal(_ sender: NSMenuItem) {
        guard let panel = sender.representedObject as? ShotPanel, editors.contains(panel) else { return }
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func togglePins() {
        let pins = editors.filter { $0.canvas.pinned }
        let hide = pins.contains(where: \.isVisible)
        for panel in pins {
            if hide { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
        }
    }
}
