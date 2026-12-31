import AppKit
import BuddyCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class SetupExchange: ObservableObject, CompanionSession {
    unowned let work: Workbench
    private var app: AppDelegate { work.app }
    private var box: Toolbox { app.toolbox }
    @Published private(set) var loaded: SetupFile?
    @Published private(set) var source = ""
    @Published var selected: Set<SetupPart> = [.ring, .actions]
    @Published var message = ""
    var importing: Bool { loaded != nil }
    private(set) var initial = SetupFile()
    init(_ work: Workbench) { self.work = work }
    func show() {
        if !importing { initial = current() }
        work.windows.present(
            "shareSetup", "分享配置", 695, 585,
            onClose: { [weak self] in
                guard let self else { return }
                stop()
                work.plus.release(.shareSetup, self)
            }
        ) { SetupPanel(model: self) }
    }
    func stop() {
        loaded = nil
        source = ""
        initial = SetupFile()
        selected = []
        message = ""
    }
    func current() -> SetupFile {
        var setup = SetupFile()
        let policy = app.modules.policy
        let exportable = PartnerModule.allCases.filter { $0 != .shareSetup }
        setup.modules = Dictionary(uniqueKeysWithValues: exportable.map { ($0.id, !policy.disabled.contains($0)) })
        setup.ring = work.ring.layout
        setup.actions = SetupActions(app.pet.settings.single, app.pet.settings.double)
        setup.tiles = app.quickLayout.stored
        setup.keys = box.portableBindings
        setup.overrides = work.ring.overrides.rules.mapValues(\.tools).filter { !$0.value.isEmpty }
        return setup
    }
    var file: SetupFile { loaded ?? initial }
    var selection: SetupFile { file.keeping(selected) }
    func reset(_ note: String = "") {
        loaded = nil
        source = ""
        message = note
        selected = [.ring, .actions]
        initial = current()
    }
    func importSetup(_ data: Data, label: String = "外部配置") throws {
        let file = try SetupFile.read(data, tools: box.staticTools)
        source = label
        initial = current()
        loaded = file
        selected = []
        message = "先核对差异，再勾选想使用的部分。"
    }
    func example(_ sample: SetupExample) {
        do {
            try importSetup(sample.file.encoded(tools: box.staticTools), label: sample.rawValue)
            message = "示例只建议开启所需模块，保留其他开关。"
        } catch { message = error.localizedDescription }
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard attributes.isRegularFile == true, (attributes.fileSize ?? Int.max) <= SetupFile.limit else {
                throw SetupIssue.size
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: SetupFile.limit + 1) ?? Data()
            try importSetup(data)
        } catch { message = "导入失败。" + error.localizedDescription }
    }
    func export() {
        do {
            let chosen = selection
            guard chosen == current().keeping(selected) else {
                reset("本机配置有变，已刷新。请重新选择。")
                return
            }
            let data = try chosen.encoded(tools: box.staticTools)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "LifePartner-Setup.json"
            guard panel.runModal() == NSApplication.ModalResponse.OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
            message = "已保存所选配置。可把这个 JSON 文件交给另一台 Mac。"
        } catch { message = error.localizedDescription }
    }
    func apply(confirm: (NSAlert) -> Bool = { $0.runModal() == .alertSecondButtonReturn }) {
        guard importing else { return }
        guard initial == current() else {
            initial = current()
            message = "本机配置已变动，请再次核对差异。"
            return
        }
        if let error = app.modules.applySetup(selection, confirm: confirm) {
            message = error
            return
        }
        reset(work.defaults == nil ? "已在预览中应用。退出后本机设置不变。" : "已应用选中部分，可在模块管理和工具箱里继续调整。")
    }
    func problem() -> String? {
        if selected.isEmpty { return nil }
        do { try selection.validate(tools: box.staticTools) } catch { return error.localizedDescription }
        if importing { return box.conflict(selection.toolKeys) }
        return nil
    }
    private func name(_ id: String) -> String {
        let special = [
            "none": "无", "hello": "打招呼", "quick": "快捷记录", "stats": "查看统计", "tools": "工具箱", "mediaMute": "静音",
            "mediaPlay": "播放暂停",
        ]
        if let name = special[id] { return name }
        if id.hasPrefix("record."), let n = Int(id.dropFirst(7)), let kind = Kind(rawValue: n) { return kind.name }
        let raw = id.hasPrefix("tool.") ? String(id.dropFirst(5)) : id
        return box.items.first { $0.id == raw }?.title ?? "本机专属动作"
    }
    struct Change {
        let part: SetupPart
        let title: String
        let old: String?
        let value: String
        var different: Bool { old != nil && old != value }
    }
    func summary() -> [Change] {
        var rows = [Change]()
        let f = file
        let b = initial
        func line(_ part: SetupPart, _ label: String, _ old: String, _ value: String) {
            rows.append(Change(part: part, title: label, old: importing ? old : nil, value: value))
        }
        if let data = f.modules {
            let pre = app.modules.policy
            let next = f.policy(on: pre)
            func state(_ module: PartnerModule, _ policy: ModulePolicy) -> String {
                if policy.disabled.contains(module) { return "停用" }
                return policy.requiredBy(module).map { "等待" + $0.title } ?? "开启"
            }
            for m in PartnerModule.allCases where data[m.id] != nil || pre.allows(m) != next.allows(m) {
                line(.modules, m.title, state(m, pre), state(m, next))
            }
        }
        if let ring = f.ring, let original = b.ring {
            for i in ring.slots.indices { line(.ring, "位置 \(i+1)", name(original.slots[i]), name(ring.slots[i])) }
            func gesture(_ v: RingLayout) -> String {
                let fields = [v.hold ? "召唤键" : nil, v.petHold ? "桌宠" : nil].compactMap { $0 }
                return (fields.isEmpty ? "均关闭" : fields.joined(separator: "、")) + " · \(v.delay) ms"
            }
            line(.ring, "长按", gesture(original), gesture(ring))
        }
        if let actions = f.actions, let original = b.actions {
            line(.actions, "单击", name(original.single), name(actions.single))
            line(.actions, "双击", name(original.double), name(actions.double))
        }
        if let tiles = f.tiles {
            let other = b.tiles ?? []
            for index in 0..<max(other.count, tiles.count) {
                line(
                    .tiles, "第 \(index+1) 张", other.indices.contains(index) ? name(other[index]) : "无",
                    tiles.indices.contains(index) ? name(tiles[index]) : "移除")
            }
            if other.isEmpty && tiles.isEmpty { line(.tiles, "卡片", "无", "无") }
        }
        if let keys = f.keys {
            let portable = f.toolKeys
            for id in keys.keys.sorted() {
                line(.keys, name(id), box.savedBinding(id)?.title ?? "未设置", portable[id]?.title ?? "—")
            }
        }
        if let edits = f.overrides {
            for bundle in edits.keys.sorted() {
                let before = b.overrides?[bundle] ?? [:]
                let after = edits[bundle] ?? [:]
                for index in Set(before.keys).union(after.keys).sorted() {
                    line(
                        .overrides, bundle + " · \(index+1)", before[index].map(name) ?? "沿用",
                        after[index].map(name) ?? "沿用")
                }
            }
        }
        return rows
    }
    var caution: String {
        if selected.contains(.overrides) { return "应用轮盘会包含应用标识。导入替换同一应用的规则，其余应用保留。" }
        if selected.contains(.keys) { return "按键按美式字母和数字位置处理。跳过守护解除键、个人组合和保留组合键。未列出的键不变。" }
        if selected.contains(.modules) { return "模块开关会沿用本机授权和已有自动设置。通过停用模块结束的临时任务无法恢复。" }
        if selected.contains(.tiles) { return "快记卡片会完整替换，包含生活项目的名称与排序，不含记录。" }
        return "只交换勾选的配置，不含账本、个人组合、设备配对或系统权限。"
    }
}
