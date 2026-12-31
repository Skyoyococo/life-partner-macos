import BuddyCore
import Foundation
import Testing

@Test func solutionSearchAndAttachmentLifecycle() throws {
    for use in [true, false] {
        let db = try MemoryIndex(path: ":memory:", preferFTS: use)
        let first = Solution("EADDRINUSE bind address 127.0.0.1 port 8080", fix: "切换开发端口", tags: "端口 冲突")
        let other = Solution("EACCES permission denied", fix: "核对文件所有者", tags: "访问权限")
        let image = Data([1, 2, 0, 255])
        try db.saveSolution(first, art: image)
        try db.saveSolution(other)
        try db.save(MemoryNote("无关手记", body: "EACCES permission denied"))
        #expect(try db.count == 3)
        let hit = try db.recall("Error EADDRINUSE address already in use port 8080")
        #expect(hit.first?.id == first.id)
        #expect(try db.recall("访问权限").first?.id == other.id)
        #expect(try db.recall("EACCES permission denied").count == 1)
        #expect(try db.recall("completely unmatched").isEmpty)
        let hits = try db.search("切换", source: .solution)
        #expect(hits.first.flatMap { Solution($0) } == first)
        var pinned = hits.first!
        pinned.pinned = true
        try db.save(pinned)
        #expect(try db.solutionArt(first.id) == image)
        #expect(throws: LedgerError.self) { try db.saveSolution(first, art: Data(count: 1_048_577)) }
        #expect(try db.solutionArt(first.id) == image)
        try db.saveSolution(first)
        #expect(try db.solutionArt(first.id) == nil)
        try db.saveSolution(first, art: image)
        try db.remove(first.id)
        #expect(try db.solutionArt(first.id) == nil)
        try db.saveSolution(other, art: image)
        try db.clear()
        #expect(try db.solutionArt(other.id) == nil)
    }
}
@Test func contextEventsAreScoped() {
    let rule = ContextRule(
        kind: .folder, label: "示例", bundle: "org.test", target: "/Projects/Example", text: "先跑测试", repeating: true)
    let doc = ContextRule(
        kind: .file, label: "示例", bundle: "org.test", target: "/Projects/Example/a", text: "分享前复核")
    var matcher = ContextMatcher()
    let rules = [doc, rule]
    let other = matcher.fire(rules, app: "org.other", file: doc.target)
    let prefix = matcher.fire(rules, app: "org.test", file: "/Projects/Example2/other")
    #expect(other.isEmpty && prefix.isEmpty)
    let triggered = matcher.fire(rules, app: "org.test", file: doc.target)
    #expect(triggered == rules)
    let again = matcher.fire(rules, app: "org.test", file: "/Projects/Example/b")
    #expect(again.isEmpty)
    let leave = matcher.fire(rules, app: "org.test", file: "/Projects/Example/../b")
    #expect(leave.isEmpty)
    let back = matcher.fire(rules, app: "org.test", file: doc.target)
    #expect(back == rules)
    let mount = ContextRule(kind: .volume, label: "随身盘", target: "volume-A", text: "记得备份")
    #expect(mount.matches(app: nil, file: nil, volume: "volume-A"))
    #expect(!mount.matches(app: nil, file: nil, volume: "volume-B"))
    let app = ContextRule(kind: .app, label: "笔记", bundle: "org.test", text: "记点东西")
    #expect(app.matches(app: "org.test", file: nil, volume: nil))
    #expect(!app.matches(app: "org.test", file: "/notes", volume: nil))
}

@Test func ordinaryNotesCannotCrowdOutSolutions() throws {
    let index = try MemoryIndex(path: ":memory:")
    for _ in 0..<200 { try index.save(MemoryNote("EADDRINUSE", body: "EADDRINUSE EADDRINUSE")) }
    let wanted = Solution("EADDRINUSE 127.0.0.1 8080", fix: "换个空闲端口。")
    try index.saveSolution(wanted)
    let rows = try index.recall("EADDRINUSE")
    #expect(rows.map(\.id) == [wanted.id])
}
