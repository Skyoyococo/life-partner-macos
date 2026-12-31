import BuddyCore
import Foundation
import Testing

@Test func arrivalOnlySettledNewFiles() throws {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
        UUID().uuidString, isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    for k in ["old", "x.part", "x.crdownload", "x.DOWNLOAD", "x.tmp", ".hidden", "x.aria2", "x.icloud"] {
        try Data("xyz".utf8).write(to: folder.appendingPathComponent(k))
    }
    let old = folder.appendingPathComponent("old")
    let link = folder.appendingPathComponent("link")
    try fm.createSymbolicLink(at: link, withDestinationURL: old)
    let first = try Arrival.scan(folder)
    #expect(first.count == 1)
    var tracker = ArrivalTracker()
    tracker.observe(first, initial: true)
    try Data("changed".utf8).write(to: old)
    tracker.observe(try Arrival.scan(folder))
    #expect(tracker.candidates.isEmpty)
    let file = folder.appendingPathComponent("x.mp4")
    try fm.moveItem(at: folder.appendingPathComponent("x.part"), to: file)
    tracker.observe(try Arrival.scan(folder))
    let item = try #require(tracker.candidates.first)
    #expect(item.bytes == 3)
    try Data("...still writing...".utf8).write(to: file)
    let current = try #require(Arrival(file))
    #expect(tracker.verify(item, now: current) == false)
    #expect(tracker.verify(current, now: current) == true)
    tracker.observe(try Arrival.scan(folder))
    #expect(tracker.candidates.isEmpty)
    #expect(throws: (any Error).self) { try Arrival.scan(folder, limit: 1) }
}
