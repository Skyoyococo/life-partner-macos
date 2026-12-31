import AppKit
import SwiftUI

// Panels are created on demand. A close drops the hosting hierarchy and its transient state.
@MainActor final class DeskPanel: NSPanel {
    var dismiss: () -> Void = {}
    var onKeyDown: ((NSEvent) -> Bool)?
    var onBackground: (() -> Void)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyDown?(event) == true { return }
        super.sendEvent(event)
    }
    override func resignKey() {
        super.resignKey()
        onBackground?()
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { if attachedSheet == nil { close() } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, attachedSheet == nil {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor final class PanelRack: NSObject, NSWindowDelegate {
    private(set) var panels = [String: DeskPanel]()
    subscript(_ id: String) -> DeskPanel? { panels[id] }

    @discardableResult
    func present<V: View>(
        _ id: String, _ title: String, _ width: CGFloat, _ height: CGFloat,
        peek: Bool = false, fixed: Bool = true, replace: Bool = false,
        onClose: @escaping () -> Void = {}, @ViewBuilder content: () -> V
    ) -> DeskPanel {
        if let old = panels[id], !replace {
            #if LIFEPARTNER_PROFILE
                if ProcessInfo.processInfo.environment["LIFEPARTNER_COLD"] == "guideExport" { return old }
            #endif
            if !peek { NSApp.activate() }
            old.makeKeyAndOrderFront(nil)
            return old
        }
        close(id)
        var style: NSWindow.StyleMask = [.titled, .closable, .resizable]
        if peek { style.insert(.nonactivatingPanel) }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let size = NSSize(width: min(width, area.width - 24), height: min(height, area.height - 54))
        let panel = DeskPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = title
        panel.titlebarAppearsTransparent = true
        panel.appearance = NSAppearance(named: .aqua)
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .paper
        panel.animationBehavior = .none
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.level = fixed ? .floating : .normal
        panel.contentMinSize = NSSize(
            width: min(size.width, max(340, width * 0.83)), height: min(size.height, max(200, height * 0.72)))
        let root = content().frame(maxWidth: .infinity, maxHeight: .infinity)
            .tint(Color.lpGreen).foregroundStyle(Color.lpInk).environment(\.colorScheme, .light)
            .environment(\.locale, Locale(identifier: "zh-Hans")).background(Color.lpPaper)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        panel.setContentSize(size)
        panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.midY - panel.frame.height / 2))
        panel.dismiss = onClose
        panel.delegate = self
        panels[id] = panel
        #if LIFEPARTNER_PROFILE
            if let mode = ProcessInfo.processInfo.environment["LIFEPARTNER_COLD"],
                ["companion", "guideExport"].contains(mode)
            {
                // Profile real hosting hierarchies without taking keyboard focus.
                panel.alphaValue = 0
                panel.orderFront(nil)
                panel.contentView?.layoutSubtreeIfNeeded()
                return panel
            }
        #endif
        if !peek { NSApp.activate() }
        panel.makeKeyAndOrderFront(nil)
        return panel
    }
    func windowWillClose(_ note: Notification) {
        guard let panel = note.object as? DeskPanel, let key = panels.first(where: { $0.value === panel })?.key
        else { return }
        panels.removeValue(forKey: key)
        panel.dismiss()
        panel.dismiss = {}
        panel.onKeyDown = nil
        panel.onBackground = nil
        // A closed panel may remain AppKit's previous key window until the
        // next input event. These panels are never reused. Detach their SwiftUI
        // hierarchy after the current event, even on a sleeping display.
        DispatchQueue.main.async { [weak panel] in
            guard let panel, !panel.isVisible else { return }
            panel.contentView = nil
        }
    }
    func close(_ id: String) {
        // A module can close a panel from a task, outside the usual AppKit event pool.
        autoreleasepool { panels[id]?.close() }
    }
    func closeAll() { for id in Array(panels.keys) { close(id) } }
}

extension Color {
    static let lpGreen = Color(nsColor: .accent)
    static let lpInk = Color(nsColor: .ink)
    static let lpPaper = Color(nsColor: .paper)
    static let lpMint = Color(nsColor: NSColor(0xD9F1E4))
    static let lpMuted = Color(nsColor: .muted)
}

struct DeskTitle: View {
    let title: String
    let icon: String
    let subtitle: String
    init(_ title: String, _ icon: String, _ detail: String = "") {
        self.title = title
        self.icon = icon
        subtitle = detail
    }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.lpGreen).frame(width: 38, height: 38)
                .background(Color.lpMint, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 17, weight: .bold))
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Color.lpMuted).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
extension View {
    func sheetCard(_ padding: CGFloat = 12) -> some View {
        self.padding(padding).background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(nsColor: .line).opacity(0.88)))
    }
}

@MainActor func copyText(_ text: String, to board: NSPasteboard = .general) {
    board.clearContents()
    board.setString(text, forType: .string)
}

@MainActor func explain(_ heading: String, _ detail: String) {
    let a = NSAlert()
    a.messageText = heading
    a.informativeText = detail
    a.addButton(withTitle: "知道了")
    NSApp.activate()
    a.runModal()
}
