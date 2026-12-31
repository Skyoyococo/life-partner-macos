import Darwin
import Foundation
import SQLite3

public enum MemorySource: String, CaseIterable, Codable, Identifiable, Sendable {
    case manual, clip, ocr, word, caption, note, bookmark, bag, checkpoint, desk, download, solution
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .solution: "经验"
        case .manual: "手记"
        case .clip: "剪贴板"
        case .ocr: "截图取字"
        case .word: "单词本"
        case .caption: "字幕"
        case .note: "便签"
        case .bookmark: "蛇尾书签"
        case .bag: "背包"
        case .checkpoint: "中断记录"
        case .desk: "工作现场"
        case .download: "收件"
        }
    }
    public var icon: String {
        switch self {
        case .solution: "lightbulb"
        case .manual: "pencil"
        case .clip: "doc.on.clipboard"
        case .ocr: "text.viewfinder"
        case .word: "character.book.closed"
        case .caption: "captions.bubble"
        case .note: "note.text"
        case .bookmark: "bookmark"
        case .bag: "backpack"
        case .checkpoint: "bookmark.square"
        case .desk: "rectangle.3.group"
        case .download: "tray.and.arrow.down"
        }
    }
}
public struct MemoryNote: Equatable, Sendable, Identifiable {
    public let id: UUID
    public var date: Date
    public var title: String
    public var body: String
    public var tags: String
    public let origin: MemorySource
    public var pinned: Bool
    public init(
        _ title: String, body: String, tags: String = "", origin: MemorySource = .manual, pinned: Bool = false,
        date: Date = Date(), id: UUID = UUID()
    ) {
        self.id = id
        self.date = date
        self.title = title
        self.body = body
        self.tags = tags
        self.origin = origin
        self.pinned = pinned
    }
    public var searchable: String { title + "\n" + tags + "\n" + body }
    public var valid: Bool {
        title.utf8.count <= 360 && tags.utf8.count <= 512 && body.utf8.count <= 32_768
            && !searchable.contains("\0") && !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    public var headline: String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? String(body.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)) : name
    }
}
/// Pre-separate Han characters so matching two middle characters does not require a
/// third-party tokenizer. User input never becomes raw MATCH syntax or SQL.
public enum MemoryQuery {
    public static func fold(_ text: String) -> String {
        text.folding(
            options: [.widthInsensitive, .caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX"))
    }
    public static func tokens(_ value: String) -> String {
        var text = ""
        for c in fold(value).unicodeScalars {
            switch c.value {
            case 0x3400...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF:
                text.append(" ")
                text.unicodeScalars.append(c)
                text.append(" ")
            default:
                if CharacterSet.alphanumerics.contains(c) {
                    text.unicodeScalars.append(c)
                } else {
                    text.append(" ")
                }
            }
        }
        return text.split(separator: " ").joined(separator: " ")
    }
    public static func terms(_ raw: String) -> [String] {
        String(raw.prefix(256)).split(whereSeparator: \.isWhitespace).prefix(12).map { fold(String($0)) }
    }
    public static func expression(_ raw: String) -> String? {
        let parts = terms(raw).map(tokens)
        guard !parts.isEmpty && parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        return parts.map { "\"" + $0 + "\"*" }.joined(separator: " AND ")
    }
    public static func contains(_ raw: String, in value: String) -> Bool {
        let words = terms(raw)
        if words.isEmpty { return true }
        let text = fold(value)
        return words.allSatisfy { text.contains($0) }
    }
}

/// Owned by a single actor in the app. Only explicitly saved notes enter this database.
public final class MemoryIndex {
    public static let limit = 2000
    public static let page = 32
    private let db: OpaquePointer
    public private(set) var usesFTS = false
    public init(path: String, preferFTS: Bool = true) throws {
        var pointer: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_PRIVATECACHE | SQLITE_OPEN_NOFOLLOW
        // Resolve parent aliases such as /var → /private/var but never follow a link at the file itself.
        let url = URL(fileURLWithPath: path)
        var location = path
        if path != ":memory:", let resolved = realpath(url.deletingLastPathComponent().path, nil) {
            location = String(cString: resolved) + "/" + url.lastPathComponent
            free(resolved)
        }
        guard sqlite3_open_v2(location, &pointer, flags, nil) == SQLITE_OK, let pointer else {
            sqlite3_close(pointer)
            throw LedgerError("无法打开本机记忆库。")
        }
        db = pointer
        sqlite3_busy_timeout(db, 1200)
        try execute(
            "PRAGMA cache_size=-384; PRAGMA mmap_size=0; PRAGMA secure_delete=ON; PRAGMA trusted_schema=OFF;")
        try execute(
            """
            CREATE TABLE IF NOT EXISTS notes (
              num INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, stamp REAL NOT NULL,
              title TEXT NOT NULL, body TEXT NOT NULL, tags TEXT NOT NULL, kind TEXT NOT NULL,
              pinned INTEGER NOT NULL, normalized TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS solution_art (id TEXT PRIMARY KEY, image BLOB NOT NULL);
            CREATE INDEX IF NOT EXISTS by_stamp ON notes(pinned DESC,stamp DESC);
            """)
        if preferFTS {
            do {
                try execute("CREATE VIRTUAL TABLE IF NOT EXISTS finder USING fts5(tokens,tokenize='unicode61')")
                usesFTS = true
            } catch { usesFTS = false }
        }
        if usesFTS {
            // A database opened without FTS previously may need a new index.
            if try scalar("PRAGMA user_version") != 1 {
                try transaction {
                    try execute("DELETE FROM finder")
                    try query("SELECT num,normalized FROM notes") { stmt in
                        try addIndex(sqlite3_column_int64(stmt, 0), Self.text(stmt, 1))
                    }
                    try execute("PRAGMA user_version=1")
                }
            }
        }
    }
    deinit { sqlite3_close(db) }
    private func failure() -> LedgerError { LedgerError("记忆库操作失败（\(sqlite3_errcode(db))）。") }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }
    private func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
    private static func text(_ s: OpaquePointer, _ n: Int32) -> String {
        sqlite3_column_text(s, n).map { String(cString: $0) } ?? ""
    }
    private func query(
        _ sql: String, _ bindings: [String] = [], blob: Data? = nil, row: (OpaquePointer) throws -> Void = { _ in }
    )
        throws
    {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (index, text) in bindings.enumerated() {
            guard
                sqlite3_bind_text(
                    statement, Int32(index + 1), text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    == SQLITE_OK
            else { throw failure() }
        }
        if let blob {
            let status = blob.withUnsafeBytes { bytes in
                sqlite3_bind_blob(
                    statement, Int32(bindings.count + 1), bytes.baseAddress, Int32(bytes.count),
                    unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            guard status == SQLITE_OK else { throw failure() }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }
    private func scalar(_ sql: String, _ bindings: [String] = []) throws -> Int64 {
        var n: Int64 = 0
        try query(sql, bindings) { n = sqlite3_column_int64($0, 0) }
        return n
    }
    public var count: Int { get throws { Int(try scalar("SELECT count(*) FROM notes")) } }
    private func addIndex(_ number: Int64, _ normalized: String) throws {
        if usesFTS {
            try query(
                "INSERT INTO finder(rowid,tokens) VALUES(?,?)", [String(number), MemoryQuery.tokens(normalized)])
        } else {
            try execute("PRAGMA user_version=0")
        }
    }
    private func deleteIndex(_ n: Int64) throws {
        if usesFTS {
            try query("DELETE FROM finder WHERE rowid=?", [String(n)])
        } else {
            try execute("PRAGMA user_version=0")
        }
    }
    public func save(_ item: MemoryNote) throws {
        try save(item, art: nil, replace: false)
    }
    public func saveSolution(_ item: Solution, art: Data? = nil) throws {
        guard let note = item.note, art.map({ (1...1_048_576).contains($0.count) }) != false
        else { throw LedgerError("请写下问题与解法。正文共限 32 KiB，附图限 1 MiB。") }
        try save(note, art: art, replace: true)
    }
    public func solutionArt(_ id: UUID) throws -> Data? {
        var result: Data?
        try query("SELECT image FROM solution_art WHERE id=? AND length(image)<=1048576", [id.uuidString]) {
            stmt in
            let length = Int(sqlite3_column_bytes(stmt, 0))
            if length > 0, let ptr = sqlite3_column_blob(stmt, 0) { result = Data(bytes: ptr, count: length) }
        }
        return result
    }
    private func save(_ item: MemoryNote, art: Data?, replace: Bool) throws {
        guard item.valid else { throw LedgerError("请填写正文，正文限 32 KiB，标题和标签请写短一些。") }
        try transaction {
            let id = item.id.uuidString
            var n = try scalar("SELECT num FROM notes WHERE id=?", [id])
            if n == 0 {
                guard try count < Self.limit else { throw LedgerError("最多保存 2000 条，先移除不再需要的记录。") }
            } else {
                try deleteIndex(n)
            }
            let normalized = MemoryQuery.fold(item.searchable)
            try query(
                """
                INSERT INTO notes(id,stamp,title,body,tags,kind,pinned,normalized) VALUES(?,?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET stamp=excluded.stamp,title=excluded.title,body=excluded.body,
                    tags=excluded.tags,kind=excluded.kind,pinned=excluded.pinned,normalized=excluded.normalized
                """,
                [
                    id, String(item.date.timeIntervalSince1970), item.title, item.body, item.tags,
                    item.origin.rawValue, item.pinned ? "1" : "0", normalized,
                ])
            if n == 0 { n = sqlite3_last_insert_rowid(db) }
            try addIndex(n, normalized)
            if replace || item.origin != .solution {
                try query("DELETE FROM solution_art WHERE id=?", [id])
                if let art {
                    guard
                        try scalar("SELECT COALESCE(sum(length(image)),0) FROM solution_art") + Int64(art.count)
                            <= 25_165_824
                    else { throw LedgerError("经验附图已达 24 MiB 上限。请取消附图或删除旧图。") }
                    try query("INSERT INTO solution_art(id,image) VALUES(?,?)", [id], blob: art)
                }
            }
        }
    }
    public func remove(_ id: UUID) throws {
        try transaction {
            let n = try scalar("SELECT num FROM notes WHERE id=?", [id.uuidString])
            if n > 0 {
                try deleteIndex(n)
                try query("DELETE FROM solution_art WHERE id=?", [id.uuidString])
                try query("DELETE FROM notes WHERE num=?", [String(n)])
            }
        }
    }
    public func clear() throws {
        try transaction {
            if usesFTS { try execute("DELETE FROM finder") } else { try execute("PRAGMA user_version=0") }
            try execute("DELETE FROM solution_art; DELETE FROM notes")
        }
        try execute("VACUUM")
    }
    /// Read text candidates only. The optional image is fetched separately
    /// when one result is opened, and never participates in the FTS index.
    public func recall(_ request: String) throws -> [SolutionMatch] {
        let terms = ErrorTerms(request)
        if request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try search("", source: .solution).prefix(12).map { SolutionMatch($0, score: 0) }
        }
        var sql = "SELECT id,stamp,title,body,tags,pinned FROM notes WHERE kind=?"
        var binds = [MemorySource.solution.rawValue]
        if usesFTS, !terms.tokens.isEmpty {
            // Restrict the candidates before ranking. Otherwise a busy journal
            // can push every solution out of the bounded shortlist.
            sql += """
                 AND num IN (
                    SELECT finder.rowid FROM finder
                    JOIN notes AS candidate ON candidate.num = finder.rowid
                    WHERE finder MATCH ? AND candidate.kind = ?
                    ORDER BY finder.rank LIMIT 192
                )
                """
            binds.append(terms.tokens.map { "\"" + $0 + "\"*" }.joined(separator: " OR "))
            binds.append(MemorySource.solution.rawValue)
        }
        var best = [SolutionMatch]()
        try query(sql + " ORDER BY pinned DESC,stamp DESC", binds) { s in
            try Task.checkCancellation()
            guard let id = UUID(uuidString: Self.text(s, 0)) else { return }
            let item = MemoryNote(
                Self.text(s, 2), body: Self.text(s, 3), tags: Self.text(s, 4), origin: .solution,
                pinned: sqlite3_column_int(s, 5) == 1,
                date: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)), id: id)
            guard let entry = Solution(item) else { return }
            let score = max(terms.score(entry.problem), terms.score(entry.title + " " + entry.tags))
            guard score > 0 else { return }
            let index = best.firstIndex { $0.score < score } ?? best.count
            if index < 12 {
                best.insert(SolutionMatch(item, score: score), at: index)
                if best.count > 12 { best.removeLast() }
            }
        }
        return best
    }

    public func search(
        _ text: String, source: MemorySource? = nil, pinned: Bool = false, since: Date? = nil, offset: Int = 0
    ) throws -> [MemoryNote] {
        var filters = [String]()
        var bindings = [String]()
        if let source {
            filters.append("kind=?")
            bindings.append(source.rawValue)
        }
        if pinned { filters.append("pinned=1") }
        if let since {
            filters.append("stamp>=?")
            bindings.append(String(since.timeIntervalSince1970))
        }
        let terms = MemoryQuery.terms(text)
        if usesFTS, let expression = MemoryQuery.expression(text) {
            filters.append("num IN (SELECT rowid FROM finder WHERE finder MATCH ?)")
            bindings.append(expression)
            // Exact punctuation still matters in snippets such as C++ or #42.
            for token in terms
            where token.unicodeScalars.contains(where: { !CharacterSet.alphanumerics.contains($0) }) {
                filters.append("instr(normalized,?)>0")
                bindings.append(token)
            }
        } else {
            for token in terms {
                filters.append("instr(normalized,?)>0")
                bindings.append(token)
            }
        }
        let clause = filters.isEmpty ? "" : " WHERE " + filters.joined(separator: " AND ")
        var result = [MemoryNote]()
        try query(
            "SELECT id,stamp,title,body,tags,kind,pinned FROM notes" + clause
                + " ORDER BY pinned DESC,stamp DESC,num DESC LIMIT ? OFFSET ?",
            bindings + [String(Self.page), String(max(0, offset))]
        ) { s in
            guard let uuid = UUID(uuidString: Self.text(s, 0)), let kind = MemorySource(rawValue: Self.text(s, 5))
            else { return }
            result.append(
                MemoryNote(
                    Self.text(s, 2), body: Self.text(s, 3), tags: Self.text(s, 4), origin: kind,
                    pinned: sqlite3_column_int(s, 6) == 1,
                    date: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)), id: uuid))
        }
        return result
    }
}
