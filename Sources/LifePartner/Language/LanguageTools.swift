import AppKit
import SwiftUI

@MainActor final class LanguagePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor final class LanguageTools: NSObject, NSWindowDelegate {
    let library: WordLibrary
    var selection: SelectionReader
    private let defaults: UserDefaults?
    private(set) var translation: LanguagePanel?
    private(set) var book: LanguagePanel?
    private var badge: NSPanel?
    private var mouse: Any?
    private var start: NSPoint?
    private var lookup: Task<Void, Never>?
    private var translationPending = false
    private var hide: Task<Void, Never>?
    private let preference = "translation.selectionBadge"
    private let disableCopy = "translation.disableCopyFallback"
    private var compatible: Bool { defaults?.bool(forKey: disableCopy) != true }
    var moduleEnabled = true {
        didSet {
            guard moduleEnabled != oldValue else { return }
            monitor()
            if !moduleEnabled {
                translation?.close()
                book?.close()
                library.unload()
            }
        }
    }
    var observingSelection: Bool { mouse != nil }
    var available = { true }
    var group: ToolGroup {
        ToolGroup(
            title: "中英互译",
            items: [
                Tool(id: "translate", title: "划词翻译", symbol: "character.bubble", help: "选中文字后翻译 · 再按快捷键关闭") {
                    [weak self] in self?.toggleTranslation()
                },
                Tool(id: "words", title: "单词本", symbol: "books.vertical.fill", help: "收藏、搜索和复习生词") {
                    [weak self] in self?.showBook()
                },
            ], menu: { [weak self] in self?.menu() ?? NSMenu() }, menuTitle: { "划词设置" })
    }
    init(file: URL?, defaults: UserDefaults?, clipboard: ClipboardHistory, moduleEnabled: Bool = true) {
        self.moduleEnabled = moduleEnabled
        selection = SelectionReader(history: clipboard)
        self.defaults = defaults
        library = WordLibrary(file: file)
        super.init()
        library.open = { [weak self] in self?.showBook() }
        monitor()
    }
    private func menu() -> NSMenu {
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "划词后显示翻译图标", action: #selector(toggleBadge), keyEquivalent: "")
        item.target = self
        item.state = mouse == nil ? .off : .on
        let copy = menu.addItem(withTitle: "兼容取词（临时复制）", action: #selector(toggleCopy), keyEquivalent: "")
        copy.target = self
        copy.state = compatible ? .on : .off
        copy.toolTip = "无法直接取词时，向当前应用发送一次复制，取词后恢复原剪贴板。"
        menu.addItem(withTitle: "打开取词权限设置…", action: #selector(authorize), keyEquivalent: "").target = self
        return menu
    }
    @objc private func toggleCopy() {
        defaults?.set(compatible, forKey: disableCopy)
    }
    @objc private func toggleBadge() {
        defaults?.set(mouse == nil, forKey: preference)
        monitor()
        if mouse != nil && !AXIsProcessTrusted() { authorize() }
    }
    @objc func authorize() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            NSWorkspace.shared.open(
                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }
    func cancelPending() {
        lookup?.cancel()
        lookup = nil
        translationPending = false
        hide?.cancel()
        hide = nil
        badge?.orderOut(nil)
        badge = nil
    }
    private func monitor() {
        cancelPending()
        if let mouse {
            NSEvent.removeMonitor(mouse)
            self.mouse = nil
        }
        guard moduleEnabled, defaults?.bool(forKey: preference) == true else { return }
        mouse = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            guard let self, self.available() else { return }
            let point = NSEvent.mouseLocation
            if event.type == .leftMouseDown {
                self.cancelPending()
                self.start = point
            } else if let start = self.start,
                event.clickCount > 1 || hypot(point.x - start.x, point.y - start.y) > 4
            {
                self.start = nil
                self.request(at: point, badgeOnly: true)
            }
        }
    }

    private func request(at point: NSPoint, badgeOnly: Bool) {
        cancelPending()
        guard let pid = selection.frontmost(), pid != getpid() else {
            if !badgeOnly { show("") }
            return
        }
        translationPending = !badgeOnly
        lookup = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.translationPending = false }
            }
            if badgeOnly { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self, !Task.isCancelled, available(), selection.frontmost() == pid else { return }
            let result = await selection.read(
                pid: pid, badgeOnly: badgeOnly, compatible: compatible, active: available)
            guard !Task.isCancelled, available(), selection.frontmost() == pid else { return }
            if badgeOnly {
                if result == .range { showBadge(at: point, pid: pid) }
                return
            }
            switch result {
            case .text(let text): show(text)
            case .secure: show("", hint: "当前处于安全输入状态，已跳过取词。")
            case .noPermission: show("", hint: "需要允许跨应用取词。授权后请重新选中文字，再按快捷键。")
            default: show("", hint: "未能获取选中文字。请重新划词，或右键选「服务 → Life Partner 中英互译」。")
            }
        }
    }
    private func showBadge(at point: NSPoint, pid: pid_t?) {
        let button = iconButton("character.bubble", "中英互译")
        button.frame = NSRect(x: 0, y: 0, width: 32, height: 32)
        let panel = NSPanel(
            contentRect: button.bounds, styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false)
        button.actionBlock = { [weak self] in
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                self?.translateSelection()
            } else {
                self?.cancelPending()
            }
        }
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor(0xD8F3DF).cgColor
        button.layer?.cornerRadius = 10
        panel.contentView = button
        position(panel, at: point)
        badge = panel
        panel.orderFrontRegardless()
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.cancelPending() }
        }
    }

    private func toggleTranslation() {
        guard available() else { return }
        if translation?.isVisible == true || translationPending {
            cancelPending()
            translation?.close()
            return
        }
        translateSelection()
    }

    private func translateSelection() {
        guard available() else { return }
        if selection.frontmost() == getpid(), let text = NSApp.keyWindow?.firstResponder as? NSTextView,
            !(text.delegate is NSSecureTextField),
            text.selectedRange().length > 0
        {
            show((text.string as NSString).substring(with: text.selectedRange()))
        } else {
            request(at: NSEvent.mouseLocation, badgeOnly: false)
        }
    }

    @objc func translateSelection(
        _ pasteboard: NSPasteboard, userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard available(), let value = pasteboard.string(forType: .string),
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            error.pointee = "请先选择要翻译的文字。"
            return
        }
        show(value)
    }

    private func create(title: String, size: NSSize, nonactivating: Bool = false) -> LanguagePanel {
        var style: NSWindow.StyleMask = [.titled, .closable]
        if nonactivating { style.insert(.nonactivatingPanel) }
        let panel = LanguagePanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: style,
            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.hidesOnDeactivate = false
        panel.title = title
        panel.appearance = NSAppearance(named: .aqua)
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = .paper
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        return panel
    }
    private func position(_ panel: NSPanel, at point: NSPoint) {
        guard let frame = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame
        else { return }
        let size = panel.frame.size
        let x = min(frame.maxX - size.width - 4, point.x + 10)
        let y = point.y - size.height - 9 >= frame.minY ? point.y - size.height - 9 : point.y + 10
        panel.setFrameOrigin(NSPoint(x: max(frame.minX, x), y: max(frame.minY, min(frame.maxY - size.height, y))))
    }
    func show(_ text: String, hint: String? = nil) {
        guard moduleEnabled else { return }
        cancelPending()
        guard available() else { return }
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Borrow keyboard focus without activating Life Partner or raising its other windows.
        let panel =
            translation ?? create(title: "划词翻译", size: NSSize(width: 382, height: 395), nonactivating: true)
        translation = panel
        let host = NSHostingView(
            rootView: SelectionView(
                library: library, source: source, hint: hint,
                run: { [weak self] text in self?.show(text) }, authorize: { [weak self] in self?.authorize() }))
        host.sizingOptions = []
        panel.contentView = host
        if !panel.isVisible { position(panel, at: NSEvent.mouseLocation) }
        panel.makeKeyAndOrderFront(nil)
    }
    func showBook() {
        guard moduleEnabled else { return }
        guard available() else { return }
        if book == nil {
            library.load()
            let panel = create(title: "Life Partner", size: NSSize(width: 554, height: 480))
            let host = NSHostingView(rootView: WordBookView(library: library))
            host.sizingOptions = []
            panel.contentView = host
            panel.center()
            book = panel
        }
        NSApp.activate()
        book?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? LanguagePanel else { return }
        if panel === translation {
            cancelPending()
            translation = nil
        }
        if panel === book { book = nil }
    }
}

private struct SelectionView: View {
    let library: WordLibrary
    let source: String
    let hint: String?
    let run: (String) -> Void
    let authorize: () -> Void
    @ShotState private var input = ""
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("中英互译", systemImage: "character.bubble.fill").font(.headline)
                Spacer()
                if !source.isEmpty { Button("输入") { run("") } }
                Button("单词本") { library.open() }
            }
            if source.isEmpty {
                TextEditor(text: $input).font(.body).padding(8).background(
                    .white, in: RoundedRectangle(cornerRadius: 10))
                HStack {
                    Text("输入或粘贴中文、英文").foregroundStyle(.secondary)
                    Spacer()
                    Button("翻译") { run(input) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Divider()
                Text(hint ?? "在其他应用中选中文字后按划词快捷键，或右键选「服务 → Life Partner 中英互译」。")
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                if !AXIsProcessTrusted() {
                    Button("允许 Life Partner 跨应用取词…", action: authorize)
                }
            } else {
                ShotTranslation(source: source, library: library)
            }
        }.padding(16).background(Color(nsColor: .paper))
            .foregroundStyle(Color(nsColor: .ink)).tint(Color(nsColor: .accent)).font(.system(size: 12))
            .environment(\.colorScheme, .light)
    }
}
