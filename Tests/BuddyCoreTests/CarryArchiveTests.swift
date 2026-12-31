import BuddyCore
import Foundation
import Testing

@Test func carryRequiresChoiceAndExpires() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let moment = Date(timeIntervalSince1970: 100_000)
    let archive = CarryArchive(root: base)
    #expect(try archive.inspect(now: moment) == nil)
    #expect(throws: LedgerError.self) { try archive.pack([], hours: 4, now: moment) { _ in Data() } }
    let first = Data("test message".utf8)
    let prior = try archive.pack([(.clip, "1")], hours: 1, now: moment) { _ in first }
    #expect(try archive.payload(prior.parts[0], now: moment) == first)
    #expect(throws: LedgerError.self) {
        try archive.pack([(.clip, "1"), (.shot, "2")], hours: 1, now: moment) { i in
            i == 0 ? first : Data(count: CarryArchive.maxPart + 1)
        }
    }
    #expect(try archive.inspect(now: moment) == prior)
    let reloaded = CarryArchive(root: base)
    let second = try reloaded.pack([(.pending, "task")], hours: 1, now: moment) { _ in first }
    #expect(try reloaded.inspect(now: moment) == second)
    #expect(throws: LedgerError.self) { try reloaded.payload(prior.parts[0], now: moment) }
    #expect(try reloaded.inspect(now: moment.addingTimeInterval(3600)) == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: archive.folder.path).isEmpty)
}
@Test func carryRejectsLinksAndPreservesOtherFiles() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let store = CarryArchive(root: base)
    let manifest = try store.pack([(.text, "note")], hours: 4) { _ in Data("sample".utf8) }
    let file = store.folder.appendingPathComponent(manifest.parts[0].id.uuidString + ".carry")
    let target = store.folder.appendingPathComponent("independent")
    try Data("sample".utf8).write(to: target)
    try FileManager.default.removeItem(at: file)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
    #expect(throws: (any Error).self) { try store.payload(manifest.parts[0]) }
    try store.clear()
    #expect(try Data(contentsOf: target) == Data("sample".utf8))
}
