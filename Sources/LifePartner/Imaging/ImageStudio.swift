import AppKit
import BuddyCore
import SwiftUI
import UniformTypeIdentifiers

private struct PictureResult: Sendable {
    var image: CGImage?
    var second: CGImage?
    var jpeg: Data?
    var percent: Double?
    var text: String?
}

@MainActor final class StudioModel: ObservableObject {
    let kind: ImageTool
    unowned let work: Workbench
    @Published var first: CGImage?
    @Published var second: CGImage?
    @Published var target = "300"
    @Published var frame = Framing()
    @Published var split = 0.5
    @Published var highlight = false
    @Published var threshold = 12.0
    @Published var contents = ""
    @Published var busy = false
    @Published var message = ""
    @Published private var output = PictureResult()
    @Published var revision = UUID()
    init(_ work: Workbench, _ tool: ImageTool, image: CGImage?) {
        self.work = work
        kind = tool
        first = image
    }
    var image: CGImage? { output.image }
    var fitted: CGImage? { output.second }
    var pageTitle: String { kind.rawValue }
    var ready: Bool { !busy && (kind == .table ? !contents.isEmpty : output.image != nil) }
    var detail: String {
        if busy { return kind == .table ? "正在识别文字和列位置…" : "正在处理…" }
        if !message.isEmpty { return message }
        if let percent = output.percent {
            return String(format: "差异 %.2f%%", percent * 100)
                + ((first?.width != second?.width || first?.height != second?.height)
                    ? " · B 已等比放进 A 的画布" : " · 原尺寸对比")
        }
        if let data = output.jpeg, let image {
            return String(format: "%.1f KB", Double(data.count) / 1024)
                + " · \(image.width) × \(image.height) px · 白底 JPEG"
        }
        if kind == .table && !contents.isEmpty { return "制表符分列 · 请检查漏字和错列" }
        if let image { return "\(image.width) × \(image.height) px" }
        return kind.help
    }
    func changed() {
        revision = UUID()
        busy = true
        message = ""
        output = PictureResult()
    }
    func load(_ image: CGImage, b: Bool = false) {
        if b { second = image } else { first = image }
        contents = ""
        changed()
    }
    func read(_ url: URL, b: Bool) {
        do {
            guard url.isFileURL, let n = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                n <= 70 * 1024 * 1024
            else { throw DevError("请选择小于 70 MiB 的图片。") }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard let image = ImageOps.decoded(data) else { throw DevError("图片不可用或超出 2400 万像素。") }
            load(image, b: b)
        } catch { message = error.localizedDescription }
    }
    func open(b: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.title = b ? "选择对比图 B" : "选择原图"
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url { read(url, b: b) }
    }
    func paste(b: Bool = false) {
        let board = work.board
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = board.data(forType: type), let image = ImageOps.decoded(data) {
                load(image, b: b)
                return
            }
        }
        if let url =
            (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .first
        {
            read(url, b: b)
            return
        }
        message = "剪贴板里没有可用图片"
    }
    private nonisolated static func build(
        _ kind: ImageTool, _ first: CGImage, _ second: CGImage?, _ target: String, _ frame: Framing,
        _ threshold: Int
    ) async throws -> PictureResult {
        switch kind {
        case .compress:
            guard let kb = Int(target), (4...50000).contains(kb) else { throw DevError("目标大小可填 4 至 50000 KB。") }
            let bytes = try ImageOps.compress(first, limit: kb * 1024)
            guard let image = ImageOps.decoded(bytes) else { throw DevError("无法生成预览。") }
            return PictureResult(image: image, jpeg: bytes)
        case .beautify:
            return try PictureResult(image: ImageOps.framed(first, frame))
        case .compare:
            guard let other = second else { return PictureResult() }
            guard first.width * first.height <= 12_500_000 else { throw DevError("对比的原图请小于 1250 万像素。") }
            let normalized: CGImage
            if first.width == other.width && first.height == other.height {
                normalized = other
            } else if let fitted = ImageOps.fit(other, width: first.width, height: first.height) {
                normalized = fitted
            } else {
                throw DevError("两张图片无法对齐。")
            }
            let (marked, portion) = try ImageOps.difference(first, normalized, threshold: threshold)
            return PictureResult(image: marked, second: normalized, percent: portion)
        case .table:
            let ocr = try await ShotScanner.shared.read(.text, image: first)
            let text = ExtractedTable.text(ExtractedTable.rows(lines: ocr.lines, boxes: ocr.lineBoxes))
            if text.isEmpty { throw DevError("没读到表格。请换成更清晰的截图。") }
            return PictureResult(text: text)
        }
    }
    func process() async {
        let version = revision
        guard let first else {
            busy = false
            return
        }
        busy = true
        defer { if revision == version { busy = false } }
        do {
            try await Task.sleep(for: .milliseconds(145))
            let result = try await Self.build(kind, first, second, target, frame, Int(threshold))
            try Task.checkCancellation()
            if revision == version {
                output = result
                if let text = result.text { contents = text }
                message = ""
            }
        } catch {
            if !Task.isCancelled && revision == version { message = error.localizedDescription }
        }
    }
    func attachment() throws -> FinishedPicture? {
        guard work.app.modules.allows(.attachment), ready, kind != .table else { return nil }
        if let data = output.jpeg { return .jpeg(data) }
        guard let image, let png = ImageIOKit.png(image) else { throw DevError("无法生成图片") }
        return .png(png)
    }
    func copy() {
        if kind == .table {
            copyText(ExtractedTable.export(contents), to: work.board)
        } else if let bytes = output.jpeg {
            work.board.clearContents()
            work.board.setData(bytes, forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier))
            if let image { work.board.setData(ImageIOKit.png(image), forType: .png) }
        } else if let image {
            ImageIOKit.copy(image, board: work.board)
        }
        message = "已复制" + (kind == .table ? " · 可粘贴到 Excel" : "")
    }
    func save() {
        if kind == .table {
            ImageIOKit.save(
                Data(("\u{feff}" + ExtractedTable.export(contents, csv: true)).utf8), name: "表格.csv",
                type: .commaSeparatedText)
        } else if let data = output.jpeg {
            ImageIOKit.save(data, name: "压缩图片.jpg", type: .jpeg)
        } else if let image, let bytes = ImageIOKit.png(image) {
            ImageIOKit.save(bytes, name: (kind == .compare ? "对比差异" : pageTitle) + ".png")
        }
    }
}

private struct ImageSplit: View {
    let first: CGImage
    let second: CGImage
    @Binding var split: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Image(decorative: second, scale: 1).resizable()
                Image(decorative: first, scale: 1).resizable().mask(alignment: .leading) {
                    Rectangle().frame(width: g.size.width * split)
                }
                Rectangle().fill(.white).frame(width: 2).shadow(radius: 2).offset(x: g.size.width * split - 1)
                Image(systemName: "arrow.left.and.right").font(.callout.bold())
                    .foregroundStyle(Color.lpInk).frame(width: 29, height: 29)
                    .background(.white, in: Circle()).shadow(radius: 3)
                    .position(x: g.size.width * split, y: g.size.height / 2)
                HStack {
                    Text("A")
                    Spacer()
                    Text("B")
                }.font(.caption.bold()).foregroundStyle(.white)
                    .padding(6).background(.black.opacity(0.34))
            }.contentShape(Rectangle()).gesture(
                DragGesture(minimumDistance: 0).onChanged { p in
                    split = max(0, min(1, p.location.x / g.size.width))
                })
        }.aspectRatio(CGFloat(first.width) / CGFloat(first.height), contentMode: .fit)
    }
}

struct ImageStudio: View {
    @ObservedObject var m: StudioModel
    private var compare: Bool { m.kind == .compare }
    var body: some View {
        VStack(spacing: 13) {
            HStack(spacing: 9) {
                DeskTitle(m.pageTitle, m.kind.icon, m.detail)
                if m.busy { ProgressView().controlSize(.small) }
                Button(compare ? "原图 A…" : "选择图片…") { m.open(b: false) }
                if compare { Button("对比图 B…") { m.open(b: true) } }
                Button("粘贴") { m.paste(b: compare && m.first != nil) }
            }
            preview.frame(maxWidth: .infinity, maxHeight: .infinity).sheetCard(9)
                .dropDestination(for: URL.self) { urls, _ in
                    let local = urls.filter(\.isFileURL)
                    guard let url = local.first else { return false }
                    m.read(url, b: compare && m.first != nil && local.count == 1)
                    if compare && local.count > 1 { m.read(local[1], b: true) }
                    return true
                }
            controls
            HStack(spacing: 9) {
                if let first = m.first {
                    Text("原图 \(first.width) × \(first.height)").monospacedDigit().foregroundStyle(Color.lpMuted)
                        .font(.caption)
                }
                Spacer()
                if m.kind != .table {
                    StudioDragControl(modules: m.work.app.modules, model: m)
                    Button("打开标注") {
                        if let image = m.image { m.work.capture.edit(NSBitmapImageRep(cgImage: image)) }
                    }.disabled(!m.ready)
                }
                Button(m.kind == .table ? "导出 CSV" : compare ? "保存差异图" : "另存为…") { m.save() }.disabled(!m.ready)
                Button(m.kind == .table ? "复制到 Excel" : compare ? "复制差异图" : "复制图片") { m.copy() }.buttonStyle(
                    .borderedProminent
                ).disabled(!m.ready)
            }.controlSize(.large)
        }.padding(16).task(id: m.revision) { await m.process() }
            .onChange(of: m.target) { m.changed() }
            .onChange(of: m.threshold) { m.changed() }
            .onChange(of: m.frame) { m.changed() }
    }
    @ViewBuilder var preview: some View {
        if let first = m.first {
            switch m.kind {
            case .compare:
                if m.highlight, let image = m.image {
                    photo(image)
                } else if let second = m.fitted {
                    ImageSplit(first: first, second: second, split: $m.split)
                } else {
                    photo(first).overlay(alignment: .bottom) {
                        Text("再选择一张对比图 B").padding(9).background(.regularMaterial, in: Capsule())
                    }
                }
            case .table:
                HSplitView {
                    photo(first).frame(minWidth: 164, maxWidth: .infinity)
                    TextEditor(text: $m.contents).font(.system(size: 13, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minWidth: 240, maxWidth: .infinity).padding(7).background(
                            Color.lpPaper, in: RoundedRectangle(cornerRadius: 9))
                }
            default: photo(m.image ?? first)
            }
        } else {
            ContentUnavailableView(
                compare ? "拖入两张图片" : "把图片拖到这里", systemImage: m.kind.icon, description: Text("也可以从截图编辑器的「更多」直接打开"))
        }
    }
    func photo(_ image: CGImage) -> some View { Image(decorative: image, scale: 2).resizable().scaledToFit() }
    @ViewBuilder var controls: some View {
        switch m.kind {
        case .compress:
            HStack {
                Text("目标上限")
                TextField("大小", text: $m.target).frame(width: 74).textFieldStyle(.roundedBorder)
                Text("KB")
                Spacer()
                ForEach([100, 300, 500, 1024], id: \.self) { n in
                    Button(n == 1024 ? "1 MB" : "\(n) KB") { m.target = String(n) }
                }
            }
        case .beautify:
            VStack(spacing: 10) {
                HStack {
                    Picker("背景", selection: $m.frame.theme) {
                        ForEach(Framing.Theme.allCases, id: \.self) { t in Text(t.rawValue).tag(t) }
                    }
                    Spacer(minLength: 18)
                    Picker("外框", selection: $m.frame.device) {
                        ForEach(Framing.Device.allCases, id: \.self) { d in Text(d.rawValue).tag(d) }
                    }.pickerStyle(.segmented)
                }
                HStack(spacing: 17) {
                    Slider(value: $m.frame.padding, in: 0...0.36) { Text("留白") }
                    Slider(value: $m.frame.radius, in: 0...0.17) { Text("圆角") }
                    Slider(value: $m.frame.shadow, in: 0...0.72) { Text("阴影") }
                }
            }
        case .compare:
            HStack {
                Picker("模式", selection: $m.highlight) {
                    Text("拖动对比").tag(false)
                    Text("差异高亮").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 188)
                Spacer(minLength: 14)
                if m.highlight {
                    Slider(value: $m.threshold, in: 0...96) { Text("容差 \(Int(m.threshold))") }
                } else {
                    Slider(value: $m.split, in: 0...1) { Text("分隔线") }
                }
            }
        case .table:
            HStack {
                Text("左侧原图，右侧可修正。系统会按列对齐，复杂表格请核对。").foregroundStyle(Color.lpMuted).font(.callout)
                Spacer()
                Button("插入分列符") {
                    if let field = NSApp.keyWindow?.firstResponder as? NSTextView {
                        field.insertText("\t", replacementRange: field.selectedRange())
                    }
                }.help("用 Tab 分列")
            }
        }
    }
}
extension Workbench {
    @discardableResult func imageStudio(_ kind: ImageTool, _ image: CGImage? = nil) -> StudioModel {
        let model = StudioModel(self, kind, image: image)
        let key = "studio." + kind.id
        let id = windows[key] == nil ? key : key + UUID().uuidString
        windows.present(id, kind.rawValue, 710, 526) { ImageStudio(m: model) }
        return model
    }
}
