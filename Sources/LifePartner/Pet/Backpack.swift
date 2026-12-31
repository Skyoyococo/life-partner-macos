import AppKit
import BuddyCore
import SwiftUI
import UniformTypeIdentifiers

struct PocketItem: Identifiable, Equatable {
    enum Contents: Equatable {
        case file(URL)
        case link(URL)
        case text(String)
        case image(Data)
    }
    let id = UUID()
    let payload: Contents
    var title: String {
        switch payload {
        case .file(let u): return u.lastPathComponent
        case .link(let u): return u.absoluteString
        case .text(let t): return t
        case .image(let d):
            return "临时图片 · " + ByteCountFormatter.string(fromByteCount: Int64(d.count), countStyle: .file)
        }
    }
    var icon: String {
        switch payload {
        case .file(let u): u.hasDirectoryPath ? "folder.fill" : imageFile ? "photo.fill" : "doc.fill"
        case .link: "link"
        case .image: "photo.fill"
        case .text: "text.alignleft"
        }
    }
    var fileURL: URL? {
        if case .file(let u) = payload { return u }
        return nil
    }
    var imageFile: Bool {
        if case .image = payload { return true }
        guard let u = fileURL, let type = UTType(filenameExtension: u.pathExtension) else { return false }
        return type.conforms(to: .image)
    }
    @MainActor var writer: NSPasteboardWriting {
        switch payload {
        case .file(let u), .link(let u): return u as NSURL
        case .text(let t): return t as NSString
        case .image(let data):
            let item = NSPasteboardItem()
            item.setData(data, forType: .png)
            return item
        }
    }
    var memory: Int {
        switch payload {
        case .file: 0
        case .link(let u): u.absoluteString.utf8.count
        case .text(let t): t.utf8.count
        case .image(let d): d.count
        }
    }
}

@MainActor final class Backpack: ObservableObject {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string, .png, .tiff]
    @Published private(set) var items = [PocketItem]()
    @Published private(set) var toRead: [String]
    @Published var message: String?
    var changed: (Int) -> Void = { _ in }
    weak var attachments: AttachmentCache?
    private let defaults: UserDefaults?
    init(_ defaults: UserDefaults?) {
        self.defaults = defaults
        toRead = defaults?.stringArray(forKey: "pocket.links") ?? []
        items = toRead.compactMap { value in Self.web(value).map { PocketItem(payload: .link($0)) } }
    }
    static func web(_ raw: String) -> URL? {
        guard raw.utf8.count <= 8192, let u = URL(string: raw), let scheme = u.scheme?.lowercased(),
            ["https", "http"].contains(scheme), u.host != nil
        else { return nil }
        return u
    }
    func toggleReading(_ u: URL) {
        let s = u.absoluteString
        if toRead.contains(s) { toRead.removeAll { $0 == s } } else { toRead.insert(s, at: 0) }
        defaults?.set(toRead, forKey: "pocket.links")
    }
    func remove(_ item: PocketItem) {
        items.removeAll { $0.id == item.id }
        if case .link(let u) = item.payload, toRead.contains(u.absoluteString) { toggleReading(u) }
        changed(items.count)
    }
    func isReading(_ item: PocketItem) -> Bool {
        guard case .link(let url) = item.payload else { return false }
        return toRead.contains(url.absoluteString)
    }
    func clearTemporary() {
        let saved = Set(toRead)
        items.removeAll { item in
            if case .link(let url) = item.payload { return !saved.contains(url.absoluteString) }
            return true
        }
        message = nil
        changed(items.count)
    }
    @discardableResult func store(_ payload: PocketItem.Contents) -> Bool {
        if case .file(let url) = payload, attachments?.owns(url) == true {
            // A backpack may outlive its source attachment. Keep the flattened image under its usual budget.
            let remaining = 24 * 1024 * 1024 - items.reduce(0) { $0 + $1.memory }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= remaining,
                let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                let cg = ImageOps.decoded(data),
                let png = url.pathExtension == "png" ? data : ImageOps.data(cg)
            else {
                message = "成品图片过大或已过期，请先另存为。"
                return false
            }
            return store(.image(png))
        }
        if case .text(let value) = payload, value.utf8.count > 524288 {
            message = "单段文字限 512 KiB，更大的内容请拖入文件。"
            return false
        }
        let item = PocketItem(payload: payload)
        if let old = items.firstIndex(where: { $0.payload == payload }) {
            let existing = items.remove(at: old)
            items.insert(existing, at: 0)
        } else {
            guard items.count < 64, items.reduce(item.memory, { $0 + $1.memory }) <= 24 * 1024 * 1024 else {
                message = "背包限 64 项，文字和临时图片合计 24 MiB。请先移出几项。"
                return false
            }
            items.insert(item, at: 0)
        }
        changed(items.count)
        return true
    }
    static func files(_ board: NSPasteboard) -> [URL] {
        guard let types = board.types, types.contains(.fileURL),
            !types.contains(where: { ClipboardHistory.privateTypes.contains($0.rawValue) })
        else { return [] }
        return board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
            ?? []
    }
    @discardableResult func accept(_ board: NSPasteboard) -> Bool {
        message = nil
        guard let types = board.types,
            !types.contains(where: { ClipboardHistory.privateTypes.contains($0.rawValue) })
        else { return false }
        let files = Self.files(board)
        if !files.isEmpty {
            var kept = 0
            for f in files.reversed() where f.isFileURL { if store(.file(f)) { kept += 1 } }
            return kept > 0
        }
        if let s = board.string(forType: .URL), let u = Self.web(s) { return store(.link(u)) }
        if types.contains(.png) || types.contains(.tiff) {
            if let png = board.data(forType: .png), png.count <= 24 * 1024 * 1024,
                ImageOps.decoded(png) != nil
            {
                return store(.image(png))
            } else if let tiff = board.data(forType: .tiff), tiff.count <= 48 * 1024 * 1024,
                let cg = ImageOps.decoded(tiff), let data = ImageOps.data(cg)
            {
                return store(.image(data))
            }
            message = "图片过大或不可用，可直接拖入 Finder 文件。"
            return false
        }
        if let raw = board.string(forType: .string), !raw.isEmpty {
            if let link = Self.web(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return store(.link(link))
            }
            return store(.text(raw))
        }
        return false
    }
}

final class CarryView: NSView, NSDraggingSource {
    weak var cache: AttachmentCache?
    var picture: (() throws -> FinishedPicture?)?
    var preview: ((NSRect) -> Void)?
    private var staged: URL?
    var items = [PocketItem]()
    var paintIcon: String = "tray.full"
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func draw(_ dirtyRect: NSRect) {
        box(bounds, 10, .init(0xE1F4E9))
        if let preview {
            preview(bounds.insetBy(dx: 3, dy: 4))
            let corner = NSRect(x: bounds.maxX - 15, y: bounds.maxY - 15, width: 15, height: 15)
            box(corner, 5, .accent)
            symbol("arrow.up.right", corner, 9, .white, .bold)
        } else {
            symbol(paintIcon, bounds, 16, .accent, .semibold)
        }
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        var outgoing = items
        if let picture {
            do {
                guard staged == nil, let cache, let image = try picture() else { return }
                let url = try cache.stage(image)
                staged = url
                outgoing = [PocketItem(payload: .file(url))]
            } catch {
                NSApp.presentError(error)
                return
            }
        }
        let drag = outgoing.map { item in
            let d = NSDraggingItem(pasteboardWriter: item.writer)
            let icon =
                item.fileURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
                ?? NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)
            d.setDraggingFrame(NSRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32), contents: icon)
            return d
        }
        if !drag.isEmpty { beginDraggingSession(with: drag, event: event, source: self) }
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if let staged, operation.isEmpty { cache?.remove(staged) }
        staged = nil
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    { .copy }
}

private struct CarryHandle: NSViewRepresentable {
    let items: [PocketItem]
    func makeNSView(context: Context) -> CarryView { CarryView() }
    func updateNSView(_ view: CarryView, context: Context) {
        view.items = items
        view.paintIcon = items.count == 1 ? items[0].icon : "square.stack.3d.up.fill"
        view.toolTip = items.count == 1 ? "拖出这一项" : "拖出选中的 \(items.count) 项"
        view.needsDisplay = true
    }
}

private struct BagPanel: View {
    let work: Workbench
    @ObservedObject var bag: Backpack
    @ShotState private var selected = Set<UUID>()
    @ShotState private var reading = false
    private var filtered: [PocketItem] { reading ? bag.items.filter { bag.isReading($0) } : bag.items }
    private var marked: [PocketItem] { filtered.filter { selected.contains($0.id) } }
    var body: some View {
        VStack(spacing: 12) {
            DeskTitle("小青的背包", "backpack.fill", "拖到桌宠身上收起，按住绿色图标拖出。文件只保留引用。")
            HStack {
                Picker("", selection: $reading) {
                    Text("全部 \(bag.items.count)").tag(false)
                    Text("稍后阅读 \(bag.toRead.count)").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 216)
                Spacer()
                Button("从剪贴板收下") {
                    if !bag.accept(work.board), bag.message == nil { bag.message = "没有可以接收的内容。" }
                }
            }
            if let message = bag.message {
                Text(message).foregroundStyle(.orange).font(.caption)
            }
            if filtered.isEmpty {
                ContentUnavailableView(
                    reading ? "还没有收藏链接" : "先交给小青吧", systemImage: reading ? "bookmark" : "tray",
                    description: Text(reading ? "把链接拖给桌宠后，点击书签图标。" : "可以接收多个文件、图片、链接和文字。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(filtered) { item in
                            HStack(spacing: 9) {
                                Button {
                                    if selected.contains(item.id) {
                                        selected.remove(item.id)
                                    } else {
                                        selected.insert(item.id)
                                    }
                                } label: {
                                    Image(
                                        systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle"
                                    ).foregroundStyle(Color.lpGreen)
                                }.buttonStyle(.plain)
                                CarryHandle(items: [item]).frame(width: 35, height: 35)
                                Text(String(item.title.prefix(600))).lineLimit(2).frame(
                                    maxWidth: .infinity, alignment: .leading
                                )
                                .textSelection(.enabled).help(String(item.title.prefix(500)))
                                if case .link(let u) = item.payload {
                                    Button {
                                        bag.toggleReading(u)
                                    } label: {
                                        Image(
                                            systemName: bag.toRead.contains(u.absoluteString)
                                                ? "bookmark.fill" : "bookmark")
                                    }.buttonStyle(.plain).help("稍后阅读 · 保存至本机")
                                }
                                Button {
                                    work.copyItem(item)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }.buttonStyle(.plain).help("复制")
                                Menu {
                                    actions(item)
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                }.menuStyle(.borderlessButton).fixedSize()
                                Button {
                                    selected.remove(item.id)
                                    bag.remove(item)
                                } label: {
                                    Image(systemName: "xmark")
                                }.buttonStyle(.plain).help("移出背包，不删除文件")
                            }.sheetCard(11)
                        }
                    }
                }
            }
            HStack {
                if !marked.isEmpty {
                    CarryHandle(items: marked).frame(width: 34, height: 34)
                    Text("拖出 \(marked.count) 项").font(.caption)
                    Button("复制选中") {
                        work.board.clearContents()
                        work.board.writeObjects(marked.map(\.writer))
                    }
                } else {
                    Text("退出后仅保留「稍后阅读」").font(.caption).foregroundStyle(Color.lpMuted)
                }
                Spacer()
                Button(marked.count == filtered.count && !marked.isEmpty ? "全不选" : "全选") {
                    selected = marked.count == filtered.count ? [] : Set(filtered.map(\.id))
                }.disabled(filtered.isEmpty)
                Menu("整理") {
                    Button("清空临时内容") {
                        bag.clearTemporary()
                        selected.removeAll()
                    }
                }.fixedSize()
            }
        }.padding(16)
    }

    @ViewBuilder private func actions(_ item: PocketItem) -> some View {
        Button("发到配对手机…") {
            work.phone.show()
            work.phone.permit(.files, true)
            work.phone.offer(item)
        }
        if let url = item.fileURL {
            if work.app.modules.allows(.fileUse) { Button("谁在用这个文件？") { work.fileUse.show([url]) } }
            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("复制路径") { copyText(url.path, to: work.board) }
        }
        if item.imageFile {
            Button("打开标注") { work.openPocketImage(item) }
            Button("贴在桌面") { work.openPocketImage(item, pin: true) }
            Button("提取文字") { work.openPocketImage(item, read: true) }
            ForEach(ImageTool.allCases) { kind in
                Button(kind.rawValue) {
                    do {
                        if let image = try work.pocketImage(item).cgImage { work.imageStudio(kind, image) }
                    } catch { bag.message = error.localizedDescription }
                }
            }
        }
        if case .link(let u) = item.payload {
            Button("在浏览器中打开") { NSWorkspace.shared.open(u) }
            Button("生成二维码") { work.qr(u.absoluteString) }
        }
        if case .text(let text) = item.payload {
            Button("翻译") { work.app.language.show(text) }
            Button("生成二维码") { work.qr(text) }
            Button("格式化 JSON") { work.dev(.json, text) }
            Button("格式化代码") { work.formatCode(item) }
            Button("命名转换") { work.dev(.naming, text) }
            Button("保存文本…") { ImageIOKit.save(Data(text.utf8), name: "小青的文本.txt", type: .plainText) }
        }
    }
}

extension Workbench {
    func openBag() {
        guard app.modules.allows(.pocket) else { return }
        windows.present("bag", "Life Partner · 桌宠背包", 530, 444) { BagPanel(work: self, bag: bag) }
    }
    func copyItem(_ item: PocketItem) {
        board.clearContents()
        board.writeObjects([item.writer])
    }
    func pocketImage(_ item: PocketItem) throws -> NSBitmapImageRep {
        switch item.payload {
        case .image(let data): if let image = NSBitmapImageRep(data: data) { return image }
        case .file(let url):
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 96 * 1024 * 1024,
                let bytes = try? Data(contentsOf: url, options: .mappedIfSafe), let cg = ImageOps.decoded(bytes)
            else { throw DevError("无法读取图片，拖放处理限 96 MiB、2400 万像素。") }
            return NSBitmapImageRep(cgImage: cg)
        default: break
        }
        throw DevError("没有可用的图片。")
    }
    func openPocketImage(_ item: PocketItem, pin: Bool = false, read: Bool = false) {
        do {
            capture.edit(try pocketImage(item), pinned: pin)
            if read { capture.editors.last?.analyze(.text) }
        } catch { NSApp.presentError(error) }
    }
    func formatCode(_ item: PocketItem) {
        guard app.modules.allows(.development) else {
            app.modules.show("dev")
            return
        }
        guard case .text(let source) = item.payload else { return }
        if (try? DevTool.prettyJSON(source)) != nil {
            dev(.json, source)
            return
        }
        guard source.utf8.count <= 262144 else {
            bag.message = "代码超过 256 KiB，请分段处理。"
            return
        }
        Task {
            do {
                let pretty = try await Task.detached {
                    let data = try LocalProcess.run(
                        URL(fileURLWithPath: "/usr/bin/xcrun"), ["swift-format", "format"],
                        input: Data(source.utf8))
                    return String(decoding: data, as: UTF8.self)
                }.value
                if !pretty.isEmpty {
                    bag.store(.text(pretty))
                    bag.message = "已将格式化结果放回背包。"
                }
            } catch { bag.message = "支持 JSON 和 Swift 源码。Swift 需安装开发工具。" }
        }
    }
}
