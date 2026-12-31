import BuddyCore
import Foundation
import Testing

@Test func memorySearchAndUpdate() throws {
    for fts in [true, false] {
        let db = try MemoryIndex(path: ":memory:", preferFTS: fts)
        #expect(db.usesFTS == fts)
        var note = MemoryNote("周一笔记", body: "小青今天要准备工作现场演示。C++ 文档和 MacBook", tags: "设计 review", origin: .ocr)
        try db.save(note)
        let other = MemoryNote("点子", body: "截图取字 Markdown", origin: .manual, pinned: true)
        try db.save(other)
        #expect(try db.count == 2)
        #expect(try db.search("工作现场").first?.id == note.id)
        #expect(try db.search("工作 设计 ＭａＣ").map(\.id) == [note.id])
        #expect(try db.search("C++").count == 1)
        #expect(try db.search("mac", source: .clip).isEmpty)
        #expect(try db.search("").first?.id == other.id)
        #expect(try db.search("取字", pinned: true).count == 1)
        for raw in ["OR 1 = 1", "\"' or not", "**", "NOT *", "#42", "\u{0000}x", "v:foo"] {
            _ = try db.search(raw)
        }
        note.body = "新的内容"
        try db.save(note)
        #expect(try db.search("工作现场").isEmpty)
        #expect(try db.search("新的").first?.body == note.body)
        try db.remove(note.id)
        #expect(try db.search("新的").isEmpty)
        #expect(try db.count == 1)
        try db.clear()
        #expect(try db.count == 0)
    }
}
@Test func memoryOnDiskRebuildAndPagination() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    do {
        let db = try MemoryIndex(path: url.path, preferFTS: false)
        for i in 0...MemoryIndex.page {
            try db.save(MemoryNote("索引", body: "我的文件第 \(i) 个"))
        }
    }
    do {
        let db = try MemoryIndex(path: url.path)
        #expect(try db.search("文件").count == MemoryIndex.page)
        #expect(try db.search("文件", offset: MemoryIndex.page).count == 1)
        #expect(throws: (any Error).self) { try db.save(.init("title", body: "")) }
        #expect(throws: (any Error).self) { try db.save(.init("", body: String(repeating: "我", count: 12000))) }
        #expect(try db.count == MemoryIndex.page + 1)
    }
}
