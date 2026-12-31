import AppKit
import BuddyCore
import SwiftUI

@MainActor final class QuickLog: ObservableObject {
    unowned let app: AppDelegate
    let voice = LocalDictation()
    @Published var sentence = "" {
        didSet {
            if oldValue != sentence {
                drafts.removeAll()
                skipped = []
                message = ""
            }
        }
    }
    @Published var drafts: [LogDraft] = []
    @Published var skipped = [String]()
    @Published var message = ""
    @Published var base = Date()
    @Published private(set) var history = [Date: [Entry]]()
    private var work: Workbench { app.workbench }
    init(_ app: AppDelegate) { self.app = app }
    func connect() {
        app.modules.register(
            .dictation, state: { [weak self] in self?.voice.listening == true ? "听写中" : nil },
            change: { [weak self] on in if !on { self?.voice.cancel() } })
        app.modules.register(.quickLog, change: { [weak self] on in if !on { self?.clear() } })
    }
    func clear() {
        voice.cancel()
        sentence = ""
        drafts.removeAll()
        skipped.removeAll()
        message = ""
        history.removeAll()
    }
    func show(_ text: String = "", day: Date = Date()) {
        guard app.modules.allows(.quickLog), !app.deskGuard.active, !app.pet.capturing else { return }
        app.finishPendingCount()
        if work.windows["quickLog"] == nil { base = day }
        if !text.isEmpty {
            if !sentence.isEmpty && sentence != text {
                let alert = NSAlert()
                alert.messageText = "替换当前补记草稿？"
                alert.informativeText = "已经填写的时间和调整尚未保存。"
                alert.addButton(withTitle: "保留原草稿")
                alert.addButton(withTitle: "替换")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
            }
            base = day
            sentence = text
            parse()
        }
        let panel = work.windows.present(
            "quickLog", "生活记录 · 一句话补记", 590, 548,
            onClose: { [weak self] in self?.clear() },
            content: {
                QuickLogPanel(model: self, modules: app.modules, voice: voice)
            })
        panel.onBackground = { [weak self] in
            if self?.voice.listening == true || self?.voice.finishing == true { self?.voice.cancel() }
        }
    }
    func parse() {
        voice.cancel()
        app.finishPendingCount()
        let result = LogSentence(sentence, on: base)
        message = ""
        history = [:]
        skipped = result.skipped
        drafts = result.drafts.map {
            var draft = $0
            if draft.kind == .smoking { draft.pack = app.packs.selected }
            return draft
        }
        for draft in drafts { load(draft.day) }
        if drafts.isEmpty { message = "未识别到记录，请写清事件或金额，多件事用逗号分开。" }
    }
    func load(_ date: Date) {
        let key = Calendar.current.startOfDay(for: date)
        if history[key] == nil {
            do { history[key] = try app.ledger.entries(on: date) } catch { message = error.localizedDescription }
        }
    }
    func candidates(_ draft: LogDraft) -> [Entry] {
        draft.candidates(in: history[Calendar.current.startOfDay(for: draft.day)] ?? [])
    }
    @discardableResult func commit() -> Bool {
        guard app.modules.allows(.quickLog), !app.deskGuard.active, !app.pet.capturing, voice.idle, !drafts.isEmpty
        else { return false }
        do {
            app.finishPendingCount()
            let rows = try drafts.flatMap { try $0.entries() }
            let edits = drafts.compactMap(\.retime)
            // If a new matching entry arrived from the phone during review, require one more look.
            for draft in drafts where draft.retime == nil {
                let fresh = try app.ledger.entries(on: draft.day)
                let previous = candidates(draft)
                if draft.candidates(in: fresh) != previous {
                    history[Calendar.current.startOfDay(for: draft.day)] = fresh
                    message = "预览期间明细发生变化，请核对新增或改时间，再确认保存。"
                    return false
                }
            }
            try app.storeDrafts(rows, retimed: edits)
            work.windows.close("quickLog")
            clear()
            app.pet.handFeedback("新增 \(rows.count - edits.count) 条，调时 \(edits.count) 条。", heading: "补记完成")
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }
}

private struct QuickLogPanel: View {
    @ObservedObject var model: QuickLog
    @ObservedObject var modules: ModuleManager
    @ObservedObject var voice: LocalDictation
    @FocusState private var writing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("一句话补记", "square.and.pencil", "说或写多件事，用逗号隔开。逐条核对，确认后才记进生活账本。")
            VStack(alignment: .leading, spacing: 11) {
                TextField("例如「早上九点一支，午饭 26 元，下午两点喝了两杯水」", text: $model.sentence, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 15)).lineLimit(2...3).focused($writing)
                    .onSubmit { model.parse() }.disabled(voice.listening || voice.finishing)
                Divider()
                HStack {
                    DatePicker("默认日期", selection: $model.base, in: ...Date(), displayedComponents: [.date])
                        .fixedSize().onChange(of: model.base) { _, _ in
                            if !model.drafts.isEmpty { model.parse() }
                        }
                    Spacer()
                    if modules.allows(.dictation) {
                        DictationControl(model: model, voice: voice)
                    }
                    Button("生成草稿") { model.parse() }.disabled(model.sentence.isEmpty || !voice.idle)
                }
                if !voice.message.isEmpty {
                    Text(voice.message).font(.caption).foregroundStyle(Color.lpMuted).fixedSize(
                        horizontal: false, vertical: true)
                }
            }.sheetCard()
            if !model.skipped.isEmpty {
                Text("未纳入 · " + model.skipped.joined(separator: "、")).foregroundStyle(.orange).lineLimit(2)
                    .help(model.skipped.joined(separator: "、"))
            }
            if model.drafts.isEmpty {
                ContentUnavailableView(
                    "在这里核对草稿", systemImage: "checklist",
                    description: Text("没有明确时间的事会留空。已有同类记录时，可以只改时间。"))
            } else {
                ScrollView {
                    VStack(spacing: 9) {
                        ForEach($model.drafts) { $draft in
                            DraftRow(model: model, draft: $draft)
                        }
                    }.padding(1)
                }
            }
            if !model.message.isEmpty {
                Text(model.message).font(.callout).foregroundStyle(.orange).lineLimit(2)
            }
            HStack {
                Text("本机处理 · 本批可一次撤销").font(.caption).foregroundStyle(Color.lpMuted)
                Spacer()
                Button("取消") { model.app.workbench.windows.close("quickLog") }
                Button("确认保存 \(model.drafts.count) 项") { model.commit() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(model.drafts.isEmpty || !voice.idle || model.drafts.contains { $0.clock.isEmpty })
            }
        }.padding(17).onAppear { writing = model.drafts.isEmpty }
    }
}

private struct DraftRow: View {
    @ObservedObject var model: QuickLog
    @Binding var draft: LogDraft
    var body: some View {
        let matches = model.candidates(draft)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(draft.kind.name).font(.headline).foregroundStyle(Color.lpGreen)
                Text(draft.source).lineLimit(1).foregroundStyle(Color.lpMuted)
                Spacer()
                Button {
                    let id = draft.id
                    model.drafts.removeAll { $0.id == id }
                } label: {
                    Image(systemName: "minus.circle")
                }.buttonStyle(.borderless).help("移除这条草稿")
            }
            HStack {
                DatePicker("日期", selection: $draft.day, in: ...Date(), displayedComponents: .date)
                    .labelsHidden().fixedSize().onChange(of: draft.day) { _, day in
                        draft.retime = nil
                        model.load(day)
                    }
                TextField("时:分", text: $draft.clock).monospacedDigit().frame(width: 61)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(draft.clock.isEmpty ? Color.orange : .clear))
                if draft.clock.isEmpty { Text("请填时间").font(.caption).foregroundStyle(.orange) }
                Spacer()
                if draft.retime == nil {
                    if draft.kind == .expense {
                        Text("¥")
                        TextField("金额", text: $draft.amount).frame(width: 85).monospacedDigit()
                        Picker("分类", selection: $draft.category) {
                            ForEach(LogDraft.categories, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().frame(width: 93)
                    } else {
                        Stepper("\(draft.count) \(draft.kind.unit)", value: $draft.count, in: 1...20).fixedSize()
                    }
                }
            }
            if !matches.isEmpty {
                HStack {
                    Text("同日已有 \(matches.count) 条").font(.caption).foregroundStyle(.orange)
                    Picker(
                        "处理",
                        selection: Binding(
                            get: { draft.retime?.id },
                            set: { value in
                                draft.retime = matches.first { $0.id == value }
                            })
                    ) {
                        Text("新增记录").tag(UUID?.none)
                        ForEach(matches, id: \.id) { item in
                            Text("只改 \(Dates.time(item.date)) 的时间  " + (item.pack?.brand ?? item.note)).tag(
                                Optional(item.id))
                        }
                    }.labelsHidden()
                }
            }
            if draft.retime == nil {
                HStack {
                    if draft.kind == .smoking {
                        Picker("烟包", selection: $draft.pack) {
                            Text("仅记支数").tag(SmokePack?.none)
                            ForEach(model.app.packs.items, id: \.self) { pack in
                                Text(pack.label).tag(Optional(pack))
                            }
                        }.labelsHidden().frame(maxWidth: 241)
                    }
                    TextField("备注（选填）", text: $draft.note)
                }
            }
        }.sheetCard()
    }
}
