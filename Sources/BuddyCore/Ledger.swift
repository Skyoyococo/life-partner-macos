import Foundation
import SQLite3

public struct LedgerError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

/// Owned by one thread. Daily summaries read only the selected date range via the timestamp index.
public final class Ledger {
    private let db: OpaquePointer
    private typealias Change = (before: Entry?, after: Entry?)
    private var lastChange: [Change]?
    public var canUndo: Bool { lastChange != nil }

    public init(path: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(path, &handle) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? path
            sqlite3_close(handle)
            throw LedgerError(message)
        }
        db = handle
        sqlite3_busy_timeout(db, 1000)
        try execute("PRAGMA cache_size=-512")
        try migrate()
    }

    deinit { sqlite3_close(db) }

    private func failure() -> LedgerError { LedgerError(String(cString: sqlite3_errmsg(db))) }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func migrate() throws {
        var version: Int32 = 0
        try run("PRAGMA user_version", row: { version = sqlite3_column_int($0, 0) })
        guard version < 2 else { throw LedgerError("数据由新版 Life Partner 创建，请更新应用。") }
        guard version == 0 else { return }
        try transaction {
            var legacy = false
            try run(
                "SELECT 1 FROM sqlite_master WHERE type='table' AND name='entries'", row: { _ in legacy = true })
            // The old CHECK constraint only accepts kinds 0 through 3. Keep rowids for tie ordering.
            if legacy { try execute("ALTER TABLE entries RENAME TO entries_legacy") }
            try execute(
                """
                CREATE TABLE entries (
                    id TEXT PRIMARY KEY, kind INTEGER NOT NULL CHECK(kind BETWEEN 0 AND 4),
                    stamp REAL NOT NULL, cents INTEGER NOT NULL, category TEXT NOT NULL, note TEXT NOT NULL,
                    brand TEXT NOT NULL DEFAULT '', pack_price INTEGER NOT NULL DEFAULT 0, sticks INTEGER NOT NULL DEFAULT 0,
                    CHECK ((kind = 3 AND cents BETWEEN 1 AND 9999999999) OR (kind <> 3 AND cents = 0)),
                    CHECK ((brand = '' AND pack_price = 0 AND sticks = 0) OR
                           (kind = 4 AND brand <> '' AND pack_price BETWEEN 1 AND 9999999999 AND sticks BETWEEN 1 AND 999))
                );
                CREATE TABLE packs (
                    brand TEXT NOT NULL, price INTEGER NOT NULL, sticks INTEGER NOT NULL,
                    selected INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(brand, price, sticks)
                );
                CREATE UNIQUE INDEX one_selected_pack ON packs(selected) WHERE selected=1;
                """)
            if legacy {
                try execute(
                    """
                    INSERT INTO entries(rowid,id,kind,stamp,cents,category,note)
                        SELECT rowid,id,kind,stamp,cents,category,note FROM entries_legacy;
                    DROP TABLE entries_legacy;
                    """)
            }
            try execute(
                """
                CREATE INDEX entries_stamp ON entries(stamp);
                CREATE INDEX entries_smoking ON entries(stamp) WHERE kind=4;
                PRAGMA user_version=1;
                """)
        }
    }

    private func run(
        _ sql: String, bind: (OpaquePointer) -> Void = { _ in },
        row: (OpaquePointer) throws -> Void = { _ in }
    ) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure() }
        defer { sqlite3_finalize(stmt) }
        bind(stmt)
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try row(stmt)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    private func bindText(_ value: String, to stmt: OpaquePointer, at index: Int32) {
        sqlite3_bind_text(stmt, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private func bindPack(_ pack: SmokePack?, to s: OpaquePointer, at index: Int32) {
        bindText(pack?.brand ?? "", to: s, at: index)
        sqlite3_bind_int64(s, index + 1, Int64(pack?.price ?? 0))
        sqlite3_bind_int(s, index + 2, Int32(pack?.sticks ?? 0))
    }

    private func readPack(_ s: OpaquePointer, at index: Int32) throws -> SmokePack {
        try SmokePack(
            brand: String(cString: sqlite3_column_text(s, index)),
            price: Int(sqlite3_column_int64(s, index + 1)), sticks: Int(sqlite3_column_int(s, index + 2)))
    }

    public func packs() throws -> PackList {
        var items = [SmokePack]()
        var selected: SmokePack?
        try run(
            "SELECT brand,price,sticks,selected FROM packs ORDER BY rowid DESC",
            row: { s in
                let pack = try readPack(s, at: 0)
                items.append(pack)
                if sqlite3_column_int(s, 3) == 1 { selected = pack }
            })
        return PackList(items: items, selected: selected)
    }

    public func selectPack(_ pack: SmokePack?, replacing old: SmokePack? = nil) throws {
        try transaction {
            if let old {
                try run(
                    "DELETE FROM packs WHERE brand=? AND price=? AND sticks=?",
                    bind: { bindPack(old, to: $0, at: 1) })
            }
            try execute("UPDATE packs SET selected=0 WHERE selected=1")
            if let pack {
                try run(
                    """
                    INSERT INTO packs(brand,price,sticks,selected) VALUES (?,?,?,1)
                    ON CONFLICT(brand,price,sticks) DO UPDATE SET selected=1
                    """, bind: { bindPack(pack, to: $0, at: 1) })
            }
        }
    }

    private func write(_ entry: Entry) throws {
        try run(
            """
            INSERT INTO entries (id,kind,stamp,cents,category,note,brand,pack_price,sticks) VALUES (?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET kind=excluded.kind,stamp=excluded.stamp,
                cents=excluded.cents,category=excluded.category,note=excluded.note,
                brand=excluded.brand,pack_price=excluded.pack_price,sticks=excluded.sticks
            """,
            bind: { s in
                bindText(entry.id.uuidString, to: s, at: 1)
                sqlite3_bind_int(s, 2, Int32(entry.kind.rawValue))
                sqlite3_bind_double(s, 3, entry.date.timeIntervalSince1970)
                sqlite3_bind_int64(s, 4, Int64(entry.cents))
                bindText(entry.category, to: s, at: 5)
                bindText(entry.note, to: s, at: 6)
                bindPack(entry.pack, to: s, at: 7)
            })
    }

    private func remove(_ id: UUID) throws {
        try run("DELETE FROM entries WHERE id=?", bind: { bindText(id.uuidString, to: $0, at: 1) })
    }

    public func save(_ entry: Entry) throws {
        let previous = try lookup(entry.id)
        try write(entry)
        lastChange = [(previous, entry)]
    }

    /// New drafts and edits form one undo step. Recheck the originals inside the transaction
    /// so an outdated preview cannot bring back a deleted entry or overwrite a later correction.
    public func saveDrafts(_ batch: [Entry], replacing originals: [Entry] = []) throws {
        let ids = Set(batch.map(\.id))
        guard (1...40).contains(batch.count), ids.count == batch.count,
            Set(originals.map(\.id)).count == originals.count,
            originals.allSatisfy({ ids.contains($0.id) })
        else { throw LedgerError("请检查补记数量，同一条记录不能改两次") }
        var changes = [Change]()
        try transaction {
            for item in batch {
                let expected = originals.first { $0.id == item.id }
                guard try lookup(item.id) == expected else { throw LedgerError("原记录已经变化，请重新生成草稿") }
                if let expected, expected.retimed(to: item.date) != item { throw LedgerError("已有记录仅允许修改时间") }
                try write(item)
                changes.append((expected, item))
            }
        }
        lastChange = changes
    }

    public func delete(_ id: UUID) throws {
        guard let previous = try lookup(id) else { return }
        try remove(id)
        lastChange = [(previous, nil)]
    }

    /// Remove one matching entry in the same order as the history list. Empty days keep the undo slot.
    @discardableResult
    public func decrement(_ kind: Kind, on date: Date, calendar: Calendar = .current) throws -> Entry? {
        guard kind != .expense else { return nil }
        guard let interval = calendar.dateInterval(of: .day, for: date) else { throw LedgerError("日期无效。") }
        var removed: Entry?
        try run(
            """
            DELETE FROM entries WHERE rowid = (
                SELECT rowid FROM entries WHERE kind = ? AND stamp >= ? AND stamp < ?
                ORDER BY stamp DESC, rowid DESC LIMIT 1
            ) RETURNING id,kind,stamp,cents,category,note,brand,pack_price,sticks
            """,
            bind: { s in
                sqlite3_bind_int(s, 1, Int32(kind.rawValue))
                sqlite3_bind_double(s, 2, interval.start.timeIntervalSince1970)
                sqlite3_bind_double(s, 3, interval.end.timeIntervalSince1970)
            }, row: { removed = try decode($0) })
        if let removed { lastChange = [(removed, nil)] }
        return removed
    }

    public func undo() throws {
        guard let batch = lastChange else { return }
        try transaction {
            for change in batch {
                if let previous = change.before {
                    try write(previous)
                } else if let added = change.after {
                    try remove(added.id)
                }
            }
        }
        lastChange = nil
    }

    private func decode(_ s: OpaquePointer) throws -> Entry {
        func text(_ i: Int32) -> String { String(cString: sqlite3_column_text(s, i)) }
        guard let id = UUID(uuidString: text(0)), let kind = Kind(rawValue: Int(sqlite3_column_int(s, 1))) else {
            throw LedgerError("无法读取这条记录。")
        }
        return Entry(
            id: id, kind: kind, date: Date(timeIntervalSince1970: sqlite3_column_double(s, 2)),
            cents: Int(sqlite3_column_int64(s, 3)), category: text(4), note: text(5),
            pack: sqlite3_column_int(s, 8) > 0 ? try readPack(s, at: 6) : nil)
    }

    private func lookup(_ id: UUID) throws -> Entry? {
        var result: Entry?
        try run(
            "SELECT * FROM entries WHERE id=?", bind: { bindText(id.uuidString, to: $0, at: 1) },
            row: { result = try decode($0) })
        return result
    }

    public func latestSmokingDate() throws -> Date? {
        var result: Date?
        try run(
            "SELECT stamp FROM entries WHERE kind=4 ORDER BY stamp DESC LIMIT 1",
            row: {
                result = Date(timeIntervalSince1970: sqlite3_column_double($0, 0))
            })
        return result
    }

    public func entries(on date: Date, calendar: Calendar = .current) throws -> [Entry] {
        var entries: [Entry] = []
        guard let interval = calendar.dateInterval(of: .day, for: date) else { throw LedgerError("日期无效。") }
        try run(
            "SELECT * FROM entries WHERE stamp>=? AND stamp<? ORDER BY stamp DESC, rowid DESC",
            bind: { s in
                sqlite3_bind_double(s, 1, interval.start.timeIntervalSince1970)
                sqlite3_bind_double(s, 2, interval.end.timeIntervalSince1970)
            }, row: { entries.append(try decode($0)) })
        return entries
    }

    public func days(ending date: Date, count: Int, calendar: Calendar = .current) throws -> [Day] {
        guard count > 0 else { return [] }
        let end = calendar.startOfDay(for: date)
        var result = (1 - count...0).map { Day(calendar.date(byAdding: .day, value: $0, to: end)!) }
        let until = calendar.date(byAdding: .day, value: 1, to: end)!
        var index = 0
        try run(
            "SELECT stamp,kind,cents,pack_price,sticks FROM entries WHERE stamp>=? AND stamp<? ORDER BY stamp",
            bind: { s in
                sqlite3_bind_double(s, 1, result[0].date.timeIntervalSince1970)
                sqlite3_bind_double(s, 2, until.timeIntervalSince1970)
            },
            row: { s in
                let time = sqlite3_column_double(s, 0)
                while index + 1 < count, time >= result[index + 1].date.timeIntervalSince1970 { index += 1 }
                guard let kind = Kind(rawValue: Int(sqlite3_column_int(s, 1))) else { return }
                result[index].add(
                    kind, at: Date(timeIntervalSince1970: time), cents: Int(sqlite3_column_int64(s, 2)),
                    packPrice: Int(sqlite3_column_int64(s, 3)), sticks: Int(sqlite3_column_int(s, 4)))
            })
        return result
    }

    public func exportCSV(to url: URL) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let files = FileManager.default
        defer { try? files.removeItem(at: temp) }
        try Data("\u{feff}时间,类型,金额（元）,分类,备注,烟草品牌,每包价格（元）,每包支数\r\n".utf8).write(to: temp)
        let file = try FileHandle(forWritingTo: temp)
        defer { try? file.close() }
        try file.seekToEnd()
        try run(
            "SELECT * FROM entries ORDER BY stamp",
            row: {
                let line = Export.csvRow(try decode($0), formatter: formatter)
                try file.write(contentsOf: Data(line.utf8))
            })
        try file.close()
        if files.fileExists(atPath: url.path) {
            _ = try files.replaceItemAt(url, withItemAt: temp)
        } else {
            try files.moveItem(at: temp, to: url)
        }
    }
}
