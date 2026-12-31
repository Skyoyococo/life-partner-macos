import BuddyCore
import Foundation
import Testing

@Test func eightDirectionsReuseRingWithoutChangingOldLayout() {
    for count in [6, 7, 8] {
        for n in 0..<count {
            let angle = Double(n) * 2 * Double.pi / Double(count)
            #expect(RingLayout.index(x: sin(angle) * 102, y: cos(angle) * 102, sectors: count) == n)
        }
        #expect(RingLayout.index(x: 0, y: 10, sectors: count) == nil)
        #expect(RingLayout.index(x: 0, y: 155, insideWheel: true, sectors: count) == nil)
    }
    #expect(RingLayout.index(x: 123, y: 0, sectors: 0) == nil)
    #expect(MagicLayout().slots[6] == .left && MagicLayout().slots[4] == .restore)
    var config = MagicLayout()
    config.slots.removeLast()
    #expect(!config.valid)
}

@Test func magicUsesVisibleFrameOnNegativeAndOddDisplays() throws {
    for s in [CGRect(x: 0, y: 28, width: 1440, height: 805), CGRect(x: -1511, y: -512, width: 1511, height: 943)] {
        for gap in [0, 4, 24] {
            let original = CGRect(x: 0, y: 0, width: 680, height: 420)
            func f(_ action: MagicPlacement) throws -> CGRect {
                try #require(action.frame(in: s, original: original, gap: gap))
            }
            for action in MagicPlacement.allCases where action != .restore { #expect(s.contains(try f(action))) }
            let left = try f(.left)
            let right = try f(.right)
            let top = try f(.topRight)
            let bottom = try f(.bottomRight)
            #expect(right.minX - left.maxX == CGFloat(gap))
            #expect(top.minY == s.minY + CGFloat(gap))
            #expect(right.maxX == s.maxX - CGFloat(gap))
            #expect(bottom.minY - top.maxY == CGFloat(gap))
            #expect(try f(.pair).maxX + CGFloat(gap) == f(.narrowRight).minX)
            #expect(try f(.center).size == original.size)
            #expect(MagicPlacement.restore.frame(in: s, original: original, gap: gap) == nil)
        }
    }
}

@Test func workToolsHaveIndependentModuleOwnership() {
    let keys = ["fileUse", "windowMagic", "magicSettings", "quota"]
    for name in keys {
        var state = ModulePolicy()
        for old in [PartnerModule.wheel, .pet, .pocket, .desk, .duty, .development] {
            state.set(old, enabled: false)
        }
        #expect(state.allows(tool: name))
        let module = PartnerModule.owner(of: name)!
        state.set(module, enabled: false)
        let restored = ModulePolicy(stored: state.stored)
        #expect(!restored.allows(tool: name))
        #expect(keys.filter { PartnerModule.owner(of: $0) != module }.allSatisfy { restored.allows(tool: $0) })
    }
}

@Test func nativeOpenFileAndFolderQueryIsReadOnly() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let folder = base.appendingPathComponent("文件 1")
    let sibling = base.appendingPathComponent("文件 12")
    for dir in [folder, sibling] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    defer { try? fm.removeItem(at: base) }
    let file = folder.appendingPathComponent("-试验🍀.txt")
    let alias = base.appendingPathComponent("alias")
    try Data("untouched".utf8).write(to: file)
    try fm.createSymbolicLink(at: alias, withDestinationURL: file)
    let reader = try FileHandle(forReadingFrom: file)
    let other = sibling.appendingPathComponent("other")
    try Data().write(to: other)
    let keep = try FileHandle(forReadingFrom: other)
    defer { try? keep.close() }
    let own = try #require(FileUser(getpid()))
    #expect(own.current)
    #expect(FileUseProbe.search(file).users.contains(own))
    #expect(FileUseProbe.search(alias).users.contains(own))
    #expect(FileUseProbe.search(folder).users.contains(own))
    try reader.close()
    #expect(!FileUseProbe.search(file).users.contains(own))
    #expect(!FileUseProbe.search(folder).users.contains(own))
    #expect(try Data(contentsOf: file) == Data("untouched".utf8))
    #expect(FileUseProbe.search(base.appendingPathComponent("gone")).warning != nil)
    #expect(FileUseProbe.search(URL(string: "https://example.com")!).warning != nil)
    #expect(FileUseProbe.search(folder, until: .now).warning != nil)
}

@Test func occupancyTracksChildProcessLifetime() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let childFolder = base.appendingPathComponent("文稿 é")
    try fm.createDirectory(at: childFolder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }
    let item = base.appendingPathComponent("演示.txt")
    try Data("untouched".utf8).write(to: item)
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["12"]
    child.currentDirectoryURL = childFolder
    let handle = try FileHandle(forReadingFrom: item)
    child.standardInput = handle
    try child.run()
    defer {
        if child.isRunning {
            child.terminate()
            child.waitUntilExit()
        }
    }
    try handle.close()
    let owner = try #require(FileUser(child.processIdentifier))
    #expect(FileUseProbe.search(item).users.contains(owner))
    #expect(FileUseProbe.search(childFolder).users.contains(owner))
    #expect(FileUseProbe.search(base).users.contains(owner))
    child.terminate()
    child.waitUntilExit()
    #expect(!owner.current)
    #expect(!FileUseProbe.search(item).users.contains(owner))
}
