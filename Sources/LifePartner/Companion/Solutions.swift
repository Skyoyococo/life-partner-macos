import AppKit
import BuddyCore
import SwiftUI

@MainActor final class Solutions: ObservableObject, PictureReceiver {
    unowned let work: Workbench
    let reader: JournalReader
    @Published var draft = Solution("", fix: "")
    @Published var saved: Solution?
    @Published var savePhoto = false
    @Published var photo: Data?
    @Published var selected: MemoryNote?
    @Published private(set) var selectedImage: Data?
    @Published var hits = [SolutionMatch]()
    @Published var message = ""
    @Published var busy = false
    @Published var search = ""
    private var queryJob: Task<Void, Never>?
    private var imageJob: Task<Void, Never>?
    private var imageUnavailable = false
    private var operation: Task<Void, Never>?
    private var closed = false
    var dirty: Bool {
        if let saved { return draft != saved || savePhoto != (photo != nil) }
        return !draft.problem.isEmpty || !draft.fix.isEmpty || !draft.tags.isEmpty || !draft.title.isEmpty
            || photo != nil
    }
    var activity: String? { busy ? "处理中" : dirty ? "未保存的经验" : nil }
    init(_ work: Workbench) {
        self.work = work
        if work.root == nil, let open = work.memory.session {
            reader = open.db
        } else {
            reader = JournalReader(work.root)
        }
    }
    func show() {
        work.windows.present(
            "solutions", "经验记忆", 806, 570,
            onClose: { [weak self] in
                guard let self else { return }
                stop()
                work.plus.release(.solutions, self)
            }
        ) { SolutionsView(m: self) }
        refresh()
    }
    func stop() {
        closed = true
        queryJob?.cancel()
        imageJob?.cancel()
        operation?.cancel()
        queryJob = nil
        imageJob = nil
        operation = nil
        busy = false
        search = ""
        hits = []
        discard()
        if work.memory.session?.db !== reader { Task { [reader] in await reader.close() } }
    }
    func suspend() {
        operation?.cancel()
        operation = nil
        busy = false
    }
    func discard() {
        draft = Solution("", fix: "")
        saved = nil
        photo = nil
        savePhoto = false
        selected = nil
        selectedImage = nil
        imageJob?.cancel()
        imageJob = nil
        imageUnavailable = false
    }
    func mayReplace() -> Bool {
        guard !busy else { return false }
        if !dirty { return true }
        let alert = NSAlert()
        alert.messageText = "放弃未保存的经验？"
        alert.addButton(withTitle: "保留草稿")
        alert.addButton(withTitle: "放弃")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func refresh(delay: Bool = false) {
        guard !closed else { return }
        queryJob?.cancel()
        let query = search
        queryJob = Task { [weak self, reader] in
            do {
                if delay { try await Task.sleep(for: .milliseconds(260)) }
                let results = try await reader.recall(query)
                guard !Task.isCancelled, let self, !closed else { return }
                hits = results
            } catch {
                if !Task.isCancelled { self?.message = error.localizedDescription }
            }
        }
    }
    func returnToDraft() {
        imageJob?.cancel()
        imageJob = nil
        selected = nil
        selectedImage = nil
    }
    func preview(_ item: MemoryNote) {
        guard !busy, !closed, item.origin == .solution else { return }
        imageJob?.cancel()
        selected = item
        selectedImage = nil
        imageUnavailable = false
        imageJob = Task { [weak self, reader] in
            do {
                let image = try await reader.art(item.id)
                guard !Task.isCancelled, self?.selected?.id == item.id else { return }
                self?.selectedImage = image
                self?.imageJob = nil
            } catch {
                if !Task.isCancelled {
                    self?.imageUnavailable = true
                    self?.message = "附图读取失败。请重新打开该条目后再编辑，原图保持不变。"
                    self?.imageJob = nil
                }
            }
        }
    }
    func openSaved(_ note: MemoryNote) {
        show()
        preview(note)
    }
    var canEdit: Bool { imageJob == nil && !imageUnavailable }
    func edit() {
        guard let selected, let existing = Solution(selected), canEdit, mayReplace() else { return }
        draft = existing
        saved = existing
        photo = selectedImage
        savePhoto = photo != nil
        self.selected = nil
        selectedImage = nil
        message = "正在编辑已保存的经验。"
    }
    func memoryChanged(_ change: MemoryChange) {
        let id: UUID?
        switch change {
        case .clear: id = nil
        case .delete(let note): id = note.id
        case .save(let note):
            if selected?.id == note.id { preview(note) }
            if saved?.id == note.id {
                saved?.pinned = note.pinned
                draft.pinned = note.pinned
            }
            refresh()
            return
        }
        if id == nil || selected?.id == id { returnToDraft() }
        if saved != nil && (id == nil || saved?.id == id) { discard() }
        hits.removeAll { id == nil || $0.id == id }
        refresh()
    }
    func accept(_ image: CGImage, source: RegionSource?) {
        guard !closed, work.app.modules.allows(.solutions), mayReplace() else { return }
        show()
        discard()
        guard let compact = ImageOps.compact(image, edge: 1620) else {
            message = "图像太大，请重新截取。"
            return
        }
        if let jpeg = ImageOps.data(compact, jpeg: 0.8), jpeg.count <= 1_048_576 { photo = jpeg }
        busy = true
        message = "正在本机取字…"
        operation = Task { [weak self] in
            let words = try? await ShotScanner.shared.read(.text, image: compact).text
            guard let self, !closed, !Task.isCancelled else { return }
            busy = false
            operation = nil
            draft.problem = String((words ?? "").prefix(4800))
            search = String(draft.problem.prefix(320))
            message = draft.problem.isEmpty ? "没读到文字，请自行填写。" : "已按报错查找。保存前请去除敏感文字，附图需另行勾选。"
            refresh()
        }
    }
    func capture() {
        guard work.app.modules.allows(.screenshots) else {
            work.app.modules.show("area")
            return
        }
        work.capture.frame(for: "圈住问题或报错", hiding: work.windows["solutions"]) { [weak self] image, source in
            if let image { self?.accept(image, source: source) }
        }
    }
    func commit() {
        guard !busy, !closed, work.app.modules.allows(.solutions), draft.note != nil else {
            message = "请填写问题和解决办法，正文合计上限 32 KiB。"
            return
        }
        let model = draft
        let picture = savePhoto ? photo : nil
        busy = true
        operation = Task { [weak self, reader] in
            do {
                try await reader.file(model, art: picture)
                guard !Task.isCancelled, let self, !closed else { return }
                operation = nil
                busy = false
                message = "已存入私人记忆。"
                search = ""
                discard()
                refresh()
                work.memory.session?.refresh()
            } catch {
                if !Task.isCancelled {
                    self?.message = error.localizedDescription
                    self?.busy = false
                    self?.operation = nil
                }
            }
        }
    }
}

private struct SolutionsView: View {
    @ObservedObject var m: Solutions
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                DeskTitle("经验记忆", "text.magnifyingglass", "用报错找到自己上次的解法，按关键词相似度排序。")
                Spacer()
                Button("私人记忆") { m.work.memory.show() }
                Button("选择图片…") { if let image = ImageOps.chooseImage() { m.accept(image, source: nil) } }
                    .disabled(m.busy)
                Button("圈选报错…") { m.capture() }.disabled(m.busy)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("粘贴报错、搜索标签", text: $m.search).textFieldStyle(.roundedBorder).onChange(of: m.search) {
                        _, _ in m.refresh(delay: true)
                    }
                    HStack {
                        Text(m.search.isEmpty ? "最近与置顶" : "相似经验").font(.headline)
                        Spacer()
                        Button("新建") {
                            if m.mayReplace() {
                                m.discard()
                                m.draft.problem = m.search
                                m.message = ""
                            }
                        }
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            if m.hits.isEmpty {
                                Text("没有匹配记录。\n保存一次，下次就能找回。").foregroundStyle(Color.lpMuted).padding(.top, 30)
                            }
                            ForEach(m.hits) { hit in
                                Button {
                                    m.preview(hit.item)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(hit.item.headline).lineLimit(2).multilineTextAlignment(.leading)
                                        HStack {
                                            Text(
                                                hit.item.tags.isEmpty
                                                    ? hit.item.date.formatted(date: .abbreviated, time: .omitted)
                                                    : hit.item.tags
                                            ).lineLimit(1)
                                            Spacer()
                                            if hit.score > 0 {
                                                Text("相关度 \(hit.score)").foregroundStyle(Color.lpGreen)
                                            }
                                        }.font(.caption).foregroundStyle(Color.lpMuted)
                                    }.padding(9).frame(maxWidth: .infinity, alignment: .leading).background(
                                        m.selected?.id == hit.id ? Color.lpMint : Color.lpPaper,
                                        in: RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.frame(width: 240).sheetCard()
                Group {
                    if let selected = m.selected, let item = Solution(selected) { detail(item) } else { editor }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).sheetCard().disabled(m.busy)
            }
            HStack {
                if m.busy { ProgressView().controlSize(.small) }
                Text(m.message.isEmpty ? "只保存在本机。关闭窗口会清除未保存的内容，可在私人记忆中删除文字和对应附图。" : m.message).font(.caption)
                    .lineLimit(2).foregroundStyle(Color.lpMuted)
            }
        }.padding(17)
    }
    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("标题（可选）", text: $m.draft.title)
            HStack {
                Text("遇到的问题").bold()
                Spacer()
                Button("找相似解法") {
                    m.search = String(m.draft.problem.prefix(320))
                    m.refresh()
                }.disabled(m.draft.problem.isEmpty)
            }
            TextEditor(text: $m.draft.problem).font(.system(size: 12, design: .monospaced)).frame(minHeight: 52)
                .border(Color.secondary.opacity(0.22))
            if let data = m.photo, let img = NSImage(data: data) {
                HStack {
                    Image(nsImage: img).resizable().scaledToFit().frame(width: 78, height: 46)
                    Toggle("连同图片一起保存", isOn: $m.savePhoto)
                }
            }
            Text("怎么解决的").bold()
            TextEditor(text: $m.draft.fix).font(.body).frame(minHeight: 56).border(Color.secondary.opacity(0.22))
            HStack {
                TextField("标签，用空格分隔", text: $m.draft.tags)
                Toggle("置顶", isOn: $m.draft.pinned)
                Button(m.saved == nil ? "保存经验" : "更新经验") { m.commit() }.buttonStyle(.borderedProminent).disabled(
                    m.draft.note == nil)
            }
        }
    }
    private func detail(_ item: Solution) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("回到草稿") { m.returnToDraft() }
                Spacer()
                Button("编辑") { m.edit() }.disabled(!m.canEdit)
                Button("复制解法") {
                    copyText(item.fix, to: m.work.board)
                    m.message = "已复制解法。"
                }.buttonStyle(.borderedProminent)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !item.title.isEmpty { Text(item.title).font(.headline) }
                    Text(item.problem).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    if let data = m.selectedImage, let img = NSImage(data: data) {
                        Image(nsImage: img).resizable().scaledToFit()
                    }
                    Divider()
                    Label("上次这样解决", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(
                        Color.lpGreen)
                    Text(item.fix).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
