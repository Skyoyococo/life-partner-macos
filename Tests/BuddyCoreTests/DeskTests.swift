import BuddyCore
import CoreGraphics
import Foundation
import Testing

@Test func multiDisplayClampAndMatch() throws {
    let screen = DeskScreen("main", CGRect(x: 0, y: 25, width: 1440, height: 830))
    let extra = DeskScreen("ext", CGRect(x: -1920, y: -120, width: 1920, height: 1100))
    let frame = CGRect(x: -1500, y: 97, width: 860, height: 500)
    let saved = try #require(
        DeskSlot(app: "test", label: "文档", tag: "key", frame: frame, screens: [screen, extra]))
    #expect(saved.screen == "ext")
    #expect(saved.frame(in: [screen, extra]) == frame)
    let fallback = try #require(saved.frame(in: [screen]))
    #expect(screen.bounds.contains(fallback))
    #expect(saved.matchIndex(in: ["key", "key"], single: true) == nil)
    #expect(saved.matchIndex(in: ["x", "key"], single: false) == 1)
    #expect(saved.matchIndex(in: ["x"], single: false) == nil)
    #expect(saved.matchIndex(in: ["x"], single: true) == 0)
    let p = DeskPreset(
        "桌面", slots: [saved],
        links: [
            "https://example.org/path", "https://example.org/path", "http://u:pw@localhost", "file:///Users",
            "other://test", "javascript:alert()",
        ])
    #expect(p.links == ["https://example.org/path"])
    let data = try JSONEncoder().encode(p)
    #expect(try JSONDecoder().decode(DeskPreset.self, from: data) == p)
}
