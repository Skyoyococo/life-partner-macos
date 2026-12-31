import AppKit
import BuddyCore
import SwiftUI

/// Each memory window owns its own serial database connection. Closing the
/// panel releases the connection and its SQLite page cache.
actor JournalReader {
    let url: URL?
    private var db: MemoryIndex?
    init(_ root: URL?) { url = root?.appendingPathComponent("Memory-v1.sqlite3") }
    private func database() throws -> MemoryIndex {
        if let db { return db }
        let store = try MemoryIndex(path: url?.path ?? ":memory:")
        if let url { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        db = store
        return store
    }
    func search(_ request: MemorySearch) throws -> ([MemoryNote], Int, Bool) {
        let store = try database()
        let rows = try store.search(
            request.query, source: request.source, pinned: request.pin, since: request.since,
            offset: request.page * MemoryIndex.page)
        return (rows, try store.count, store.usesFTS)
    }
    func edit(_ change: MemoryChange) throws {
        let store = try database()
        switch change {
        case .save(let note): try store.save(note)
        case .delete(let note): try store.remove(note.id)
        case .clear: try store.clear()
        }
    }
    func recall(_ text: String) throws -> [SolutionMatch] { try database().recall(text) }
    func art(_ id: UUID) throws -> Data? { try database().solutionArt(id) }
    func file(_ item: Solution, art: Data?) throws {
        try Task.checkCancellation()
        try database().saveSolution(item, art: art)
    }
    func close() { db = nil }
    #if DEBUG
        var isConnected: Bool { db != nil }
    #endif
    func local(_ input: [MemoryNote], _ query: MemorySearch, wordFile: URL?) throws -> ([MemoryNote], Int) {
        var entries = input
        if let wordFile, query.source == nil || query.source == .word {
            let cards = try WordDeck.load(wordFile).cards
            for card in cards {
                try Task.checkCancellation()
                if let day = query.since, card.createdAt < day { continue }
                if MemoryQuery.contains(query.query, in: card.term + "\n" + card.meaning) {
                    entries.append(
                        MemoryNote(card.term, body: card.meaning, origin: .word, date: card.createdAt, id: card.id)
                    )
                }
            }
        }
        let hits = entries.filter { value in
            guard query.source == nil || query.source == value.origin,
                query.since == nil || value.date >= (query.since ?? .distantPast)
            else { return false }
            return MemoryQuery.contains(query.query, in: value.searchable)
        }
        return (Array(hits.dropFirst(query.page * MemoryIndex.page).prefix(MemoryIndex.page)), hits.count)
    }
}
enum MemoryChange: Sendable {
    case save(MemoryNote)
    case delete(MemoryNote)
    case clear
}
struct MemorySearch: Equatable, Sendable {
    var query = ""
    var source: MemorySource?
    var pin = false
    var recent = false
    var temporary = false
    var page = 0
    var since: Date? {
        recent
            ? Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) : nil
    }
}
@MainActor final class MemoryCenter {
    unowned let app: AppDelegate
    private(set) weak var session: JournalSession?
    init(_ app: AppDelegate) { self.app = app }
    func connect() {
        app.modules.register(
            .memory, state: { [weak self] in self?.session == nil ? nil : "检索面板" },
            change: {
                [weak self] on in if !on { self?.stop() }
            })
        app.capture.memory = self
        app.clipboard.contentsChanged = { [weak self] in self?.changed(.clip) }
    }
    func changed(_ source: MemorySource) {
        guard let session, session.request.temporary,
            session.request.source == nil || session.request.source == source
        else { return }
        session.refreshTransient()
    }
    func stop() {
        session?.close()
        session = nil
    }
    func show(_ draft: MemoryNote? = nil) {
        guard app.modules.allows(.memory), !app.deskGuard.active else { return }
        let model = session ?? JournalSession(app.workbench)
        session = model
        app.workbench.windows.present(
            "memory", "Life Partner · 私人记忆", 734, 571, onClose: { [weak self] in self?.stop() },
            content: {
                JournalView(session: model, modules: self.app.modules)
            })
        if let draft {
            if model.editor == nil { model.editor = draft } else { model.message = "先完成当前的编辑，再保存其他内容。" }
        }
    }
    func remember(_ value: String, _ source: MemorySource, title: String = "") {
        guard !value.isEmpty else { return }
        if !app.modules.allows(.memory) {
            app.modules.show("memory")
            return
        }
        show(MemoryNote(title, body: value, origin: source))
    }
    func fromClipboard() {
        guard app.modules.allows(.clipboard), let value = app.clipboard.allowedPhoneText() else {
            show(MemoryNote("", body: ""))
            session?.message = "剪贴板为空、过长或受保护，请手动输入。"
            return
        }
        remember(value, .clip)
    }
}

@MainActor final class JournalSession: ObservableObject {
    unowned let work: Workbench
    var app: AppDelegate { work.app }
    let db: JournalReader
    @Published var request = MemorySearch()
    @Published private(set) var hits = [MemoryNote]()
    @Published private(set) var total = 0
    @Published private(set) var fts = false
    @Published var editor: MemoryNote?
    @Published var selected: MemoryNote?
    @Published var message = ""
    @Published private(set) var saving = false
    private var job: Task<Void, Never>?
    private var closed = false
    init(_ work: Workbench) {
        self.work = work
        if work.root == nil, let child = work.plus[.solutions] as? Solutions {
            db = child.reader
        } else {
            db = JournalReader(work.root)
        }
    }
    func close() {
        guard !closed else { return }
        closed = true
        job?.cancel()
        job = nil
        let reader = db
        if (work.plus[.solutions] as? Solutions)?.reader !== reader { Task { await reader.close() } }
        editor = nil
        hits.removeAll()
        selected = nil
        request = MemorySearch()
        message = ""
        total = 0
    }
    func refresh(delay: Bool = false) {
        guard !closed, !app.deskGuard.active, app.modules.allows(.memory) else { return }
        job?.cancel()
        let criteria = request
        let reader = db
        job = Task { [weak self] in
            do {
                if delay { try await Task.sleep(for: .milliseconds(155)) }
                try Task.checkCancellation()
                guard let self, !closed, !app.deskGuard.active else { return }
                let data: ([MemoryNote], Int, Bool)
                if criteria.temporary {
                    let notes = try local()
                    let file = app.modules.allows(.language) ? app.language.library.file : nil
                    let result = try await reader.local(notes, criteria, wordFile: file)
                    data = (result.0, result.1, false)
                } else {
                    data = try await reader.search(criteria)
                }
                guard !closed, !Task.isCancelled, criteria == request else { return }
                hits = data.0
                total = data.1
                fts = data.2
                if hits.isEmpty && request.page > 0 { request.page -= 1 }
                selected = hits.first(where: { $0.id == selected?.id }) ?? hits.first
            } catch {
                if !Task.isCancelled { self?.message = error.localizedDescription }
            }
        }
    }
    /// An explicit, disposable search over the app's own data. No clipboard
    /// polling, disk indexing, screenshot, or scan of other apps' files.
    func local() throws -> [MemoryNote] {
        var records = [MemoryNote]()
        func wanted(_ source: MemorySource) -> Bool { request.source == nil || request.source == source }
        if app.modules.allows(.pocket) {
            if wanted(.note), let note = work.defaults?.string(forKey: "note.v1"), !note.isEmpty {
                records.append(.init("随手便签", body: note, origin: .note))
            }
            for pin in work.pins.pins where wanted(.bookmark) && (!pin.text.isEmpty || !pin.note.isEmpty) {
                records.append(
                    .init("蛇尾书签", body: pin.note + "\n" + pin.text, origin: .bookmark, date: pin.date, id: pin.id))
            }
            for item in work.bag.items where wanted(.bag) {
                if case .image = item.payload { continue }
                let value = item.fileURL?.path ?? item.title
                records.append(.init("", body: String(value.prefix(8000)), origin: .bag, id: item.id))
            }
        }
        if wanted(.clip), app.modules.allows(.clipboard), !app.clipboard.suspended {
            records += app.clipboard.items.map { .init("", body: $0, origin: .clip) }
        }
        if wanted(.caption), app.modules.allows(.replay) {
            records += work.replay.tape.rows.map {
                .init("", body: $0.pair, origin: .caption, date: $0.time, id: $0.id)
            }
        }
        if wanted(.ocr), app.modules.allows(.screenshots) {
            for e in app.capture.editors where e.result?.action == .text {
                if let words = e.result?.reading?.text, !words.isEmpty {
                    records.append(.init("", body: String(words.prefix(8000)), origin: .ocr))
                }
            }
        }
        if wanted(.checkpoint), app.modules.allows(.interruption) {
            let points = try LocalShelf<BreakPoint>(work.root, "breakpoints-v1.json").read()
            for point in points {
                records.append(
                    .init(
                        point.label,
                        body: [point.note, point.selection].filter { !$0.isEmpty }.joined(separator: "\n"),
                        origin: .checkpoint, date: point.date, id: point.id))
            }
        }
        if wanted(.desk), app.modules.allows(.desk) {
            let desks = try LocalShelf<DeskPreset>(work.root, "desk-v1.json").read()
            for desk in desks {
                records.append(
                    .init(
                        desk.title,
                        body: ([desk.note] + desk.links + desk.slots.map(\.label)).joined(separator: "\n"),
                        origin: .desk, date: desk.date, id: desk.id))
            }
        }
        if wanted(.download), app.modules.allows(.downloads) {
            records += work.downloads.arrivals.map {
                .init($0.url.lastPathComponent, body: $0.url.path, origin: .download, date: $0.modified)
            }
        }
        if wanted(.word), app.modules.allows(.language), app.language.library.file == nil {
            records += app.language.library.deck.cards.map {
                .init($0.term, body: $0.meaning, origin: .word, date: $0.createdAt, id: $0.id)
            }
        }
        return records
    }
    func update(_ change: MemoryChange) {
        guard !closed, !saving, !app.deskGuard.active, app.modules.allows(.memory) else { return }
        saving = true
        message = ""
        job?.cancel()
        let reader = db
        Task { [weak self] in
            do {
                try await reader.edit(change)
                (self?.work.plus[.solutions] as? Solutions)?.memoryChanged(change)
                guard let self, !closed else { return }
                saving = false
                editor = nil
                if case .save(let note) = change {
                    selected = note
                    request = MemorySearch()
                }
                refresh()
                switch change {
                case .save: message = "已保存到本机。"
                case .delete: message = "已删除。"
                case .clear: message = "已清空私人记忆，其他模块的数据保留。"
                }
            } catch {
                self?.message = error.localizedDescription
                self?.saving = false
            }
        }
    }
    func refreshTransient() {
        guard request.temporary else { return }
        job?.cancel()
        hits = []
        selected = nil
        total = 0
        refresh(delay: true)
    }
}
