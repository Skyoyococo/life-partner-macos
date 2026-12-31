import BuddyCore
import Foundation
import Testing

@Test func sixWedgesWithSafeCenterAndOuterCancel() {
    for i in 0..<6 {
        let angle = Double(i) * Double.pi / 3
        #expect(RingLayout.index(x: sin(angle) * 100, y: cos(angle) * 100) == i)
        #expect(RingLayout.index(x: sin(angle) * 100, y: cos(angle) * 100, insideWheel: true) == i)
    }
    #expect(RingLayout.index(x: 0, y: 10) == nil)
    #expect(RingLayout.index(x: 0, y: 54, insideWheel: true) == nil)
    #expect(RingLayout.index(x: 0, y: 154, insideWheel: true) == nil)
    #expect(RingLayout.index(x: 0, y: 220) == 0)
    #expect(RingLayout.index(x: 500, y: 10) == nil)
    #expect(RingLayout.index(x: .nan, y: 0) == nil)
    var config = RingLayout()
    #expect(config.valid)
    config.slots[1] = "wheel"
    #expect(!config.valid)
}

@Test func oldWheelKeepsCustomToolsAndIndependentMousePreference() throws {
    let old = #"{"slots":["note","bag","none","quick","stats","mediaPlay"],"hold":false,"delay":650}"#
    var layout = try JSONDecoder().decode(RingLayout.self, from: Data(old.utf8))
    #expect(layout.valid && layout.petHold && !layout.hold)
    #expect(layout.delay == 650)
    #expect(layout.slots == ["note", "bag", "none", "quick", "stats", "mediaPlay"])
    layout.petHold = false
    layout.hold = true
    let saved = try JSONEncoder().encode(layout)
    #expect(try JSONDecoder().decode(RingLayout.self, from: saved) == layout)
    #expect(RingLayout().petHold)
}
