import AppKit
import BuddyCore
import SwiftUI

@MainActor final class ModuleManager: ObservableObject {
    private static let key = FirstLaunch.modulesKey
    unowned let app: AppDelegate
    private let defaults: UserDefaults?
    @Published private(set) var policy: ModulePolicy
    @Published var area: ModuleArea?
    @Published var newOnly = false
    @Published var filter = ""
    @Published var activeOnly = false
    @Published var message = ""
    private var handlers: [PartnerModule: (Bool) -> Void] = [:]
    private var readings: [PartnerModule: () -> String?] = [:]
    private var work: Workbench { app.workbench }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        var saved = ModulePolicy(stored: defaults?.stringArray(forKey: Self.key) ?? [])
        // Never opt an existing user into new input gestures or power management on upgrade.
        if defaults?.bool(forKey: "modules.configured31") != true {
            for m in [PartnerModule.volume, .mouseWheel, .awake] { saved.set(m, enabled: false) }
            defaults?.set(saved.stored, forKey: Self.key)
            defaults?.set(true, forKey: "modules.configured31")
        }
        if let defaults, !defaults.bool(forKey: "modules.configured50") {
            for feature in PartnerModule.additions { saved.set(feature, enabled: false) }
            defaults.set(saved.stored, forKey: Self.key)
            defaults.set(true, forKey: "modules.configured50")
        }
        policy = saved
    }
    func allows(_ module: PartnerModule) -> Bool { policy.allows(module) }
    func permits(_ key: String) -> Bool { policy.allows(tool: key) }
    func matches(activeOnly: Set<PartnerModule>? = nil) -> Set<PartnerModule> {
        let key = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = Set(PartnerModule.allCases)
        let available = newOnly ? Set(PartnerModule.additions).intersection(activeOnly ?? all) : activeOnly ?? all
        if key.isEmpty {
            if newOnly { return available }
            return area.map { available.intersection($0.modules) } ?? available
        }
        var hit = all.filter {
            $0.title.localizedCaseInsensitiveContains(key) || $0.detail.localizedCaseInsensitiveContains(key)
        }
        for section in ModuleArea.allCases where section.rawValue.localizedCaseInsensitiveContains(key) {
            hit.formUnion(section.modules)
        }
        for tool in app.toolbox.items {
            if let owner = PartnerModule.owner(of: tool.id),
                [tool.title, tool.id, tool.help].contains(where: { $0.localizedCaseInsensitiveContains(key) })
            {
                hit.insert(owner)
            }
        }
        // Keep related switches together so that a filtered child is never a dead end.
        var family = hit.union(hit.compactMap(\.parent)).union(
            all.filter { child in child.parent.map { hit.contains($0) } ?? false })
        if family.contains(.dropWheel) { family.formUnion([.wheel, .pet, .pocket]) }
        return family.intersection(available)
    }
    func register(
        _ module: PartnerModule, state: @escaping () -> String? = { nil }, change: @escaping (Bool) -> Void
    ) {
        handlers[module] = change
        readings[module] = state
        change(allows(module))
    }
    func show(_ id: String? = nil) {
        guard !app.deskGuard.active else { return }
        app.popover?.performClose(nil)
        activeOnly = false
        newOnly = false
        area = nil
        let owner =
            id == "rememberClip" && !allows(.clipboard)
            ? PartnerModule.clipboard : id.flatMap(PartnerModule.owner(of:))
        filter = owner?.title ?? ""
        message = owner.map { "「" + $0.title + "」已停用，可以在这里重新开启。" } ?? ""
        work.windows.present("modules", "Life Partner · 模块管理", 770, 614) { ModulePanel(manager: self) }
    }
    func showNew() {
        show()
        newOnly = true
    }
    func dependencies(_ m: PartnerModule) {
        var next = policy
        var names = [String]()
        next.set(m, enabled: true)
        while let parent = next.requiredBy(m) {
            var root = parent
            while let ancestor = next.requiredBy(root) { root = ancestor }
            next.set(root, enabled: true)
            names.append(root.title)
        }
        guard canChange else { return }
        let dialog = NSAlert()
        dialog.messageText = "一起启用「" + m.title + "」和所需模块？"
        dialog.informativeText = names.joined(separator: "、") + "。保留已有设置。"
        dialog.addButton(withTitle: "取消")
        dialog.addButton(withTitle: "启用")
        if dialog.runModal() == .alertSecondButtonReturn, canChange { change(to: next) }
    }
    func connect() {
        app.toolbox.disabled = { [weak self] in self?.show($0) }
        register(.volume, change: { [weak self] _ in self?.app.pet.configureVolume() })
        register(
            .attachment,
            state: { [weak self] in
                guard let count = self?.app.capture.attachments.count, count > 0 else { return nil }
                return "\(count) 个临时文件"
            }, change: { [weak self] enabled in self?.app.capture.attachmentEnabled = enabled })
        app.capture.allowed = { [weak self] in self?.allows(.screenshots) == true }
        app.capture.live.allowed = { [weak self] tool in
            self?.allows(tool == .subtitle ? .subtitles : tool == .sharing ? .phone : .live) == true
        }
        app.clipboard.moduleEnabled = allows(.clipboard)
        app.language.moduleEnabled = allows(.language)
        app.reminders.moduleEnabled = allows(.reminders)
        app.smokingGoal.moduleEnabled = allows(.reminders)
        if !allows(.receipt) { work.activity.stop() }
    }
    private func warning(_ module: PartnerModule) -> String? {
        let captures = app.capture.live
        if module.introduced != nil, let state = work.plus[module]?.activity {
            switch module {
            case .growth: return nil
            case .carryOver: return state + "。行李副本会保留到下次检查，仍需取回请稍后重新启用。"
            case .timePrice, .contextAlerts: return state + "。将停止识别和提醒，保留已设置的项目。"
            default: return state + "。关闭将停止当前任务，未保存的内容会丢失。"
            }
        }
        switch module {
        case .clipboard where !app.clipboard.items.isEmpty || work.queue.collect:
            return "关闭后会清空本次运行中的剪贴板历史和粘贴队列，系统剪贴板保留。"
        case .queue where !work.queue.items.isEmpty || work.queue.collect: return "自动入队会停止，粘贴队列会清空。剪贴板历史保留。"
        case .duty where !work.duty.board.items.isEmpty || work.duty.running:
            return "停止接收，清空本次任务列表。外部任务会继续，已接入的配置保留。"
        case .downloads where work.downloads.running || !work.downloads.arrivals.isEmpty:
            return "停止接收文件并清空本次列表，原文件保留。"
        case .subtitles
        where captures.extras.contains(where: { $0 is SubtitleSession }) || !work.replay.tape.rows.isEmpty:
            return "字幕任务会停止，「刚才那句」的临时字幕会清空。"
        case .replay where !work.replay.tape.rows.isEmpty: return "本次字幕回看记录会清空，已保存的单词和记忆保留。"
        case .games where work.arcade.run != nil: return "会结束当前游戏，已保存的最佳成绩和每日猜词进度保留。"
        case .screenshots where !app.capture.editors.isEmpty || !app.capture.attachments.idle:
            return "未保存的截图、标注、贴图和临时附件将清除。请先完成上传或保存。"
        case .attachment where !app.capture.attachments.idle:
            return "拖出的临时附件将立即清除，请等正在进行的上传完成后再停用。"
        case .quickLog where !work.quickLog.sentence.isEmpty || !work.quickLog.voice.idle:
            return "未保存的补记草稿将丢弃，正在进行的听写会停止。已保存的生活记录保留。"
        case .countdown where work.countdown.running: return "正在进行的定时动作将取消。"
        case .routines where work.countdown.running:
            return work.routines.hasHidden ? "计时将取消，组合收起的窗口将重新显示。" : "计时将取消，已保存的组合保留。"
        case .pocket where !work.bag.items.isEmpty || !work.pins.pins.isEmpty:
            return "临时背包和蛇尾书签会清空。原文件、便签与稍后阅读链接保留。"
        case .live
        where !captures.sessions.isEmpty
            || captures.extras.contains(where: { !($0 is SubtitleSession) && !($0 is PhoneRegion) }):
            return "监测、动态贴图、录制和长截图将结束。未保存的录制与拼接内容会丢失。"
        case .phone where work.phone.running: return "将断开已配对的手机，并清空待传输的内容。"
        case .routines where work.routines.hasHidden: return "组合收起的窗口会重新显示，剪贴板暂停状态会解除。"
        default: break
        }
        if work.windows.panels.keys.contains(where: { PartnerModule.owner(of: $0) == module }) {
            return "这个模块的窗口将关闭，未保存的内容会丢失。已保存的设置和数据保留。"
        }
        return nil
    }
    private func losses(for next: ModulePolicy) -> [String] {
        let shutting = PartnerModule.allCases.filter { policy.allows($0) && !next.allows($0) }
        return shutting.compactMap { m in warning(m).map { m.title + " · " + $0 } }
    }

    func request(_ module: PartnerModule, enabled: Bool) {
        var next = policy
        next.set(module, enabled: enabled)
        let details = losses(for: next)
        if !details.isEmpty {
            let alert = NSAlert()
            alert.messageText = "停用「\(module.title)」？"
            alert.informativeText = details.joined(separator: "\n")
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "停用")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        set(module, enabled: enabled)
    }

    @discardableResult
    func use(
        _ preset: WorkspacePreset, replaceTiles: Bool, firstRun: Bool = false,
        confirm: (NSAlert) -> Bool = { $0.runModal() == .alertSecondButtonReturn }
    ) -> Bool {
        guard canChange, app.quick?.editing != true, app.window?.attachedSheet == nil else {
            message = "请先完成当前编辑、守护或框选。"
            return false
        }
        let next = preset.policy
        let disabled = PartnerModule.allCases.filter { policy.allows($0) && !next.allows($0) }
        let enabled = PartnerModule.allCases.filter { !policy.allows($0) && next.allows($0) }
        let losses = losses(for: next)
        if (!firstRun && (next != policy || replaceTiles)) || !losses.isEmpty || enabled.contains(.mouseWheel) {
            let alert = NSAlert()
            alert.messageText = "应用「\(preset.title)」预设？"
            var notes = ["将开启 \(enabled.count) 个模块，停用 \(disabled.count) 个。保留角色、快捷键和历史记录。"]
            if !enabled.isEmpty { notes.append("重新开启的模块会沿用原来的自动设置。") }
            if enabled.contains(.mouseWheel) {
                notes.append("全功能包含鼠标侧键、桌宠滚轮调音量和任务防休眠。侧键仅在已授权时监听。")
            }
            if replaceTiles && !firstRun { notes.append("当前快记卡片及顺序会替换成预设布局。") }
            notes += losses
            alert.informativeText = notes.joined(separator: "\n\n")
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "应用预设")
            guard confirm(alert) else { return false }
        }
        guard canChange else { return false }
        change(to: next)
        if replaceTiles {
            app.popover?.performClose(nil)
            app.saveQuickLayout(QuickLayout(toolIDs: app.toolbox.items.map(\.id), stored: preset.tiles.map(\.id)))
        }
        message = "已应用「\(preset.title)」。仍可单独调整每个开关。"
        return true
    }

    private var canChange: Bool {
        !app.deskGuard.active && !app.pet.capturing && NSApp.modalWindow == nil
    }

    func set(_ module: PartnerModule, enabled: Bool) {
        guard canChange else {
            message = "请先结束离席守护、框选或弹出的对话框。"
            return
        }
        var next = policy
        next.set(module, enabled: enabled)
        guard next != policy else { return }
        change(to: next)
        message = module.title + (enabled ? "已开启" : "已停用，设置已保留")
    }

    /// Publish a single new policy. Stop children before their parent, resume parents first.
    private func change(to next: ModulePolicy) {
        guard next != policy else { return }
        let previous = policy
        work.ring.cancel()
        policy = next
        defaults?.set(policy.stored, forKey: Self.key)
        let stopping = PartnerModule.allCases.reversed().filter { previous.allows($0) && !next.allows($0) }
        let starting = PartnerModule.allCases.filter { !previous.allows($0) && next.allows($0) }
        for m in stopping + starting {
            let on = next.allows(m)
            handlers[m]?(on)
            if !on {
                for id in Array(work.windows.panels.keys) where PartnerModule.owner(of: id) == m {
                    work.windows.close(id)
                }
            }
            switch m {
            case .quickLog: app.dashboard?.history.sentence.isHidden = !on
            case .clipboard: app.clipboard.moduleEnabled = on
            case .pet:
                if on {
                    work.rest.connect()
                } else {
                    work.rest.wake()
                    work.rest.stop()
                }
                app.pet.apply(app.pet.settings)
            case .pocket:
                if !on {
                    work.pins.stop()
                    work.pins.pins.removeAll()
                    work.bag.clearTemporary()
                }
                app.pet.view?.bagCount = on ? work.bag.items.count : 0
                if on {
                    app.pet.view?.registerForDraggedTypes(Backpack.types)
                } else {
                    app.pet.view?.unregisterDraggedTypes()
                }
            case .phone: if !on { work.phone.stop("手机模块已停用") }
            case .language:
                app.language.moduleEnabled = on
                if !on {
                    for editor in app.capture.editors where editor.result?.action == .translate {
                        editor.endAnalysis()
                    }
                    for case let session as SubtitleSession in app.capture.live.extras { session.word = "" }
                    work.arcade.run?.unloadWords()
                }
            case .gestures:
                if !on {
                    app.handRemote.stop()
                    app.handRemote.panel?.window?.close()
                }
            case .screenshots: if !on { for editor in app.capture.editors { editor.close() } }
            case .live:
                if !on {
                    for session in app.capture.live.sessions { session.stop() }
                    for extra in app.capture.live.extras
                    where !(extra is SubtitleSession) && !(extra is PhoneRegion) { extra.stop() }
                }
            case .subtitles:
                if !on { for case let subtitle as SubtitleSession in app.capture.live.extras { subtitle.stop() } }
            case .reminders:
                app.reminders.moduleEnabled = on
                app.smokingGoal.moduleEnabled = on
            case .routines: if !on && work.routines.hasHidden { work.routines.restore() }
            case .receipt:
                if on {
                    work.activity.start()
                    work.activity.petEnabled = app.pet.panel != nil && !app.pet.temporarilyHidden
                    for s in app.capture.live.sessions where s.settings != nil && !s.paused {
                        work.activity.updateWait(s.id, running: true)
                    }
                } else {
                    work.activity.stop()
                }
            default: break
            }
        }
        app.popover?.performClose(nil)
        work.countdown.revalidate()
        work.phone.refreshModules()
        if !allows(.screenshots), let episode = work.plus[.episode] as? EpisodeStop, episode.mode == .browser {
            episode.suspend()
        }
        app.toolbox.syncModules()
    }
    func running(_ m: PartnerModule) -> String? {
        guard allows(m) else { return nil }
        if let description = readings[m]?() { return description }
        switch m {
        case .macStatus where app.quick?.statusButton?.sampling == true: return "查看中"
        case .pet where app.pet.panel != nil: return work.rest.sleeping ? "睡眠中" : "已载入"
        case .clipboard where app.clipboard.monitoring: return "记录中 · \(app.clipboard.items.count) 条"
        case .gestures where app.handRemote.mode != nil: return "摄像头开启"
        case .phone where work.phone.running: return work.phone.active ? "已连接" : "等待配对"
        case .language where app.language.observingSelection: return "划词监听中"
        case .language where app.language.book != nil || app.language.translation != nil: return "使用中"
        case .receipt: return "本机统计"
        case .reminders where app.reminders.due != nil || app.smokingGoal.notify: return "提醒已设"
        case .screenshots where !app.capture.editors.isEmpty: return "\(app.capture.editors.count) 张"
        case .subtitles where app.capture.live.extras.contains(where: { $0 is SubtitleSession }): return "字幕任务"
        case .live:
            let count =
                app.capture.live.sessions.count
                + app.capture.live.extras.filter { !($0 is SubtitleSession) && !($0 is PhoneRegion) }.count
            if count > 0 { return "\(count) 项任务" }
        case .pocket where !work.bag.items.isEmpty: return "背包 · \(work.bag.items.count) 项"
        default: break
        }
        return work.windows.panels.keys.contains { PartnerModule.owner(of: $0) == m } ? "使用中" : nil
    }
    static func memoryMiB() -> Double? {
        var info = task_vm_info_data_t()
        var length = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(length)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &length)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
    }
}

private struct ModulePanel: View {
    @ObservedObject var manager: ModuleManager
    @ShotState private var help: PartnerModule?
    private var current: String { WorkspacePreset.matching(manager.policy)?.title ?? "自定义" }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 3)) { _ in
            let active =
                manager.activeOnly ? Set(PartnerModule.allCases.filter { manager.running($0) != nil }) : nil
            content(visible: manager.matches(activeOnly: active))
        }.sheet(item: $help) { UsageTip($0) }
    }
    private func content(visible: Set<PartnerModule>) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                Image(nsImage: QingBrand.portrait).resizable().scaledToFit().frame(width: 52, height: 47)
                VStack(alignment: .leading, spacing: 4) {
                    Text("模块管理").font(.system(size: 20, weight: .bold))
                    Text(
                        "\(current)  ·  已开启 \(PartnerModule.allCases.filter { manager.allows($0) }.count) / \(PartnerModule.allCases.count)"
                    )
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.lpMuted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(ModuleManager.memoryMiB().map { String(format: "%.1f MiB", $0) } ?? "—")
                        .font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("主进程内存").font(.caption).foregroundStyle(Color.lpMuted)
                }
                Button("切换预设…") { manager.app.showWelcome() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            HStack(alignment: .top, spacing: 15) {
                VStack(alignment: .leading, spacing: 4) {
                    category(nil)
                    category(nil, recent: true)
                    ForEach(ModuleArea.allCases) { category($0) }
                    Spacer(minLength: 8)
                    Button {
                        manager.app.showWelcome(practice: true)
                    } label: {
                        Label("操作练习", systemImage: "play.circle")
                    }.buttonStyle(.plain).foregroundStyle(Color.lpGreen).padding(.leading, 10)
                }.frame(width: 160).padding(.vertical, 6)
                Divider()
                VStack(spacing: 8) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.lpMuted)
                        TextField(manager.newOnly ? "搜索 14 项新功能" : "搜索全部模块和工具", text: $manager.filter)
                            .textFieldStyle(.plain)
                        if !manager.filter.isEmpty {
                            Button {
                                manager.filter = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.plain).help("清除搜索")
                        }
                        Toggle("仅看使用中", isOn: $manager.activeOnly).toggleStyle(.checkbox)
                    }.sheetCard(10)
                    moduleList(visible)
                }
            }
            Text(manager.message.isEmpty ? guidance : manager.message)
                .font(.caption).foregroundStyle(Color.lpMuted).lineLimit(2).fixedSize(
                    horizontal: false, vertical: true)
        }.padding(19)
    }
    private var guidance: String {
        manager.newOnly ? "开启后，点「打开」开始使用。相机、播放器和局域网均需另行启动。" : "停用会释放对应窗口和快捷键，保留设置。本页每 3 秒刷新主进程内存和模块状态。"
    }
    private func category(_ section: ModuleArea?, recent: Bool = false) -> some View {
        let chosen = manager.newOnly == recent && manager.area == section && (manager.filter.isEmpty || recent)
        let modules = recent ? PartnerModule.additions : section?.modules ?? PartnerModule.allCases
        return Button {
            manager.filter = ""
            manager.area = section
            manager.newOnly = recent
            manager.message = ""
        } label: {
            HStack(spacing: 8) {
                Image(systemName: recent ? "sparkles" : section?.symbol ?? "square.grid.2x2").frame(width: 17)
                Text(recent ? "5.0 新功能" : section?.rawValue ?? "全部模块").fontWeight(chosen ? .semibold : .regular)
                Spacer(minLength: 1)
                Text("\(modules.count)").font(.caption.monospacedDigit())
            }.padding(.horizontal, 10).frame(height: 36)
                .foregroundStyle(chosen ? Color.lpGreen : Color.lpInk)
                .background(chosen ? Color.lpMint : .clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
    private struct Section: Identifiable {
        let id: String
        let modules: [PartnerModule]
    }
    private static let regular = ModuleArea.allCases.map { Section(id: $0.rawValue, modules: $0.modules) }
    private static let recent = [
        ("4.1", "截图、识别与价格"), ("4.2", "等待与播放控制"),
        ("4.3", "记忆、提醒与暂存"), ("5.0", "桌宠互动与分享"),
    ].map { version, label in
        Section(
            id: version + "  ·  " + label, modules: PartnerModule.additions.filter { $0.introduced == version })
    }
    private func moduleList(_ visible: Set<PartnerModule>) -> some View {
        ScrollView {
            // A lazy stack recreated while moving between presets can briefly present
            // an empty page. Only the large full catalog needs lazy construction.
            Group {
                if visible.count <= PartnerModule.additions.count {
                    VStack(alignment: .leading, spacing: 6) { sections(visible) }
                } else {
                    LazyVStack(alignment: .leading, spacing: 6) { sections(visible) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 1).padding(.bottom, 5)
        }.id(
            (manager.newOnly ? "recent" : manager.area?.id ?? "") + manager.filter
                + (manager.activeOnly ? "active" : "all"))
    }
    @ViewBuilder private func sections(_ visible: Set<PartnerModule>) -> some View {
        ForEach(manager.newOnly ? Self.recent : Self.regular) { group in
            let rows = group.modules.filter { visible.contains($0) }
            if !rows.isEmpty {
                Text(group.id).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.lpMuted).padding(.top, 6).padding(.bottom, 2)
                ForEach(rows) { m in row(m) }
            }
        }
        if visible.isEmpty {
            Text(manager.activeOnly ? "没有正在使用的匹配项" : "没有匹配的模块").foregroundStyle(Color.lpMuted).padding()
        }
    }
    private func settings(_ m: PartnerModule) -> String? {
        if m.introduced != nil { return m.rawValue }
        return switch m {
        case .wheel, .dropWheel, .appWheel, .mouseWheel: "wheelSettings"
        case .duty, .awake: "duty"
        case .windowMagic: "magicSettings"
        case .quota, .fileUse: m.rawValue
        case .reading: "readingSettings"
        case .dictation: "quickLog"
        case .audio, .downloads, .queue, .earnings, .desk, .adaptive, .games, .replay, .memory,
            .routines, .inputRules, .drawer, .player, .quickLog, .countdown:
            m.rawValue
        case .pet: "rest"
        case .interruption: "interruptions"
        default: nil
        }
    }
    private func row(_ m: PartnerModule) -> some View {
        let blockedBy = manager.policy.requiredBy(m)
        let parentOff = blockedBy != nil
        let selection = Binding(
            get: { !manager.policy.disabled.contains(m) }, set: { manager.request(m, enabled: $0) })
        let active = manager.running(m)
        return HStack(spacing: 10) {
            if m.parent != nil && !manager.newOnly {
                Image(systemName: "arrow.turn.down.right").foregroundStyle(Color.lpMuted).padding(.leading, 14)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(m.title).fontWeight(.semibold)
                    if m.introduced != nil {
                        Button {
                            help = m
                        } label: {
                            Image(systemName: "questionmark.circle")
                        }
                        .buttonStyle(.plain).foregroundStyle(Color.lpGreen)
                        .help("查看用法").accessibilityLabel("查看" + m.title + "用法")
                    }
                }
                Text(m.detail).font(.system(size: 11.5)).foregroundStyle(Color.lpMuted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 1)
            if parentOff && m.introduced != nil {
                Button("一起开启") { manager.dependencies(m) }.buttonStyle(.borderless)
            } else if m == .volume, !parentOff {
                Button("设置") { manager.app.workbench.ring.showVolumeSettings() }.buttonStyle(.borderless)
            } else if let id = settings(m), manager.app.toolbox.allowed(id) {
                Button("打开") {
                    if m == .mouseWheel || m == .dropWheel {
                        manager.app.workbench.ring.showSettings(gestures: true)
                    } else {
                        manager.app.toolbox.run(id)
                    }
                }.buttonStyle(.borderless)
            }
            Text(parentOff ? "需开启" + (blockedBy?.title ?? "") : active ?? (manager.allows(m) ? "按需" : "已停用"))
                .font(.caption).foregroundStyle(active == nil ? Color.lpMuted : Color.lpGreen).lineLimit(2)
            Toggle(m.title, isOn: selection).labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(
                parentOff)
        }.sheetCard(10)
    }
}

extension ModuleManager {
    func setupWarnings(_ next: ModulePolicy) -> [String] {
        var lines = losses(for: next)
        let enabled = PartnerModule.allCases.filter { !policy.allows($0) && next.allows($0) }
        if !enabled.isEmpty {
            lines.insert("重新启用会沿用本机已有的授权和自动设置。", at: 0)
            let background: Set<PartnerModule> = [
                .mouseWheel, .clipboard, .language, .downloads, .duty, .audio, .inputRules, .awake, .quota,
                .receipt, .contextAlerts, .reminders, .timePrice,
            ]
            let list = enabled.filter(background.contains).map(\.title)
            if !list.isEmpty { lines.insert("可能恢复后台任务的模块有" + list.joined(separator: "、") + "。", at: 1) }
        }
        return lines
    }
    func applySetup(_ data: SetupFile, confirm: (NSAlert) -> Bool) -> String? {
        var available: Bool {
            canChange && allows(.shareSetup) && app.quick?.editing != true && app.window?.attachedSheet == nil
        }
        guard available else { return "请先结束守护、框选或正在进行的编辑。" }
        let box = app.toolbox!
        do { try data.validate(tools: box.staticTools) } catch { return error.localizedDescription }
        let before = policy
        let next = data.policy(on: before)
        let keys = data.toolKeys
        if let conflict = box.conflict(keys) { return conflict }
        var rules = work.ring.overrides
        for (bundle, tools) in data.overrides ?? [:] {
            var entry = RingOverrides.Rule(name: rules.rules[bundle]?.name ?? bundle)
            entry.tools = tools
            rules.rules[bundle] = entry
        }
        guard rules.valid else { return "应用轮盘合并后超过 64 个。请选择更少的规则。" }
        let warnings = setupWarnings(next)
        let turningOn = PartnerModule.allCases.filter { !policy.allows($0) && next.allows($0) }
        let turningOff = PartnerModule.allCases.filter { policy.allows($0) && !next.allows($0) }
        let alert = NSAlert()
        alert.messageText = "应用选中的设置？"
        var lines = [SetupPart.allCases.filter(data.parts.contains).map(\.rawValue).joined(separator: "、")]
        if !turningOn.isEmpty { lines.append("开启 " + turningOn.map(\.title).joined(separator: "、")) }
        if !turningOff.isEmpty { lines.append("停用 " + turningOff.map(\.title).joined(separator: "、")) }
        if data.keys != nil { lines.append("未列出的快捷键和守护解除键保持原样。") }
        alert.informativeText = (lines + warnings).joined(separator: "\n\n")
        if alert.informativeText.count > 365 {
            let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 386, height: 238))
            text.string = alert.informativeText
            text.isEditable = false
            text.drawsBackground = false
            text.font = NSFont.systemFont(ofSize: 13)
            text.textColor = .labelColor
            text.isVerticallyResizable = true
            text.textContainer?.widthTracksTextView = true
            let scroll = NSScrollView(frame: text.bounds)
            scroll.documentView = text
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            alert.accessoryView = scroll
            alert.informativeText = "请先核对这些变更，特别是将结束的临时任务。"
        }
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "确认应用")
        guard confirm(alert) else { return "已取消，本机设置未变。" }
        guard available, policy == before, warnings == setupWarnings(next) else { return "当前状态有变，请重新核对。" }
        if let error = box.stageBindings(keys, for: next) { return error }
        work.ring.cancel()
        change(to: next)
        if let layout = data.ring { work.ring.update(layout) }
        if data.overrides != nil { work.ring.modify { $0.rules = rules.rules } }
        if let actions = data.actions {
            var pet = app.pet.settings
            pet.single = actions.single
            pet.double = actions.double
            app.pet.apply(pet)
            app.pet.updateHint()
        }
        if let tiles = data.tiles {
            app.popover?.performClose(nil)
            app.saveQuickLayout(QuickLayout(toolIDs: box.items.map(\.id), stored: tiles))
        }
        if before == next && !keys.isEmpty { box.changed() }
        return nil
    }
}

extension SetupFile {
    var toolKeys: [String: ToolKey] {
        (keys ?? [:]).compactMapValues { key in
            guard let code = key.code else { return nil }
            return ToolKey(key.letter, code, modifiers: Int(key.modifiers))
        }
    }
}
