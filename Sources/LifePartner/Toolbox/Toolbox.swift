import AppKit
import BuddyCore
import Carbon.HIToolbox

struct ToolKey: Equatable, Codable {
    var code = UInt32(kVK_ANSI_S)
    var modifiers = UInt32(controlKey | optionKey)
    var letter = "S"

    init() {}
    init(_ letter: String, _ code: Int, modifiers: Int = controlKey | optionKey) {
        self.letter = letter
        self.code = UInt32(code)
        self.modifiers = UInt32(modifiers)
    }
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.intersection([.command, .option, .control]).isEmpty,
            let name = event.charactersIgnoringModifiers?.uppercased(),
            name.count == 1, name.range(of: "^[A-Z0-9]$", options: .regularExpression) != nil
        else { return nil }
        code = UInt32(event.keyCode)
        modifiers = Self.carbonModifiers(flags)
        letter = name
    }
    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        return modifiers
    }
    var title: String {
        var result = ""
        for (flag, mark) in [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")] {
            if modifiers & UInt32(flag) != 0 { result += mark }
        }
        return result + letter
    }
}

/// Register a tool once. Menus, search, desktop shortcuts and WidgetKit use the same identifiers.
@MainActor
struct Tool {
    let id: String
    let title: String
    let symbol: String
    let help: String
    let run: () -> Void
}

enum ToolScope: String, CaseIterable {
    case all = "全部"
    case office = "办公"
    case pet = "桌宠"
    case screen = "屏幕"
    case image = "图片"
    case development = "开发"
    case routines = "组合"
}

@MainActor
struct ToolGroup {
    var scope: ToolScope = .office
    let title: String
    let items: [Tool]
    var menu: (() -> NSMenu)? = nil
    var menuTitle: (() -> String)? = nil
}

@MainActor
final class Toolbox: NSObject {
    private(set) var groups: [ToolGroup]
    private(set) var items: [Tool]
    private let defaults: UserDefaults?
    private var shortcuts: [String: ToolKey] = [:]
    private var bindings: [String: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var recordKey: ((ToolKey) -> Void)?
    private(set) var pressedTool: String?
    private var holds: [String: (time: TimeInterval, location: NSPoint)] = [:]
    var releasePeek: (String, NSPoint) -> Void = { _, _ in }
    var prepare: () -> Bool = { true }
    var guarding: () -> Bool = { false }
    var changed: () -> Void = {}
    var allowed: (String) -> Bool
    var disabled: (String) -> Void = { _ in }
    var onSummonDown: () -> Bool = { false }
    var onSummonUp: () -> Void = {}
    var onMagicUp: () -> Void = {}
    var activeItems: [Tool] { items.filter { allowed($0.id) } }

    init(groups: [ToolGroup], defaults: UserDefaults?, allowed: @escaping (String) -> Bool = { _ in true }) {
        self.allowed = allowed
        self.groups = groups
        items = groups.flatMap(\.items)
        precondition(Set(items.map(\.id)).count == items.count)
        self.defaults = defaults
        super.init()
        if let data = defaults?.data(forKey: "toolShortcuts"),
            let saved = try? JSONDecoder().decode([String: ToolKey].self, from: data)
        {
            shortcuts = saved
        } else if defaults?.bool(forKey: "screenshotDisabled") != true {
            // Migrate the former standalone screenshot preference, including a custom binding.
            let old = defaults?.data(forKey: "screenshotKey").flatMap {
                try? JSONDecoder().decode(ToolKey.self, from: $0)
            }
            shortcuts["area"] = old ?? ToolKey()
        }
        // Seed once, keeping existing bindings (including cleared keys) on upgrades.
        if defaults?.bool(forKey: "officeKeys.v1") != true {
            // New installs keep ⌘B available for bold. Never rewrite someone’s saved binding.
            let fresh = defaults == nil || defaults?.bool(forKey: FirstLaunch.seedKey) == true
            for (id, key) in [
                ("clipboard", ToolKey("B", kVK_ANSI_B, modifiers: fresh ? controlKey | optionKey : cmdKey)),
                ("guard", ToolKey("L", kVK_ANSI_L)),
                ("summon", ToolKey("P", kVK_ANSI_P)),
            ]
            where items.contains(where: { $0.id == id }) && shortcuts[id] == nil && !shortcuts.values.contains(key)
            {
                shortcuts[id] = key
            }
            defaults?.set(try? JSONEncoder().encode(shortcuts), forKey: "toolShortcuts")
            defaults?.set(true, forKey: "officeKeys.v1")
        }
        if defaults?.bool(forKey: "languageKey.v1") != true {
            let key = ToolKey("D", kVK_ANSI_D)
            if shortcuts["translate"] == nil, !shortcuts.values.contains(key) {
                shortcuts["translate"] = key
                defaults?.set(try? JSONEncoder().encode(shortcuts), forKey: "toolShortcuts")
            }
            defaults?.set(true, forKey: "languageKey.v1")
        }
        if defaults?.bool(forKey: "partnerKeys.v1") != true {
            let key = ToolKey("V", kVK_ANSI_V)
            if items.contains(where: { $0.id == "pasteNext" }),
                shortcuts["pasteNext"] == nil && !shortcuts.values.contains(key)
            {
                shortcuts["pasteNext"] = key
                defaults?.set(try? JSONEncoder().encode(shortcuts), forKey: "toolShortcuts")
            }
            defaults?.set(true, forKey: "partnerKeys.v1")
        }
        guard defaults != nil else { return }  // Tests never reserve real shortcuts.
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                        nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr
                else { return OSStatus(eventNotHandledErr) }
                if key.signature == DeskGuard.switchSignature { return noErr }
                guard key.signature == 0x4C50_4353 else { return OSStatus(eventNotHandledErr) }
                let index = Int(key.id) - 1
                MainActor.assumeIsolated {
                    let box = Unmanaged<Toolbox>.fromOpaque(context).takeUnretainedValue()
                    guard box.items.indices.contains(index) else { return }
                    let id = box.items[index].id
                    // Registered keys arrive via Carbon instead of the local key-down monitor.
                    if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
                        box.finishPress(id)
                    } else if let record = box.recordKey, let key = box.shortcuts[id] {
                        record(key)
                    } else {
                        box.beginPress(id)
                    }
                }
                return noErr
            }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        for item in items {
            if let key = shortcuts[item.id] { _ = register(key, for: item.id) }
        }
    }

    /// Dynamic routines occupy the last group. Leave all static Carbon IDs in place.
    func replaceRoutines(_ group: ToolGroup) {
        guard let old = groups.last, old.title == group.title else { return }
        let alive = Set(group.items.map(\.id))
        for tool in old.items {
            if let ref = bindings.removeValue(forKey: tool.id) { UnregisterEventHotKey(ref) }
            holds.removeValue(forKey: tool.id)
            if !alive.contains(tool.id) { shortcuts[tool.id] = nil }
        }
        groups[groups.count - 1] = group
        items = groups.flatMap(\.items)
        for tool in group.items { if let key = shortcuts[tool.id] { _ = register(key, for: tool.id) } }
        defaults?.set(try? JSONEncoder().encode(shortcuts), forKey: "toolShortcuts")
        changed()
    }

    // Only the registered hotkey has a release handler. Ordinary keystrokes never reach this path.
    func beginPress(_ id: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard allowed(id) else { return }
        if id == "summon", !guarding(), recordKey == nil, NSApp.modalWindow == nil, onSummonDown() { return }
        if ["translate", "clipboard", "note", "receipt", "peekShot", "pasteNext", "windowMagic"].contains(id) {
            if let last = holds[id], now - last.time < 30 { return }
            guard !guarding(), recordKey == nil, NSApp.modalWindow == nil else { return }
            holds[id] = (now, NSEvent.mouseLocation)
        }
        pressedTool = id
        defer { pressedTool = nil }
        run(id)
    }
    func finishPress(_ id: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if id == "windowMagic" {
            if holds.removeValue(forKey: id) != nil { onMagicUp() }
            return
        }
        if id == "summon" {
            onSummonUp()
            return
        }
        guard let held = holds.removeValue(forKey: id), now - held.time >= 0.35, !guarding(), recordKey == nil
        else { return }
        releasePeek(id, held.location)
    }
    func syncModules() {
        for item in items {
            let id = item.id
            if allowed(id) {
                if let key = shortcuts[id], bindings[id] == nil { _ = register(key, for: id) }
            } else {
                holds.removeValue(forKey: id)
                if let ref = bindings.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
            }
        }
        changed()
    }
    func stop() {
        holds.removeAll()
        for ref in bindings.values { UnregisterEventHotKey(ref) }
        bindings.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    func title(_ id: String) -> String {
        guard let key = shortcuts[id] else { return "未设置" }
        return key.title + (defaults != nil && bindings[id] == nil ? "（不可用）" : "")
    }
    func available(_ id: String) -> Bool {
        allowed(id) && shortcuts[id] != nil && (defaults == nil || bindings[id] != nil)
    }
    func matches(_ event: NSEvent, id: String) -> Bool {
        guard let key = shortcuts[id], key.code == UInt32(event.keyCode) else { return false }
        return ToolKey.carbonModifiers(event.modifierFlags) == key.modifiers
    }

    var snapshot: ToolboxSnapshot {
        // Put configured shortcuts first so the small six-slot widget stays useful.
        let active = activeItems
        let prioritized = active.filter { shortcuts[$0.id] != nil } + active.filter { shortcuts[$0.id] == nil }
        return ToolboxSnapshot(
            items: prioritized.map {
                .init(id: $0.id, title: $0.title, symbol: $0.symbol, shortcut: title($0.id))
            })
    }

    func run(_ id: String) {
        if guarding() {
            if id == "guard" { items.first { $0.id == id }?.run() }
            return
        }
        guard allowed(id) else {
            disabled(id)
            return
        }
        guard let tool = items.first(where: { $0.id == id }), NSApp.modalWindow == nil, prepare() else { return }
        tool.run()
    }

    private func register(_ key: ToolKey, for id: String, staging policy: ModulePolicy? = nil) -> Bool {
        guard policy?.allows(tool: id) ?? allowed(id), let index = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        guard defaults != nil else { return true }
        if bindings[id] != nil && shortcuts[id] == key { return true }
        var next: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: 0x4C50_4353, id: UInt32(index + 1))
        guard handler != nil,
            RegisterEventHotKey(key.code, key.modifiers, identifier, GetApplicationEventTarget(), 0, &next)
                == noErr,
            let next
        else { return false }
        if let old = bindings[id] { UnregisterEventHotKey(old) }
        bindings[id] = next
        return true
    }

    /// Leave the previous binding active if the new key belongs to another command or app.
    func assign(_ key: ToolKey?, to id: String) -> String? {
        guard !guarding() else { return "请先退出离席守护。" }
        guard items.contains(where: { $0.id == id }) else { return "没有这个工具" }
        if let key {
            for item in items where item.id != id {
                if let other = shortcuts[item.id], other.code == key.code && other.modifiers == key.modifiers {
                    return "「\(item.title)」已使用 \(other.title)，请换一个组合键。"
                }
            }
            guard register(key, for: id) else { return "快捷键已被占用或不可用，请换一个组合键。" }
        } else if let ref = bindings.removeValue(forKey: id) {
            UnregisterEventHotKey(ref)
        }
        shortcuts[id] = key
        defaults?.set(try? JSONEncoder().encode(shortcuts), forKey: "toolShortcuts")
        changed()
        return nil
    }

    func configure(_ tool: Tool) {
        guard allowed(tool.id) else {
            disabled(tool.id)
            return
        }
        guard !guarding(), NSApp.modalWindow == nil, prepare() else { return }
        let alert = NSAlert()
        alert.messageText = tool.title + "快捷键"
        alert.informativeText = "请按下新的组合键。用 ⌃、⌥ 或 ⌘ 搭配字母或数字，也可以加 ⇧。"
        let field = NSTextField(labelWithString: title(tool.id))
        field.frame = NSRect(x: 0, y: 0, width: 285, height: 41)
        field.alignment = .center
        field.font = font(23, .semibold)
        alert.accessoryView = field
        let save = alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清除快捷键")
        var proposed = shortcuts[tool.id]
        save.isEnabled = proposed != nil
        recordKey = { key in
            proposed = key
            save.isEnabled = true
            field.stringValue = key.title
        }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 || event.keyCode == 36 { return event }
            guard let key = ToolKey(event: event) else {
                field.stringValue = "请按组合键"
                save.isEnabled = false
                return nil
            }
            self?.recordKey?(key)
            return nil
        }
        defer {
            recordKey = nil
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        NSApp.activate()
        while true {
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if let problem = assign(proposed, to: tool.id) {
                    alert.informativeText = problem
                    continue
                }
            case .alertThirdButtonReturn: _ = assign(nil, to: tool.id)
            default: return
            }
            return
        }
    }
}

extension Toolbox {
    var staticTools: Set<String> { Set(items.lazy.map(\.id).filter { !$0.hasPrefix("routine.") }) }
    func savedBinding(_ id: String) -> ToolKey? { shortcuts[id] }
    var portableBindings: [String: SetupKey] {
        var result = [String: SetupKey]()
        for id in staticTools where id != "guard" {
            guard let value = shortcuts[id] else { continue }
            let key = SetupKey(value.letter, value.modifiers)
            if key.code == Int(value.code) { result[id] = key }
        }
        return result
    }
    func conflict(_ edits: [String: ToolKey]) -> String? {
        let combined = shortcuts.merging(edits, uniquingKeysWith: { _, value in value })
        let ids = Set(items.map(\.id))
        let labels = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.title) })
        for id in edits.keys.sorted() {
            guard let k = edits[id], ids.contains(id), id != "guard" else { return SetupIssue.binding.rawValue }
            if let other = combined.first(where: {
                $0.key != id && ids.contains($0.key) && $0.value.code == k.code
                    && $0.value.modifiers == k.modifiers
            }) {
                return k.title + " 已分配给「" + (labels[other.key] ?? "其他工具") + "」，请先修改或取消导入快捷键。"
            }
        }
        return nil
    }
    /// An enabled key is reserved before a policy transition can discard any
    /// session. On failure, put all existing registrations back, including swaps.
    func stageBindings(_ edits: [String: ToolKey], for policy: ModulePolicy) -> String? {
        guard !edits.isEmpty else { return nil }
        guard !guarding(), recordKey == nil, NSApp.modalWindow == nil else { return "请先完成快捷键设置或退出守护。" }
        if let error = conflict(edits) { return error }
        let changed = edits.filter { shortcuts[$0.key] != $0.value }
        let old = Set(changed.keys.filter { bindings[$0] != nil })
        func discard() {
            for id in changed.keys {
                holds[id] = nil
                if let ref = bindings.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
            }
        }
        discard()
        for (id, key) in changed where policy.allows(tool: id) {
            guard register(key, for: id, staging: policy) else {
                discard()
                for prior in old {
                    if let k = shortcuts[prior] { _ = register(k, for: prior) }
                }
                return key.title + " 被系统或其他应用占用，未应用配置。"
            }
        }
        shortcuts.merge(changed, uniquingKeysWith: { _, next in next })
        defaults?.set(try? JSONEncoder().encode(shortcuts), forKey: "toolShortcuts")
        return nil
    }
}
