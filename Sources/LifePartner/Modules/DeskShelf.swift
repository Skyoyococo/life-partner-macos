import AppKit
import BuddyCore
import SwiftUI

@MainActor final class DeskShelf: ObservableObject {
    unowned let app: AppDelegate
    var work: Workbench { app.workbench }
    private let disk: LocalShelf<DeskPreset>
    let service = DeskWindows()
    private var job: Task<Void, Never>?
    private(set) var undo = [DeskSlot]()
    @Published private(set) var rows = [DeskPreset]()
    @Published var message = ""
    @Published private(set) var busy = false
    @Published var name = ""
    @Published var note = ""
    @Published var links = ""
    @Published var includeApps = true
    @Published var saveImages = false
    @Published var canUseAX = false
    @Published var error = false
    init(_ app: AppDelegate, root: URL?) {
        self.app = app
        disk = LocalShelf(root, "desk-v1.json")
    }
    func connect() {
        app.modules.register(
            .desk, state: { [weak self] in self?.busy == true ? "处理中" : nil },
            change: { [weak self] on in
                if !on { self?.stop() }
            })
    }
    private static func flip(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY, width: rect.width,
            height: rect.height)
    }
    static var screens: [DeskScreen] {
        NSScreen.screens.map { screen in
            let n = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue
            return DeskScreen(n ?? screen.localizedName, flip(screen.visibleFrame))
        }
    }
    private func locals() -> [String: (String, NSWindow)] {
        var list = [String: (String, NSWindow)]()
        for (key, panel) in work.windows.panels
        where !["desk", "modules", "phone", "saveDesk", "games"].contains(key) {
            let label =
                key.hasPrefix("caption.")
                ? "字幕" : app.toolbox.items.first(where: { $0.id == key })?.title ?? "工具面板"
            list[key] = (label, panel)
        }
        if let win = app.window { list["statistics"] = ("生活统计", win) }
        if let win = app.language.book { list["words"] = ("单词本", win) }
        if let win = app.language.translation { list["translation"] = ("划词翻译", win) }
        for editor in app.capture.editors {
            list["shot." + editor.deskToken.uuidString] = (editor.canvas.pinned ? "贴图" : "截图", editor)
        }
        for session in app.capture.live.sessions {
            if let win = session.panel { list["live." + session.id.uuidString] = ("动态贴图", win) }
        }
        return list.filter { $0.value.1.isVisible && !$0.value.1.isMiniaturized }
    }
    private func localSlots(screens: [DeskScreen]) -> [DeskSlot] {
        locals().compactMap { key, value in
            DeskSlot(label: value.0, tag: key, frame: Self.flip(value.1.frame), screens: screens)
        }
        .sorted { $0.tag < $1.tag }
    }
    private var pinsRoot: URL? {
        disk.url?.deletingLastPathComponent().appendingPathComponent("DeskPins", isDirectory: true)
    }
    private func pinURL(_ preset: UUID, _ key: String) -> URL? {
        guard key.hasPrefix("shot."), let token = UUID(uuidString: String(key.dropFirst(5))) else { return nil }
        return pinsRoot?.appendingPathComponent(preset.uuidString + "-" + token.uuidString + ".png")
    }
    private func archive(_ preset: inout DeskPreset) throws {
        guard pinsRoot != nil, saveImages, app.modules.allows(.screenshots) else { return }
        var budget = 16 * 1024 * 1024
        for (key, pair) in locals().sorted(by: { $0.key < $1.key }) where preset.pins.count < 4 {
            guard let shot = pair.1 as? ShotPanel, let url = pinURL(preset.id, key), shot.canvas.pinned,
                preset.slots.contains(where: { $0.tag == key })
            else { continue }
            let size = shot.canvas.image.size
            guard size.width * size.height <= 8_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
            try autoreleasepool {
                let data = try shot.canvas.png()
                guard data.count <= budget else { throw CocoaError(.fileWriteOutOfSpace) }
                budget -= data.count
                try LocalShelf<DeskPreset>.atomic(data, url)
                preset.pins.append(key)
            }
        }
    }
    func cancel() {
        job?.cancel()
        job = nil
        busy = false
    }
    func stop() {
        cancel()
        undo.removeAll()
        rows.removeAll()
        name = ""
        note = ""
        links = ""
        saveImages = false
        message = ""
        error = false
    }
    func show(saveNow: Bool = false) {
        guard app.modules.allows(.desk), !app.deskGuard.active else { return }
        if work.windows["desk"] == nil {
            do { rows = try disk.read() } catch {
                self.error = true
                message = "现场文件无法读取，已保留原文件。"
            }
            canUseAX = work.root != nil && AXIsProcessTrusted()
        }
        work.windows.present(
            "desk", "Life Partner · 工作现场", 642, 602, onClose: { [weak self] in self?.stop() },
            content: {
                DeskPanelView(shelf: self)
            })
        if saveNow && !busy && !error { save() }
    }
    func authorize() {
        guard work.root != nil else { return }
        canUseAX = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if !canUseAX { message = "请在系统设置的「隐私与安全性 → 辅助功能」中允许 Life Partner，然后再保存。" }
    }
    private func perform(_ action: @escaping @MainActor () async -> Void) {
        guard !busy, !error, !app.deskGuard.active, app.modules.allows(.desk) else { return }
        busy = true
        job = Task { [weak self] in
            if !Task.isCancelled { await action() }
            if !Task.isCancelled {
                self?.job = nil
                self?.busy = false
            }
        }
    }
    func save() {
        guard rows.count < DeskPreset.limit else {
            message = "最多保留 16 份，请先删除一份旧存档。"
            return
        }
        let list = links.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter
        { !$0.isEmpty }
        let urls = DeskPreset.web(list)
        guard list.count == urls.count else {
            message = "请每行填写一个不同的 http 或 https 链接，最多 8 个。"
            return
        }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let useApps = includeApps && work.root != nil && AXIsProcessTrusted()
        canUseAX = work.root != nil && AXIsProcessTrusted()
        let screens = Self.screens
        let local = localSlots(screens: screens)
        let apps = useApps ? DeskProcess.visible() : []
        perform { [weak self] in
            guard let self else { return }
            let other = apps.isEmpty ? [] : await service.collect(apps, screens: screens)
            guard !Task.isCancelled, !app.deskGuard.active else { return }
            guard !local.isEmpty || !other.isEmpty || !urls.isEmpty || !note.isEmpty else {
                message = "没有可保存的内容。打开便签、贴图，或允许辅助功能以记录其他应用的位置。"
                return
            }
            var item = DeskPreset(
                title.isEmpty ? "现场 " + Date().formatted(date: .abbreviated, time: .shortened) : title,
                slots: local + other, note: note, links: urls)
            do {
                try archive(&item)
                let next = [item] + rows
                try disk.write(next)
                rows = next
                work.memory.changed(.desk)
                name = ""
                note = ""
                links = ""
                saveImages = false
                message =
                    "已保存 \(item.slots.count) 个位置" + (item.pins.isEmpty ? "" : "、\(item.pins.count) 张贴图") + "。"
                    + (includeApps && !useApps ? "未授权辅助功能，已跳过其他应用。" : "")
            } catch {
                clean(item)
                message = "无法保存，请检查磁盘空间或取消保存贴图。每张最多 800 万像素，合计 16 MiB。"
            }
        }
    }
    private func clean(_ item: DeskPreset) {
        for token in item.pins {
            if let url = pinURL(item.id, token) { try? FileManager.default.removeItem(at: url) }
        }
    }
    func remove(_ item: DeskPreset) {
        guard !busy, !error else { return }
        let next = rows.filter { $0.id != item.id }
        do {
            try disk.write(next)
            rows = next
            clean(item)
            work.memory.changed(.desk)
            message = "存档已移除。"
        } catch { message = "无法更新存档。" }
    }
    func restore(_ item: DeskPreset, undoing: Bool = false) {
        let screens = Self.screens
        let others = item.slots.filter { !$0.own }
        let useApps = work.root != nil && AXIsProcessTrusted() && !others.isEmpty
        let apps = useApps ? DeskProcess.visible(only: Set(others.map(\.app))) : []
        perform { [weak self] in
            guard let self else { return }
            var report =
                apps.isEmpty ? DeskWindows.Report() : await service.restore(others, in: apps, screens: screens)
            guard !Task.isCancelled, !app.deskGuard.active else { return }
            var current = locals()
            let prior = localSlots(screens: screens)
            for slot in item.slots where slot.own {
                if !undoing && current[slot.tag] == nil {
                    if ["note", "bag", "pins"].contains(slot.tag), app.modules.allows(.pocket) {
                        if work.windows[slot.tag] == nil { app.toolbox.run(slot.tag) }
                        current = locals()
                    } else if item.pins.contains(slot.tag), app.modules.allows(.screenshots),
                        let path = pinURL(item.id, slot.tag), let png = try? Capture.readImage(path),
                        let token = UUID(uuidString: String(slot.tag.dropFirst(5)))
                    {
                        let n = app.capture.editors.count
                        app.capture.edit(png, pinned: true)
                        if app.capture.editors.count > n {
                            app.capture.editors.last?.deskToken = token
                            current = locals()
                        }
                    }
                }
                guard let window = current[slot.tag]?.1,
                    let rect = slot.frame(in: screens, minimum: window.minSize)
                else { continue }
                if let old = prior.first(where: { $0.tag == slot.tag }) { report.previous.append(old) }
                window.setFrame(Self.flip(rect), display: true)
                report.changed += 1
            }
            undo = undoing ? [] : report.previous
            message = (undoing ? "已还原" : "已调整") + " \(report.changed) 个位置。"
            if report.changed < item.slots.count {
                message += "其余 \(item.slots.count-report.changed) 个未打开、未授权或无法唯一匹配。"
            }
        }
    }
    func undoChanges() { restore(DeskPreset("", slots: undo), undoing: true) }
    func openApps(_ item: DeskPreset) {
        let ids = Set(item.slots.filter { !$0.own }.map(\.app)).filter {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        }
        guard !ids.isEmpty else {
            message = "应用均已运行。请先打开要恢复的文档，再点「恢复位置」。"
            return
        }
        let list = ids.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        guard !list.isEmpty else {
            message = "找不到相应应用。"
            return
        }
        let alert = NSAlert()
        alert.messageText = "打开缺少的应用？"
        alert.informativeText = list.map(\.lastPathComponent).joined(separator: "、") + "。打开文档后请再点「恢复位置」。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "打开")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        for url in list {
            NSWorkspace.shared.openApplication(
                at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
    }
}

private struct DeskPanelView: View {
    @ObservedObject var shelf: DeskShelf
    @ShotState private var selected: DeskPreset?
    @ShotState private var details = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("工作现场存档", "macwindow.on.rectangle", "把常用布局存下来。恢复时跳过全屏、最小化或无法区分的同名窗口。")
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("给现场起个名字，例如「写代码」", text: $shelf.name)
                    Button("保存当前现场") { shelf.save() }.buttonStyle(.borderedProminent)
                }
                HStack(spacing: 14) {
                    Toggle("包含其他应用", isOn: $shelf.includeApps)
                    if !shelf.canUseAX && shelf.includeApps {
                        Button("授权…") { shelf.authorize() }.buttonStyle(.borderless)
                    }
                    Toggle("另存贴图内容", isOn: $shelf.saveImages).disabled(!shelf.app.modules.allows(.screenshots))
                    Spacer()
                    Button(details ? "收起" : "备注和链接…") { details.toggle() }
                }.toggleStyle(.checkbox)
                if details {
                    TextField("下次要做的事", text: $shelf.note)
                    TextField("按行填入网址，最多 8 个", text: $shelf.links, axis: .vertical).lineLimit(2...4)
                }
                Text(
                    shelf.saveImages
                        ? "前 4 张已固定的贴图以 PNG 保存在本机。每张最多 800 万像素，共限 16 MiB。" : "只记下布局和应用，标题用于本机摘要匹配。不会自动重开网页、录屏或监测。"
                )
                .font(.caption).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
            }.sheetCard().disabled(shelf.busy || shelf.error)
            HStack {
                Text("我的现场 · \(shelf.rows.count) / \(DeskPreset.limit)").font(.headline)
                Spacer()
                if shelf.busy { ProgressView().controlSize(.small) }
                Button("撤销上次位置调整") { shelf.undoChanges() }.disabled(shelf.undo.isEmpty || shelf.busy)
            }
            if shelf.rows.isEmpty {
                ContentUnavailableView(
                    "还没有存档", systemImage: "rectangle.3.group", description: Text("打开常用工具、排好位置，再点击保存。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) { ForEach(shelf.rows) { row($0) } }
                }.disabled(shelf.busy)
            }
            Text(shelf.message.isEmpty ? "恢复只调整可见的已有窗口。便签、背包、书签和另存的贴图可自动重开。" : shelf.message)
                .font(.caption).foregroundStyle(Color.lpMuted).lineLimit(3)
        }.padding(17)
            .alert(
                "删除这份存档和其中的贴图副本？",
                isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
                presenting: selected
            ) { item in
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) { shelf.remove(item) }
            } message: {
                Text($0.title)
            }
    }
    private func row(_ item: DeskPreset) -> some View {
        let titles = Set(item.slots.map(\.label)).sorted().joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(item.title).font(.headline).lineLimit(1)
                Spacer()
                Text(item.date, style: .date).font(.caption).foregroundStyle(Color.lpMuted)
                Button("恢复位置") { shelf.restore(item) }.disabled(item.slots.isEmpty)
                Menu("更多") {
                    if item.slots.contains(where: { !$0.own }) { Button("打开缺少的应用…") { shelf.openApps(item) } }
                    Button("删除存档…", role: .destructive) { selected = item }
                }.fixedSize()
            }
            if !titles.isEmpty { Text(titles).font(.caption).foregroundStyle(Color.lpMuted).lineLimit(2) }
            if !item.note.isEmpty { Text(item.note).textSelection(.enabled).lineLimit(5) }
            ForEach(DeskPreset.web(item.links), id: \.self) { link in
                if let url = URL(string: link) { Link(link, destination: url).lineLimit(1).help(link) }
            }
        }.sheetCard()
    }
}
