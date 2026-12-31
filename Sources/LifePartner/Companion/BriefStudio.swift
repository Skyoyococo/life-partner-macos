import AppKit
import BuddyCore
import SwiftUI

@MainActor final class BriefStudio: ObservableObject, PictureReceiver {
    unowned let work: Workbench
    let tutorial: Bool
    var feature: PartnerModule { tutorial ? .tutorial : .requests }
    var key: String { feature.rawValue }
    var window: DeskPanel? { work.windows[key] }
    @Published var title: String
    @Published var pages = [BriefPage]()
    @Published var current = 0
    @Published var selected = 0
    @Published var image: CGImage?
    @Published var message = ""
    @Published var recording = false
    private var source: RegionSource?
    private var review: Task<Void, Never>?
    let voice = LocalDictation()
    var activity: String? {
        if recording { return "手动记录中" }
        return pages.isEmpty ? nil : (tutorial ? "\(pages.count) 步" : "\(notes.count) 个标记")
    }
    init(_ work: Workbench, tutorial: Bool) {
        self.work = work
        self.tutorial = tutorial
        title = tutorial ? "操作教程" : "界面调整需求"
    }
    var notes: [PictureNote] { pages.indices.contains(current) ? pages[current].notes : [] }
    var ready: Bool { !pages.isEmpty && pages.allSatisfy { !$0.notes.isEmpty && $0.notes.allSatisfy(\.ready) } }
    func show() {
        if tutorial, recording, window != nil, work.app.toolbox.pressedTool == key {
            capture()
            return
        }
        present()
    }
    func present() {
        let p = work.windows.present(
            key, feature.title, 840, 576,
            onClose: { [weak self] in
                guard let self else { return }
                stop()
                work.plus.release(feature, self)
            }
        ) { BriefView(model: self, modules: self.work.app.modules, voice: self.voice) }
        p.onBackground = { [weak self] in self?.voice.cancel() }
    }
    func suspend() {
        voice.cancel()
        review?.cancel()
        review = nil
    }
    func stop() {
        suspend()
        image = nil
        source = nil
        pages = []
        selected = 0
        current = 0
        recording = false
    }
    func capture() {
        guard work.app.modules.allows(feature) else { return }
        work.capture.frame(for: tutorial ? "记录一步" : "圈图提需求", hiding: window) { [weak self] shot, origin in
            guard let self, let shot, window != nil else { return }
            accept(shot, source: origin)
        }
    }
    func accept(_ input: CGImage, source: RegionSource?) {
        guard work.app.modules.allows(feature) else { return }
        present()
        guard !tutorial || pages.count < BriefExport.maxSteps else {
            message = "每份教程最多 24 步。"
            return
        }
        if !tutorial && !pages.isEmpty && !notes.isEmpty {
            let ask = NSAlert()
            ask.messageText = "替换当前需求截图和标记？"
            ask.addButton(withTitle: "取消")
            ask.addButton(withTitle: "替换")
            guard ask.runModal() == (.alertSecondButtonReturn) else { return }
        }
        guard let compact = ImageOps.compact(input, edge: 2048), let data = ImageOps.data(compact),
            (tutorial ? pages.reduce(0) { $0 + $1.png.count } : 0) + data.count <= BriefExport.cap
        else {
            message = "已达 20 MiB 草稿上限，请另存或缩小截图。"
            return
        }
        suspend()
        let page = BriefPage(png: data, notes: [])
        if tutorial {
            pages.append(page)
            recording = true
        } else {
            pages = [page]
            self.source = source
        }
        current = pages.count - 1
        image = compact
        selected = 0
        message = tutorial ? "已添加第 \(pages.count) 步。请点图标记操作位置。" : "点一下或拖出矩形，给每处改动编号。"
    }
    func add(_ n: PictureNote) {
        guard pages.indices.contains(current) else { return }
        voice.cancel()
        if tutorial {
            var step = n
            step.text = notes.first?.text ?? n.text
            pages[current].notes = [step]
            selected = 0
        } else {
            guard notes.count < 20 else {
                message = "单图最多 20 个标记。"
                return
            }
            pages[current].notes.append(n)
            selected = notes.count - 1
        }
        message = ""
    }
    func select(_ index: Int) {
        guard pages.indices.contains(index), let next = ImageOps.decoded(pages[index].png) else { return }
        voice.cancel()
        current = index
        selected = 0
        image = next
    }
    func remove() {
        voice.cancel()
        if tutorial {
            guard pages.indices.contains(current) else { return }
            pages.remove(at: current)
            if pages.isEmpty {
                image = nil
                current = 0
                recording = false
            } else {
                select(min(current, pages.count - 1))
            }
        } else if notes.indices.contains(selected) {
            pages[current].notes.remove(at: selected)
            selected = max(0, selected - 1)
        }
    }
    func move(_ delta: Int) {
        let dest = current + delta
        guard pages.indices.contains(dest) else { return }
        voice.cancel()
        pages.swapAt(current, dest)
        current = dest
    }
    var note: Binding<String> {
        let id = notes.indices.contains(selected) ? notes[selected].id : nil
        return Binding(
            get: { [weak self] in self?.notes.first(where: { $0.id == id })?.text ?? "" },
            set: { [weak self] value in self?.update(id, value) })
    }
    func update(_ id: UUID?, _ text: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        pages[current].notes[i].text = String(text.prefix(280))
    }
    func dictate() {
        guard notes.indices.contains(selected), work.quickLog.voice.idle else {
            message = "请先结束另一个听写。"
            return
        }
        let n = notes[selected]
        voice.start { [weak self] text in self?.update(n.id, n.text + text) }
    }
    func compare() {
        guard let image else { return }
        guard work.app.modules.allows(.images) else {
            work.app.modules.show("compare")
            return
        }
        let compare: (CGImage) -> Void = { [weak self] other in
            guard let self, window != nil, work.app.modules.allows(.images),
                let after = ImageOps.compact(other, edge: 2048)
            else { return }
            let studio = work.imageStudio(.compare, image)
            studio.load(after, b: true)
        }
        if let source {
            let panel = window
            panel?.orderOut(nil)
            review?.cancel()
            review = Task { [weak self, weak panel] in
                do {
                    try await Task.sleep(for: .milliseconds(180))
                    let next = try await source.snapshot(fullResolution: true)
                    try Task.checkCancellation()
                    if self?.window != nil {
                        panel?.makeKeyAndOrderFront(nil)
                        compare(next)
                    }
                } catch {
                    if self?.window != nil { panel?.makeKeyAndOrderFront(nil) }
                    self?.message = "无法重取原选区，请手动选一张修改后的图。"
                }
                self?.review = nil
            }
        } else if let after = ImageOps.chooseImage() {
            compare(after)
        }
    }
    var canRecapture: Bool { source != nil }
    func export() {
        guard ready else { return }
        let chooser = NSOpenPanel()
        chooser.canChooseDirectories = true
        chooser.canChooseFiles = false
        chooser.canCreateDirectories = true
        chooser.prompt = "导出到这里"
        chooser.message = "导出编号图片、Markdown、HTML 和 PDF。先核对文字和图片中的个人信息。"
        guard chooser.runModal() == .OK, let url = chooser.url else { return }
        do {
            let folder = try BriefExport.write(pages, name: title, tutorial: tutorial, to: url)
            message = "已导出到 " + folder.lastPathComponent
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch { message = "导出失败，请检查写入权限和磁盘空间。" }
    }
    func copyImage() {
        guard let image, let marked = try? BriefExport.render(image, notes, start: tutorial ? current + 1 : 1),
            let data = ImageOps.data(marked)
        else { return }
        work.board.clearContents()
        if work.board.setData(data, forType: .png) { message = "已复制编号图" }
    }
}

private struct BriefView: View {
    @ObservedObject var model: BriefStudio
    @ObservedObject var modules: ModuleManager
    @ObservedObject var voice: LocalDictation
    @ShotState private var draft: PictureNote?
    private var tutorial: Bool { model.tutorial }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle(
                    model.feature.title, tutorial ? "list.number" : "pencil.and.list.clipboard",
                    tutorial ? "只在你按下记录时截一张，不连续录屏。" : "点图或框选标记位置。可先用截图编辑器打码，再从「更多」进入。")
                if tutorial && model.recording {
                    Label("手动记录 · \(model.pages.count)/24", systemImage: "record.circle").font(.caption)
                        .foregroundStyle(Color.lpGreen)
                    Button("结束记录") { model.recording = false }
                }
            }
            HStack {
                TextField("标题", text: $model.title).onChange(of: model.title) { _, v in
                    if v.count > 60 { model.title = String(v.prefix(60)) }
                }
                Button("选择图片…") { if let image = ImageOps.chooseImage() { model.accept(image, source: nil) } }
                Button(tutorial ? "记录一步" : "框选截图") { model.capture() }.buttonStyle(.borderedProminent)
            }
            HStack(spacing: 12) {
                VStack(spacing: 9) {
                    GeometryReader { geo in
                        ZStack {
                            if let image = model.image {
                                picture(image, geo.size)
                            } else {
                                ContentUnavailableView(
                                    tutorial ? "还没有步骤" : "从一张截图开始", systemImage: "viewfinder",
                                    description: Text(
                                        tutorial ? "可给「图文教程」设置快捷键，记录中再次按键添加下一步。" : "可以选择已有图片，也可以重新框选。"))
                            }
                        }.frame(width: geo.size.width, height: geo.size.height)
                    }
                    if tutorial && !model.pages.isEmpty {
                        HStack {
                            Button("前移") { model.move(-1) }.disabled(model.current == 0)
                            Button("后移") { model.move(1) }.disabled(model.current + 1 >= model.pages.count)
                            Spacer()
                            Button("删除这步") { model.remove() }
                        }
                    } else if !tutorial && model.image != nil {
                        HStack {
                            Button(model.canRecapture ? "重截原区对比" : "选择新图对比…") { model.compare() }
                            Spacer()
                            Button("删除标记") { model.remove() }.disabled(model.notes.isEmpty)
                        }
                    }
                }.sheetCard(9)
                VStack(alignment: .leading, spacing: 10) {
                    Text(tutorial ? "操作步骤" : "需求与验收").font(.headline)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            if tutorial {
                                ForEach(Array(model.pages.enumerated()), id: \.element.id) { i, page in
                                    row(i, page.notes.first, i == model.current)
                                }
                            } else {
                                ForEach(Array(model.notes.enumerated()), id: \.element.id) { i, n in
                                    row(i, n, i == model.selected)
                                }
                            }
                        }
                    }
                    if model.notes.indices.contains(model.selected) {
                        TextField(tutorial ? "这一步要做什么？" : "这里需要怎么改？", text: model.note, axis: .vertical).lineLimit(
                            2...4)
                        HStack {
                            if modules.allows(.dictation), model.work.defaults != nil {
                                VoiceHold(app: model.work.app, voice: voice, start: model.dictate)
                            } else if model.work.defaults != nil {
                                Button("开启按住说话…") { modules.show("quickLog") }
                            }
                            Spacer()
                            Text("\(model.note.wrappedValue.count)/280").font(.caption).foregroundStyle(
                                Color.lpMuted)
                        }
                        if !voice.message.isEmpty { Text(voice.message).font(.caption) }
                    } else {
                        Text("在图片中点选操作位置再写说明").font(.caption).foregroundStyle(Color.lpMuted)
                    }
                }.frame(width: 227).sheetCard(12)
            }
            HStack {
                Text(model.message.isEmpty ? "Markdown · HTML · PDF 及编号图，关闭后清除草稿。" : model.message).font(.caption)
                    .foregroundStyle(Color.lpMuted).lineLimit(3)
                Spacer()
                Button("复制图") { model.copyImage() }.disabled(model.notes.isEmpty)
                Button("复制清单") {
                    copyText(
                        BriefExport.list(model.pages, tutorial: tutorial, markdown: false), to: model.work.board)
                    model.message = "已复制清单"
                }.disabled(!model.ready)
                Button("导出…") { model.export() }.buttonStyle(.borderedProminent).disabled(!model.ready)
            }
        }.padding(17).onChange(of: modules.policy) { _, policy in if !policy.allows(.dictation) { voice.cancel() }
        }
    }
    private func row(_ i: Int, _ note: PictureNote?, _ chosen: Bool) -> some View {
        HStack {
            Button {
                if tutorial {
                    model.select(i)
                } else {
                    voice.cancel()
                    model.selected = i
                }
            } label: {
                HStack {
                    Text("\(i+1)").font(.caption.bold()).foregroundStyle(.white).frame(width: 21, height: 21)
                        .background(Color.red, in: Circle())
                    Text(note?.ready == true ? note!.text : note == nil ? "待标记位置" : "待填写").lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }.padding(6).background(chosen ? Color.lpMint : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain)
            if !tutorial {
                Button {
                    model.pages[model.current].notes[i].done.toggle()
                } label: {
                    Image(systemName: note?.done == true ? "checkmark.circle.fill" : "circle")
                }.buttonStyle(.plain).help("切换验收状态")
            }
        }
    }
    private func picture(_ image: CGImage, _ space: CGSize) -> some View {
        let s = min(space.width / CGFloat(image.width), space.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * s, height: CGFloat(image.height) * s)
        return ZStack(alignment: .topLeading) {
            Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
            ForEach(Array((model.notes + (draft.map { [$0] } ?? [])).enumerated()), id: \.element.id) { i, n in
                let r = n.rect
                let x = r.minX * size.width
                let y = r.minY * size.height
                if r.width * size.width > 3 && r.height * size.height > 3 {
                    RoundedRectangle(cornerRadius: 3).stroke(Color.red, lineWidth: 2)
                        .frame(width: r.width * size.width, height: r.height * size.height).offset(x: x, y: y)
                }
                Text("\(tutorial ? model.current+1 : i+1)").font(.system(size: 12, weight: .bold)).foregroundStyle(
                    .white
                )
                .frame(width: 22, height: 22).background(Color.red, in: Circle()).position(
                    x: max(11, min(size.width - 11, x)), y: max(11, min(size.height - 11, y)))
            }
        }.frame(width: size.width, height: size.height).contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        draft = PictureNote(from: value.startLocation, to: value.location, in: size)
                    }
                    .onEnded { value in
                        draft = nil
                        model.add(PictureNote(from: value.startLocation, to: value.location, in: size))
                    })
    }
}
