import AppKit
import SwiftUI

/// A child panel keeps text selection and ⌘C separate from the editor's image shortcuts.
@MainActor final class ShotResultPanel: NSPanel {
    private weak var editor: ShotPanel?
    let action: ShotAction
    let cropped: Bool
    private(set) var reading: ShotReading?
    override var canBecomeKey: Bool { true }

    init(editor: ShotPanel, action: ShotAction, cropped: Bool) {
        self.editor = editor
        self.action = action
        self.cropped = cropped
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 354, height: 136),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .aqua)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        title = "Life Partner · " + action.rawValue
        updateContent()
    }

    func show(_ reading: ShotReading) {
        self.reading = reading
        if !reading.lines.isEmpty {
            setContentSize(NSSize(width: 354, height: action == .translate ? 390 : 282))
        }
        updateContent()
        position()
    }

    private func updateContent() {
        guard let editor else { return }
        let view = ShotResults(
            library: editor.library, memory: editor.memory,
            action: action, cropped: cropped, reading: reading,
            select: { [weak editor, action] in editor?.chooseRegion(for: action) },
            full: { [weak editor, action] in editor?.analyze(action) },
            dismiss: { [weak self] in self?.cancelOperation(nil) })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        contentView = host
    }

    func position() {
        guard let editor, let visible = editor.screen?.visibleFrame else { return }
        let anchor = editor.frame
        let width = frame.width
        let height = frame.height
        var x = anchor.maxX + 8
        var y = anchor.maxY - height
        if x + width > visible.maxX {
            if anchor.minX - width - 8 >= visible.minX {
                x = anchor.minX - width - 8
            } else {
                x = anchor.maxX - width - 8
                y = anchor.minY - height - 8
                if y < visible.minY { y = anchor.maxY - 96 - height }
            }
        }
        setFrameOrigin(
            NSPoint(
                x: max(visible.minX, min(x, visible.maxX - width)),
                y: max(visible.minY, min(y, visible.maxY - height))))
    }

    override func cancelOperation(_ sender: Any?) {
        editor?.endAnalysis()
        editor?.makeKey()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            cancelOperation(nil)
            return true
        }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "w":
                cancelOperation(nil)
                return true
            case "z", "s", "p": return editor?.performKeyEquivalent(with: event) ?? false
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct ShotResults: View {
    let library: WordLibrary
    let memory: MemoryCenter?
    let action: ShotAction
    let cropped: Bool
    let reading: ShotReading?
    let select: () -> Void
    let full: () -> Void
    let dismiss: () -> Void
    @ShotState private var merge = false
    @ShotState private var preparing = false

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Text(action == .qr ? "二维码内容" : "截图" + action.rawValue).font(.system(size: 15, weight: .bold))
                Spacer()
                if cropped { Button("全图", action: full) }
                Button(action: select) {
                    Label(cropped ? "重新框选" : "框选", systemImage: "viewfinder")
                }
                .foregroundStyle(Color(nsColor: .accent))
                Button(action: dismiss) {
                    Image(systemName: "xmark").frame(width: 21, height: 21)
                }.help("关闭结果　Esc").accessibilityLabel("关闭结果")
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            if let reading {
                if reading.lines.isEmpty {
                    Text(action == .qr ? "未识别到二维码，请框选完整的码和白边。" : "未识别到文字，试试框选清晰的文字区域。")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if action == .translate {
                    ShotTranslation(source: reading.text, library: library)
                } else {
                    let output =
                        action == .qr
                        ? reading.lines.joined(separator: "\n\n") : (merge ? reading.continuousText : reading.text)
                    ShotText(value: output)
                    HStack {
                        if action == .text {
                            Toggle("合并换行", isOn: $merge).toggleStyle(.checkbox)
                        } else {
                            Text("\(reading.lines.count) 个结果 · 未打开链接").foregroundStyle(Color(nsColor: .muted))
                        }
                        Spacer()
                        if let memory, action == .text {
                            KeepButton(modules: memory.app.modules, source: .ocr, value: output)
                        }
                        ShotCopy(label: "复制全部", value: output)
                    }
                }
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(preparing ? "正在本机识别，首次准备可能需要十几秒…" : "正在本机识别…")
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task {
                        try? await Task.sleep(for: .seconds(2))
                        if !Task.isCancelled { preparing = true }
                    }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color(nsColor: .ink))
        .tint(Color(nsColor: .accent))
        .padding(16)
        .background(Color(nsColor: .paper), in: RoundedRectangle(cornerRadius: 14))
        .environment(\.colorScheme, .light)
    }
}

struct ShotCopy: View {
    let label: String
    let value: String
    @ShotState private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(value, forType: .string)
        } label: {
            Text(copied ? "已复制" : label)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 86, height: 29)
                .foregroundStyle(.white)
                .background(Color(nsColor: copied ? .accent : .ink), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onChange(of: value) { copied = false }
        .task(id: copied) {
            if copied {
                try? await Task.sleep(for: .seconds(1.2))
                if !Task.isCancelled { copied = false }
            }
        }
    }
}

struct ShotText: NSViewRepresentable {
    let value: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 9
        scroll.layer?.masksToBounds = true
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.isAutomaticLinkDetectionEnabled = false
        text.textContainerInset = NSSize(width: 6, height: 9)
        text.font = .systemFont(ofSize: 14)
        text.textColor = .ink
        text.backgroundColor = .white
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if let text = scroll.documentView as? NSTextView, text.string != value {
            text.string = value
            text.scrollToBeginningOfDocument(nil)
        }
    }
}

// The Command Line Tools SDK ships the State wrapper without the newer SwiftUIMacros plugin.
typealias ShotState<Value> = SwiftUI.State<Value>
