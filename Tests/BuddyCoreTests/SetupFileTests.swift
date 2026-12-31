import BuddyCore
import Foundation
import Testing

@Test func configurationRoundTrip() throws {
    let allowed: Set<String> = [
        "area", "bag", "translate", "clipboard", "note", "guard", "words", "fileUse", "routine.not-shareable",
    ]
    var f = SetupFile()
    f.actions = SetupActions("guard", "area")
    f.keys = ["area": SetupKey("S", 6144)]
    f.tiles = ["tool.area", "tool.note"]
    f.ring = RingLayout()
    f.overrides = ["com.apple.Safari": [0: "words", 2: "fileUse"]]
    f.modules = ["language": true, "clipboard": false]
    let data = try f.encoded(tools: allowed)
    let decoded = try SetupFile.read(data, tools: allowed)
    #expect(decoded == f)
    #expect(decoded.parts.count == 6)
    let only = decoded.keeping([.modules])
    #expect(
        only.keys == nil && only.overrides == nil && only.ring == nil && only.actions == nil && only.tiles == nil)
    let p = only.policy(on: ModulePolicy(stored: ["language", "duty"]))
    #expect(p.allows(.language) && !p.allows(.duty) && !p.allows(.clipboard))
    var unknown = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    unknown["userNote"] = "never accepted"
    let extra = try JSONSerialization.data(withJSONObject: unknown)
    #expect(throws: SetupIssue.format) { try SetupFile.read(extra, tools: allowed) }
    #expect(throws: SetupIssue.size) { try SetupFile.read(Data(count: 65537), tools: allowed) }
    f.keys = ["area": SetupKey("S", 6144), "words": SetupKey("S", 6144)]
    #expect(throws: SetupIssue.binding) { try f.validate(tools: allowed) }
    f.keys = ["guard": SetupKey("L", 6144)]
    #expect(throws: SetupIssue.binding) { try f.validate(tools: allowed) }
    f.keys = nil
    f.tiles = ["tool.routine.not-shareable"]
    #expect(throws: SetupIssue.layout) { try f.validate(tools: allowed) }
    f.tiles = ["tool.area", "tool.area"]
    #expect(throws: SetupIssue.layout) { try f.validate(tools: allowed) }
    f.tiles = nil
    f.overrides = ["/tmp/path": [0: "area"]]
    #expect(throws: SetupIssue.layout) { try f.validate(tools: allowed) }
    f.overrides = nil
    f.modules = ["shareSetup": false]
    #expect(throws: SetupIssue.item) { try f.validate(tools: allowed) }
    f.modules = ["not-a-module": true]
    #expect(throws: SetupIssue.item) { try f.validate(tools: allowed) }
    f.modules = nil
    f.ring?.slots[0] = "wheel"
    #expect(throws: SetupIssue.layout) { try f.validate(tools: allowed) }
}
@Test func examplesAndSafeKeys() {
    let empty = ModulePolicy(stored: PartnerModule.allCases.map(\.id))
    for template in SetupExample.allCases {
        let profile = template.file
        let policy = profile.policy(on: empty)
        #expect(profile.ring?.slots.allSatisfy { policy.allows(tool: $0) } == true)
        #expect(policy.allows(.wheel) && policy.allows(.pet))
    }
    #expect(SetupKey("Q", 256).code == nil && SetupKey("Q", 4352).code == nil)
    #expect(
        SetupKey("6", 768).code == nil && SetupKey("D", 0).code == nil && SetupKey("Q", UInt32.max).code == nil)
    #expect(SetupKey("V", 6144).code == 9)
    #expect(SetupKey("v", 6144).code == nil)
    #expect(Set(SetupKey.positions.values).count == 36)
    #expect(!SetupFile.validBundle("name.💧") && !SetupFile.validBundle("a..b"))
}
