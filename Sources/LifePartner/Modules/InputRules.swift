import AppKit
import BuddyCore
import Carbon.HIToolbox
import SwiftUI

@MainActor enum KeyboardSources {
    struct Source: Identifiable {
        let id: String
        let label: String
    }
    private static func property(_ s: TISInputSource, _ key: CFString) -> String? {
        guard let ptr = TISGetInputSourceProperty(s, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }
    private static var sources: [TISInputSource] {
        let query =
            [
                kTISPropertyInputSourceCategory!: kTISCategoryKeyboardInputSource!,
                kTISPropertyInputSourceIsSelectCapable!: kCFBooleanTrue!,
            ] as CFDictionary
        return TISCreateInputSourceList(query, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    }
    static var choices: [Source] {
        sources.compactMap {
            guard let id = property($0, kTISPropertyInputSourceID) else { return nil }
            let name = id == "com.apple.inputmethod.SCIM.ITABC" ? "简体拼音" : property($0, kTISPropertyLocalizedName)
            return Source(id: id, label: name ?? id)
        }
    }
    static var current: String? {
        guard let input = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return property(input, kTISPropertyInputSourceID)
    }
    static func select(_ id: String) -> Bool {
        guard !IsSecureEventInputEnabled(),
            let target = sources.first(where: { property($0, kTISPropertyInputSourceID) == id })
        else { return false }
        return TISSelectInputSource(target) == noErr
    }
}

/// Subscribe to app activation only when at least one rule exists. The extra input-source
/// notification for "remember" reports a layout identifier, never keystrokes or document content.
@MainActor final class InputRules: NSObject, ObservableObject {
    struct Rule: Codable, Equatable {
        let name: String
        var source: String
        var last: String?
        var enabled = true
        var selected: String? { source.isEmpty ? last : source }
    }
    private static let key = "system.inputRules"
    private unowned let app: AppDelegate
    private let defaults: UserDefaults?
    private var pending: Task<Void, Never>?
    private var activeApp: String?
    @Published private(set) var rules: [String: Rule]
    @Published private(set) var message = ""
    private(set) var observing = false
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        rules =
            defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Rule].self, from: $0) }
            ?? [:]
        super.init()
    }
    func connect() {
        app.modules.register(
            .inputRules,
            state: { [weak self] in
                self?.observing == true ? "跟随前台应用" : nil
            }, change: { [weak self] _ in self?.configure() })
    }
    func put(_ id: String, _ rule: Rule?) {
        guard !id.isEmpty, rule == nil || rules.count < 64 || rules[id] != nil else { return }
        rules[id] = rule
        persist()
        configure()
    }
    private func persist() {
        if let defaults { defaults.set(try? JSONEncoder().encode(rules), forKey: Self.key) }
    }
    func stop() {
        pending?.cancel()
        pending = nil
        activeApp = nil
        observing = false
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }
    func configure() {
        stop()
        guard app.modules.allows(.inputRules), defaults != nil, rules.values.contains(where: \.enabled) else {
            return
        }
        observing = true
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        if rules.values.contains(where: { $0.enabled && $0.source.isEmpty }) {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(sourceChanged),
                name: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)
        }
    }
    func desired(_ id: String) -> String? {
        guard app.modules.allows(.inputRules), let rule = rules[id], rule.enabled else { return nil }
        return rule.selected
    }
    func remember(_ source: String, for id: String) {
        guard app.modules.allows(.inputRules), var rule = rules[id], rule.enabled, rule.source.isEmpty,
            !source.isEmpty, rule.last != source
        else { return }
        rule.last = source
        rules[id] = rule
        persist()
    }
    @objc private func activated() {
        pending?.cancel()
        pending = nil
        activeApp = nil
        guard observing, let appID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            rules[appID]?.enabled == true, !app.deskGuard.active, !app.pet.capturing
        else { return }
        // Give macOS's own per-document selection a moment to settle. No retries in this app.
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(105))
            guard !Task.isCancelled, let self else { return }
            pending = nil
            guard observing, !app.deskGuard.active, !app.pet.capturing, !IsSecureEventInputEnabled(),
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier == appID,
                let current = KeyboardSources.current
            else { return }
            activeApp = appID
            guard let target = desired(appID) else {
                remember(current, for: appID)
                return
            }
            if current != target {
                message = KeyboardSources.select(target) ? "" : "输入法暂不可用，请检查「系统设置 → 键盘 → 输入法」。"
            }
        }
    }
    @objc private func sourceChanged() {
        guard observing, let id = activeApp, !app.deskGuard.active, !app.pet.capturing,
            !IsSecureEventInputEnabled(),
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id, let source = KeyboardSources.current
        else { return }
        remember(source, for: id)
    }
    func show() {
        app.workbench.windows.present("inputRules", "自动切换输入法", 530, 417) { InputRulesView(model: self) }
    }
}

private struct InputRulesView: View {
    @ObservedObject var model: InputRules
    @ShotState private var sources = KeyboardSources.choices
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeskTitle("自动切换输入法", "keyboard", "只在切换到指定应用时生效。手动切换后不会来回纠正。")
            HStack {
                AppPicker { id, name in
                    if model.rules[id] == nil {
                        model.put(id, .init(name: name, source: "", last: KeyboardSources.current))
                    }
                }.disabled(model.rules.count >= 64)
                Spacer()
                Button("刷新输入法") { sources = KeyboardSources.choices }
            }
            if model.rules.isEmpty {
                ContentUnavailableView(
                    "先选一个常用应用", systemImage: "character.cursor.ibeam",
                    description: Text("例如终端用 ABC，聊天应用用简体拼音。"))
            } else {
                ScrollView {
                    VStack {
                        ForEach(model.rules.keys.sorted(), id: \.self) { id in
                            if let rule = model.rules[id] { row(id, rule) }
                        }
                    }
                }
            }
            Text(model.message.isEmpty ? "只记应用和输入法，不读取输入内容。使用「记住上次」时，手动切换一次即可记忆。" : model.message)
                .font(.caption).foregroundStyle(Color.lpMuted)
        }.padding(18)
    }
    private func row(_ id: String, _ rule: InputRules.Rule) -> some View {
        HStack {
            Toggle(
                rule.name,
                isOn: Binding(
                    get: { rule.enabled },
                    set: { value in
                        var updated = rule
                        updated.enabled = value
                        model.put(id, updated)
                    })
            ).lineLimit(1).help(id)
            Spacer()
            Picker(
                "输入法",
                selection: Binding(
                    get: { rule.source },
                    set: { value in
                        var updated = rule
                        updated.source = value
                        model.put(id, updated)
                    })
            ) {
                Text("记住上次").tag("")
                ForEach(sources) { source in Text(source.label).tag(source.id) }
                if !rule.source.isEmpty, !sources.contains(where: { $0.id == rule.source }) {
                    Text("已移除的输入法").tag(rule.source)
                }
            }.labelsHidden().frame(width: 175).disabled(!rule.enabled)
            Button {
                model.put(id, nil)
            } label: {
                Image(systemName: "trash")
            }.buttonStyle(.borderless)
        }.sheetCard()
    }
}
