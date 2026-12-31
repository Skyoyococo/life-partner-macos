import Testing

@testable import BuddyCore

@Test func quickLayoutPreferences() {
    let tools = ["area", "window", "paste", "clipboard", "summon", "guard"]
    var layout = QuickLayout(toolIDs: tools)
    #expect(layout.visible == QuickLayout.standard)
    #expect(layout.rows.map(\.count) == [2, 2, 1])
    layout.toggle(.record(.pee))
    layout.move(.record(.smoking), to: 1)
    layout.toggle(.tool("window"))
    #expect(
        layout.rows == [
            [.record(.water)], [.record(.smoking)], [.record(.poop), .record(.expense)], [.tool("window")],
        ])
    #expect(
        layout.hidden == [
            .record(.pee), .tool("area"), .tool("paste"), .tool("clipboard"), .tool("summon"), .tool("guard"),
        ])
    #expect(QuickLayout(toolIDs: tools, stored: layout.stored + ["unknown", "record.0"]) == layout)
    layout.reset(work: true)
    #expect(layout.visible == QuickLayout.work)
    layout.reset()
    #expect(layout.visible == QuickLayout.standard)
    for item in layout.visible { layout.toggle(item) }
    #expect(QuickLayout(toolIDs: tools, stored: layout.stored).rows.isEmpty)
    #expect(QuickLayout(toolIDs: tools, stored: ["tool.removed"]).visible == QuickLayout.standard)
}

@Test func quickLayoutAllCombinations() {
    let tools = [
        "area", "window", "full", "delay", "paste", "open", "clipboard", "summon", "guard", "gestures", "words",
        "translate", "watch", "live",
    ]
    let catalog = QuickLayout.standard + tools.map(QuickTile.tool)
    for mask in 0..<(1 << catalog.count) {
        let selected = catalog.indices.filter { mask & (1 << $0) != 0 }.map { catalog[$0] }
        let layout = QuickLayout(toolIDs: tools, stored: selected.map(\.id))
        let rows = layout.rows
        #expect(rows.flatMap { $0 } == selected)
        #expect(rows.allSatisfy { $0.count == 1 || ($0.count == 2 && !$0.contains(.record(.smoking))) })
    }
}
