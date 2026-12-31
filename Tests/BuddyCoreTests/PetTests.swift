import Foundation
import Testing

@testable import BuddyCore

private let ember = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources/Pets/Ember", isDirectory: true)

@Test func petCycleAndImport() throws {
    let pack = try PetPack(url: ember)
    let cycle = try #require(pack.manifest.cycle)
    #expect(pack.manifest.name == "小烟卷")
    #expect(cycle.progress(elapsed: 0) == 0)
    #expect(cycle.progress(elapsed: 89.5) == 0.5)
    #expect(cycle.progress(elapsed: 179.5) == 1)
    #expect(cycle.progress(elapsed: 180) == 0)
    #expect(cycle.progress(elapsed: 600, seconds: 30) == 0)
    #expect(cycle.progress(elapsed: 60, seconds: 300) < 0.21)
    let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: library) }
    let installed = try pack.install(in: library)
    let reloaded = try PetPack(url: installed.appendingPathComponent("pet.json"))
    #expect(reloaded.manifest == pack.manifest)
    let single = try PetPack(url: installed.appendingPathComponent("pet.png"))
    #expect(single.manifest.cycle == nil && single.manifest.states["idle"] == [0])
    #expect(single.manifest.frameWidth == pack.bitmap.width)
    try FileManager.default.removeItem(at: installed.appendingPathComponent("pet.png"))
    try FileManager.default.createSymbolicLink(
        at: installed.appendingPathComponent("pet.png"),
        withDestinationURL: ember.appendingPathComponent("pet.png"))
    #expect(throws: PetError.self) { try PetPack(url: installed) }
}

@Test func rejectInvalidPets() throws {
    let manifest = try PetPack.metadata(in: ember)
    #expect(throws: PetError.self) { try manifest.validate(width: 1151, height: 1536) }
    #expect(throws: PetError.self) { try manifest.validate(width: 4096, height: 4096) }
    let source = try String(contentsOf: ember.appendingPathComponent("pet.json"), encoding: .utf8)
    for (key, bad) in [
        ("\"version\": 1", "\"version\": 2"), ("\"fps\": 5", "\"fps\": 0"), ("356", "518"), ("130", "399"),
        ("180", "0"), ("11]", "12]"), ("\"idle\": [0]", "\"idle\": []"), ("[2]", "[-1]"), ("idle", "execute"),
    ] {
        let raw = source.replacingOccurrences(of: key, with: bad)
        let invalid = try JSONDecoder().decode(PetManifest.self, from: Data(raw.utf8))
        #expect(throws: PetError.self) { try invalid.validate(width: 1152, height: 1536) }
    }
}

@Test func companionStates() throws {
    let folder = ember.deletingLastPathComponent().appendingPathComponent("LittleQing", isDirectory: true)
    let current = try PetPack(url: folder)
    let states = current.manifest.states
    #expect(current.manifest.name == "小青")
    #expect(states["sleep"]?.count == 1)
    #expect(["tap", "receive", "point", "wake", "idle"].allSatisfy { (states[$0]?.count ?? 0) > 1 })
    let data = try Data(contentsOf: folder.appendingPathComponent("pet.json"))
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var custom = states
    custom["carry"] = [1, 3, 5]
    json["states"] = custom
    let upgraded = try JSONDecoder().decode(PetManifest.self, from: JSONSerialization.data(withJSONObject: json))
    try upgraded.validate(width: current.bitmap.width, height: current.bitmap.height)
    #expect(upgraded.states["carry"] == [1, 3, 5])
}
