import AppKit
import BuddyCore
import UniformTypeIdentifiers

enum DropKind {
    case image, imageFile, files, text, link
    @MainActor static func detect(_ board: NSPasteboard) -> Self? {
        guard let types = board.types,
            !types.contains(where: { ClipboardHistory.privateTypes.contains($0.rawValue) })
        else { return nil }
        if types.contains(.fileURL) {
            if board.pasteboardItems?.count == 1, let raw = board.string(forType: .fileURL),
                let url = URL(string: raw), url.isFileURL, PocketItem(payload: .file(url)).imageFile
            {
                return .imageFile
            }
            return .files
        }
        if types.contains(.URL) { return .link }
        if types.contains(.png) || types.contains(.tiff) { return .image }
        return types.contains(.string) ? .text : nil
    }
    var actions: [DropAction] {
        switch self {
        case .image: [.mask, .ocr, .compress, .store, .pin, .edit]
        case .imageFile: Self.image.actions + [.users]
        case .text: [.translate, .speak, .log, .store, .copy, .qr]
        case .files: [.shelf, .copyPath, .finder, .store, .copy, .preview, .users]
        case .link: [.web, .qr, .readLater, .store, .copy, .translate]
        }
    }
    @MainActor func visibleActions(in modules: ModuleManager) -> [DropAction] {
        actions.filter { $0 != .users || modules.allows(.fileUse) }
    }
}

enum DropAction: String {
    case mask = "打码"
    case ocr = "取字"
    case compress = "压缩"
    case pin = "贴图"
    case edit = "标注"
    case translate = "翻译"
    case speak = "读英文"
    case log = "补记"
    case qr = "二维码"
    case web = "浏览器"
    case readLater = "稍后读"
    case copyPath = "复制路径"
    case finder = "定位"
    case store = "暂存"
    case shelf = "收下并打开"
    case copy = "复制"
    case preview = "快速查看"
    case users = "谁在用"
    var icon: String {
        switch self {
        case .mask: "rectangle.fill"
        case .ocr: "text.viewfinder"
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .pin: "pin"
        case .edit: "pencil.tip"
        case .translate: "character.bubble"
        case .speak: "speaker.wave.2"
        case .log: "square.and.pencil"
        case .qr: "qrcode"
        case .web: "safari"
        case .readLater: "book"
        case .copyPath: "link"
        case .finder: "folder"
        case .store: "backpack"
        case .shelf: "tray.and.arrow.down"
        case .copy: "doc.on.doc"
        case .preview: "eye"
        case .users: "magnifyingglass.circle"
        }
    }
    var owner: PartnerModule {
        switch self {
        case .mask, .ocr, .pin, .edit: .screenshots
        case .compress, .qr: .images
        case .translate, .speak: .language
        case .log: .quickLog
        case .users: .fileUse
        default: .pocket
        }
    }
    @MainActor func slot(_ modules: ModuleManager) -> (String, String, String) {
        modules.allows(owner) ? (rawValue, rawValue, icon) : ("none", "已停用", "minus")
    }
}

extension Workbench {
    func openSystemFile(_ files: [URL], archive: Bool = false) -> Bool {
        guard !files.isEmpty,
            files.allSatisfy({ url in
                url.isFileURL
                    && (archive
                        ? url.pathExtension.lowercased() == "zip"
                        : url.pathExtension.lowercased() == "pdf" || PocketItem(payload: .file(url)).imageFile)
            }),
            let appURL = NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: archive ? "com.apple.archiveutility" : "com.apple.Preview")
        else { return false }
        NSWorkspace.shared.open(files, withApplicationAt: appURL, configuration: .init(), completionHandler: nil)
        return true
    }
    /// Only the selected destination decodes the payload. Discarded drags never enter the backpack.
    @discardableResult func handleDrop(_ action: DropAction, board source: NSPasteboard) -> Bool {
        guard app.modules.allows(.dropWheel), app.modules.allows(action.owner),
            !app.deskGuard.active, !app.pet.capturing, !app.pet.temporarilyHidden,
            let kind = DropKind.detect(source), kind.actions.contains(action)
        else { return false }
        func fail(_ reason: String) -> Bool {
            app.pet.handFeedback(reason, heading: "拖放轮盘")
            return false
        }
        if action == .store || action == .shelf {
            let success = bag.accept(source)
            if let hint = bag.message { _ = fail(hint) }
            if success && action == .shelf { openBag() }
            return success
        }
        if action == .users {
            let urls = Backpack.files(source)
            guard !urls.isEmpty else { return fail("请选择访达里的文件、文件夹或磁盘") }
            fileUse.show(urls)
            return true
        }
        let incoming = Backpack(nil)
        guard incoming.accept(source), incoming.message == nil, let first = incoming.items.first
        else { return fail(incoming.message ?? "无法读取拖来的内容") }
        let files = incoming.items.compactMap(\.fileURL)
        switch action {
        case .store, .shelf, .users: return false
        case .copy:
            board.clearContents()
            return board.writeObjects(incoming.items.map(\.writer))
        case .copyPath: copyText(files.map(\.path).joined(separator: "\n"), to: board)
        case .finder: NSWorkspace.shared.activateFileViewerSelecting(files)
        case .preview:
            return openSystemFile(files) || fail("预览支持 PDF 和图片")
        case .readLater, .web:
            guard case .link(let url) = first.payload else { return false }
            if action == .web { return NSWorkspace.shared.open(url) }
            guard bag.store(.link(url)) else { return fail(bag.message ?? "背包已满") }
            if !bag.isReading(first) { bag.toggleReading(url) }
        case .qr, .speak, .translate, .log:
            guard first.fileURL == nil, !first.imageFile else { return false }
            let text = first.title
            switch action {
            case .qr: qr(text)
            case .translate: app.language.show(text)
            case .speak:
                guard text.count <= 3000, text.contains(where: { $0.isASCII && $0.isLetter }) else {
                    return fail("请拖入 3000 字内的英文")
                }
                app.language.library.player.toggle(text, id: first.id)
            case .log:
                guard text.count <= 500 else { return fail("补记请用 500 字内的短句") }
                quickLog.show(text)
            default: return false
            }
        case .edit, .mask, .ocr, .compress, .pin:
            guard first.imageFile else { return false }
            do {
                let image = try pocketImage(first)
                if action == .compress {
                    guard let cg = image.cgImage else { return false }
                    imageStudio(.compress, cg)
                } else {
                    capture.edit(image, pinned: action == .pin)
                    if action == .mask { capture.editors.last?.select(.mask) }
                    if action == .ocr { capture.editors.last?.analyze(.text) }
                }
            } catch { return fail(error.localizedDescription) }
        }
        return true
    }
}

/// AppKit hands the active drag from the pet to the wheel at reveal time.
@MainActor final class RingDropSurface: NSView {
    weak var ring: ToolRing?
    private func update(_ sender: NSDraggingInfo, release: Bool = false) -> Bool {
        guard let window, let ring else { return false }
        let point = window.convertPoint(toScreen: sender.draggingLocation)
        return ring.dragSelection(at: point, board: sender.draggingPasteboard, release: release)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        // The handoff starts over the neutral center. Stay eligible for updates until the user picks a sector.
        guard ring?.showingDrop == true else { return [] }
        _ = update(sender)
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { ring?.exitDropSurface() }
    override func draggingEnded(_ sender: NSDraggingInfo) { ring?.endDrop() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { update(sender, release: true) }
}
