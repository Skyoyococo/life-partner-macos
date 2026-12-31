import BuddyCore
import Foundation
import Testing

@Test func moduleAreasHaveNoDuplicatesOrOrphans() {
    let flat = ModuleArea.allCases.flatMap(\.modules)
    #expect(flat.count == 58)
    #expect(Set(flat).count == flat.count)
    #expect(Set(flat) == Set(PartnerModule.allCases))
    #expect(flat.allSatisfy { !$0.detail.isEmpty })
    #expect(ModuleArea.allCases.count == 6)
}

@Test func featureGuideMatchesTheModuleManager() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let guide = try String(contentsOf: root.appendingPathComponent("Docs/Features.md"), encoding: .utf8)
    var section = ""
    var seen = Set<PartnerModule>()
    for line in guide.components(separatedBy: .newlines) {
        if line.hasPrefix("## ") { section = String(line.dropFirst(3)) }
        guard line.hasPrefix("| [") else { continue }
        let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        try #require(cells.count == 3)
        let module = try #require(
            PartnerModule.allCases.first { cells[0].hasPrefix("[\($0.title)](") },
            "Unknown feature table entry: \(cells[0])")
        #expect(seen.insert(module).inserted, "Duplicate entry: \(module.title)")
        #expect(ModuleArea(rawValue: section)?.modules.contains(module) == true, "Wrong group: \(module.title)")
        let presets = WorkspacePreset.allCases.filter { $0.policy.allows(module) }
        let label = presets == WorkspacePreset.allCases ? "四套都有" : presets.map(\.title).joined(separator: "、")
        #expect(cells[1] == label, "Wrong presets: \(module.title)")
    }
    #expect(seen == Set(PartnerModule.allCases))
}

@Test func starterLayoutsAndPoliciesAgree() {
    #expect(WorkspacePreset.allCases.count == 4)
    for preset in WorkspacePreset.allCases {
        let p = preset.policy
        #expect(WorkspacePreset.matching(p) == preset)
        #expect(ModulePolicy(stored: p.stored) == p)
        #expect(Set(PartnerModule.allCases.filter { p.allows($0) }) == preset.modules)
        #expect(p.allows(tool: "modules"))
        #expect(p.allows(.pet) && p.allows(.dropWheel) && p.allows(.screenshots))
        #expect(RingLayout.standard.allSatisfy { p.allows(tool: $0) })
        #expect(Set(preset.tiles).count == preset.tiles.count)
        for case .tool(let id) in preset.tiles {
            #expect(PartnerModule.owner(of: id) != nil && p.allows(tool: id))
        }
        if preset != .full {
            #expect(!p.allows(.mouseWheel) && !p.allows(.volume) && !p.allows(.awake))
            #expect(!p.allows(.phone) && !p.allows(.gestures))
        }
    }
    #expect(WorkspacePreset.full.modules == Set(PartnerModule.allCases))
    #expect(WorkspacePreset.office.policy.allows(.windowMagic))
    #expect(WorkspacePreset.life.tiles == QuickLayout.standard)
    #expect(WorkspacePreset.light.modules.count < WorkspacePreset.office.modules.count)
    #expect(WorkspacePreset.light.modules.count < WorkspacePreset.life.modules.count)
}

@Test func upgradesAndEmptyCustomLayoutsAreNeverReset() throws {
    let id = "local.life-partner.setup-test." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: id))
    defer { store.removePersistentDomain(forName: id) }
    #expect(!FirstLaunch.seedIfNew(hasLedger: true, defaults: store))
    for key in [
        FirstLaunch.layoutKey, FirstLaunch.modulesKey, "desktopPet.v1", "toolShortcuts", "modules.configured31",
    ] {
        store.set([String](), forKey: key)
        #expect(!FirstLaunch.seedIfNew(hasLedger: false, defaults: store))
        #expect(store.stringArray(forKey: key) == [])
        store.removeObject(forKey: key)
    }
    #expect(FirstLaunch.seedIfNew(hasLedger: false, defaults: store))
    #expect(store.stringArray(forKey: FirstLaunch.layoutKey) == WorkspacePreset.light.tiles.map(\.id))
    #expect(store.stringArray(forKey: FirstLaunch.modulesKey) == WorkspacePreset.light.policy.stored)
    store.set(["custom-key"], forKey: FirstLaunch.layoutKey)
    #expect(!FirstLaunch.seedIfNew(hasLedger: false, defaults: store))
    #expect(store.stringArray(forKey: FirstLaunch.layoutKey) == ["custom-key"])
    store.removePersistentDomain(forName: id)
    store.set(true, forKey: FirstLaunch.key)
    #expect(!FirstLaunch.shouldOffer(hasLedger: false, defaults: store))
}

@Test func newFeatureGuidesCoverEveryReleaseGroup() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let guide = try String(contentsOf: root.appendingPathComponent("Docs/Tools-5.0.md"), encoding: .utf8)
    let sections = guide.split(separator: "\n").filter { $0.hasPrefix("## ") }.map { String($0.dropFirst(3)) }
    let recent = PartnerModule.additions
    #expect(sections.count == recent.count && Set(sections) == Set(recent.map(\.title)))
    #expect(WorkspacePreset.light.modules.isDisjoint(with: recent))
    #expect(
        Dictionary(grouping: recent, by: { $0.introduced ?? "" }).mapValues(\.count) == [
            "4.1": 4, "4.2": 4, "4.3": 3, "5.0": 3,
        ])
    for file in ["README.md", "README.en.md"] {
        let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
        for m in recent {
            #expect(text.contains("(Docs/Tools-5.0.md#\(m.title))"), "Missing \(m.title) in \(file)")
        }
    }
}
