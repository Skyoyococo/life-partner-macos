import Testing

@testable import BuddyCore

@Test func watchChanges() {
    var detector = WatchDetector(.change(0.5))
    let original = [UInt8](repeating: 0, count: 16)
    var onePixel = original
    onePixel[0] = 255
    var twoPixels = onePixel
    twoPixels[5] = 100
    let frames = [original, [UInt8](repeating: 29, count: 16), onePixel, twoPixels]
    let results = frames.map { detector.changed($0) }
    #expect(results == [false, false, false, true])
}

@Test func watchText() {
    var enter = WatchDetector(.appears("Build succeeded"))
    let arrived = ["busy", "BUILD\nSUCCEEDED ✓"].map { enter.recognized($0) }
    #expect(arrived == [false, true])
    var leave = WatchDetector(.disappears("处理中"))
    let gone = ["", "处理中…", "完成", "处 理 中", "完成", "完成"].map { leave.recognized($0) }
    #expect(gone == [false, false, false, false, false, true])
}
