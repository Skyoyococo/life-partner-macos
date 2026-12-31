import BuddyCore
import Testing

@Test func disabledAncestorsKeepChildChoices() {
    var settings = ModulePolicy()
    for (id, parent, child) in [
        ("pasteNext", PartnerModule.clipboard, PartnerModule.queue), ("replay", .subtitles, .replay),
        ("adaptive", .phone, .adaptive), ("earnings", .receipt, .earnings),
    ] {
        settings.set(parent, enabled: false)
        #expect(!settings.allows(tool: id))
        #expect(!settings.disabled.contains(child))
        settings.set(parent, enabled: true)
        #expect(settings.allows(tool: id))
        settings.set(child, enabled: false)
        settings.set(parent, enabled: false)
        settings = ModulePolicy(stored: settings.stored + ["bogus"])
        settings.set(parent, enabled: true)
        #expect(!settings.allows(tool: id))
    }
}
@Test func managerCannotLockItselfOut() {
    let policy = ModulePolicy(stored: PartnerModule.allCases.map(\.rawValue))
    #expect(policy.allows(tool: "modules"))
    for key in [
        "dev.abc", "routine.a", "studio.table", "area", "gif", "duty", "phone", "receipt", "guard", "summon",
    ] {
        #expect(!policy.allows(tool: key))
    }
}

@Test func clipboardMemoryShortcutRequiresBothModules() {
    var p = ModulePolicy()
    for module in [PartnerModule.memory, .clipboard] {
        p.set(module, enabled: false)
        #expect(!p.allows(tool: "rememberClip"))
        p.set(module, enabled: true)
        #expect(p.allows(tool: "rememberClip"))
    }
}
