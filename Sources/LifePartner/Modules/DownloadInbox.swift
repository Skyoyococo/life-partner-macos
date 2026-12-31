import AppKit
import BuddyCore
import SwiftUI

@MainActor final class DownloadInbox: ObservableObject {
    unowned let app: AppDelegate
    var work: Workbench { app.workbench }
    private let defaults: UserDefaults?
    private var source: DispatchSourceFileSystemObject?
    private var tracker = ArrivalTracker()
    private var scanJob: Task<Void, Never>?
    private var settleJob: Task<Void, Never>?
    private var changed = false
    private var epoch = UUID()
    private var retries = 0
    @Published private(set) var folder: URL?
    @Published private(set) var arrivals = [Arrival]() {
        didSet { if oldValue != arrivals { work.memory.changed(.download) } }
    }
    @Published private(set) var ready = false
    @Published private(set) var running = false
    @Published var message = ""
    @Published var bubble: Bool {
        didSet {
            defaults?.set(bubble, forKey: "arrival.notice")
            if !bubble { app.pet.delivery.dismiss() }
        }
    }
    @Published var showNames: Bool { didSet { defaults?.set(showNames, forKey: "arrival.names") } }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        folder = defaults?.url(forKey: "arrival.folder")
        bubble = defaults?.object(forKey: "arrival.notice") as? Bool ?? true
        showNames = defaults?.bool(forKey: "arrival.names") ?? false
    }
    func connect() {
        app.modules.register(
            .downloads,
            state: { [weak self] in
                guard let self, running else { return nil }
                return ready ? "等待新文件" : "读取目录"
            },
            change: { [weak self] enabled in
                guard let self else { return }
                if !enabled {
                    stop()
                } else if defaults?.bool(forKey: "arrival.on") == true, let folder {
                    start(folder)
                }
            })
    }
    func show() {
        guard app.modules.allows(.downloads), !app.deskGuard.active else { return }
        app.pet.delivery.dismiss()
        work.windows.present("downloads", "Life Partner · 下载收件", 568, 510) { InboxPanel(inbox: self) }
    }
    func choose() {
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = false
        dialog.canChooseDirectories = true
        dialog.allowsMultipleSelection = false
        dialog.prompt = "监听这个文件夹"
        dialog.message = "仅检查这一层的新文件。不会自动打开或删除文件。"
        dialog.directoryURL =
            folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        start(url.resolvingSymlinksInPath())
    }
    func start(_ url: URL) {
        guard app.modules.allows(.downloads), url.isFileURL else { return }
        stop()
        folder = url
        defaults?.set(url, forKey: "arrival.folder")
        let fd = open(url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY)
        guard fd >= 0 else {
            message = "无法访问目录，请重新选择并检查文件夹权限。"
            defaults?.set(false, forKey: "arrival.on")
            return
        }
        let watch = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
        watch.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let source = self.source, source.handle == UInt(fd) else { return }
                if !source.data.intersection([.rename, .delete, .revoke]).isEmpty {
                    self.stop()
                    self.defaults?.set(false, forKey: "arrival.on")
                    self.message = "文件夹已移动或不可用，监听已停止。"
                } else {
                    self.rescan()
                }
            }
        }
        watch.setCancelHandler { close(fd) }
        source = watch
        watch.resume()
        running = true
        defaults?.set(true, forKey: "arrival.on")
        message = "正在识别原有文件…"
        rescan()
    }
    func set(_ enabled: Bool) {
        if enabled {
            if let folder { start(folder) } else { choose() }
        } else {
            stop()
            defaults?.set(false, forKey: "arrival.on")
        }
    }
    func stop() {
        if running { work.grouped?.signal(.download, ok: false) }
        epoch = UUID()
        source?.cancel()
        source = nil
        scanJob?.cancel()
        scanJob = nil
        settleJob?.cancel()
        settleJob = nil
        ready = false
        running = false
        retries = 0
        changed = false
        tracker = ArrivalTracker()
        arrivals.removeAll()
        message = ""
        app.pet?.delivery.dismiss()
    }
    func clear() {
        arrivals.removeAll()
        app.pet.delivery.dismiss()
    }
    private func rescan() {
        guard let folder, running else { return }
        guard scanJob == nil else {
            changed = true
            return
        }
        let id = epoch
        let initial = !ready
        changed = false
        scanJob = Task { [weak self] in
            if !initial { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .utility) { try Arrival.scan(folder) }
            let result = await withTaskCancellationHandler {
                await work.result
            } onCancel: {
                work.cancel()
            }
            guard let self, !Task.isCancelled, self.epoch == id else { return }
            scanJob = nil
            switch result {
            case .success(let snapshot):
                tracker.observe(snapshot, initial: initial)
                let map = Dictionary(snapshot.map { ($0.url, $0) }, uniquingKeysWith: { _, new in new })
                arrivals.removeAll { map[$0.url] != $0 }
                if initial {
                    ready = true
                    message = "已跳过原来的 \(snapshot.count) 个文件，只接收之后到达的文件。"
                }
                if changed { rescan() }
                scheduleVerification()
            case .failure(let error):
                stop()
                defaults?.set(false, forKey: "arrival.on")
                message =
                    (error as? CocoaError)?.code == .fileReadTooLarge
                    ? "此目录超过 4096 个文件，请选择较小的收件目录。" : "读取目录失败，请检查权限或重新选择。"
            }
        }
    }
    private func scheduleVerification() {
        guard settleJob == nil else { return }
        let pre = tracker.candidates
        let id = epoch
        guard !pre.isEmpty else {
            retries = 0
            return
        }
        let interval = min(8.0, 1.2 * Double(1 + retries))
        settleJob = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            let latest = await Task.detached(priority: .utility) { pre.map { Arrival($0.url) } }.value
            guard let self, !Task.isCancelled, self.epoch == id else { return }
            settleJob = nil
            var incoming = [Arrival]()
            for (item, sample) in zip(pre, latest) {
                if tracker.verify(item, now: sample) { incoming.append(item) }
            }
            if !incoming.isEmpty { deliver(incoming) }
            retries = incoming.isEmpty ? min(6, retries + 1) : 0
            scheduleVerification()
        }
    }
    private func deliver(_ batch: [Arrival]) {
        let sorted = batch.sorted { $0.modified > $1.modified }
        let added = Set(batch.map(\.url))
        arrivals = Array((sorted + arrivals.filter { !added.contains($0.url) }).prefix(40))
        message = "最近收到 \(batch.count) 个文件。本次监听最多显示 40 项。"
        if work.grouped?.arrival(sorted.map { $0.url.lastPathComponent }) == true { return }
        guard bubble, !app.deskGuard.active, !app.pet.temporarilyHidden, !app.pet.capturing,
            !work.rest.deferMessage("收到了 \(batch.count) 个文件")
        else { return }
        let info =
            showNames && sorted.count == 1
            ? String(sorted[0].url.lastPathComponent.prefix(30)) : "有 \(batch.count) 个新文件可以处理。"
        app.pet.view?.react("receive")
        app.pet.delivery.present(
            PartnerNotice(
                "小青收到新文件", info, action: "查看", open: { [weak self] in self?.show() },
                close: { [weak self] in self?.app.pet.delivery.dismiss() }), duration: 14)
    }
    enum Action { case finder, bag, copyPath, phone, extract, preview, compress, read, edit, copy }
    func act(_ action: Action, _ item: Arrival) {
        guard app.modules.allows(.downloads), !app.deskGuard.active, arrivals.contains(item),
            Arrival(item.url) == item
        else {
            message = "文件已变化或移走，请在 Finder 核对。"
            return
        }
        let file = PocketItem(payload: .file(item.url))
        if [.preview, .copy, .bag, .phone, .edit, .read, .compress, .extract].contains(action),
            (try? item.url.resourceValues(forKeys: [.isExecutableKey]).isExecutable) == true
        {
            message = "可执行文件仅支持在 Finder 定位或复制路径。"
            return
        }
        switch action {
        case .finder: NSWorkspace.shared.activateFileViewerSelecting([item.url])
        case .bag:
            guard app.modules.allows(.pocket) else {
                app.modules.show("bag")
                return
            }
            message = work.bag.store(.file(item.url)) ? "已放进桌宠背包，保留原路径。" : (work.bag.message ?? "背包已满。")
        case .phone:
            guard work.phone.active, work.phone.permissions.contains(.files) else {
                message = "请先配对手机并允许「照片与文件」。"
                return
            }
            guard item.bytes <= 12 * 1024 * 1024 else {
                message = "单个文件限 12 MiB。"
                return
            }
            work.phone.offer(file)
            work.phone.show()
        case .edit, .read:
            guard app.modules.allows(.screenshots), file.imageFile else {
                app.modules.show("area")
                return
            }
            work.openPocketImage(file, read: action == .read)
        case .compress:
            guard app.modules.allows(.images), file.imageFile else {
                app.modules.show("compress")
                return
            }
            guard let cg = try? work.pocketImage(file).cgImage else {
                message = "图片无法打开。"
                return
            }
            work.imageStudio(.compress, cg)
        case .copyPath:
            copyText(item.url.path, to: work.board)
            message = "已复制路径。"
        case .copy:
            work.copyItem(file)
            message = "已复制文件。"
        case .extract, .preview:
            let archive = action == .extract
            guard
                archive
                    ? item.url.pathExtension.lowercased() == "zip"
                    : item.url.pathExtension.lowercased() == "pdf" || file.imageFile
            else { return }
            if !work.openSystemFile([item.url], archive: archive) { message = "找不到对应的系统工具，请在 Finder 操作。" }
        }
    }
}

private struct InboxPanel: View {
    @ObservedObject var inbox: DownloadInbox
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle("下载收件", "tray.and.arrow.down.fill", "收件后交给小青，不自动打开文件。")
                Spacer()
                Toggle("监听", isOn: Binding(get: { inbox.running }, set: inbox.set)).toggleStyle(.switch)
            }
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Image(systemName: "folder.fill").foregroundStyle(Color.lpGreen)
                    Text(inbox.folder?.path(percentEncoded: false) ?? "选择下载目录或其他收件文件夹").lineLimit(1)
                        .truncationMode(.middle).help(inbox.folder?.path ?? "")
                    Spacer()
                    Button(inbox.folder == nil ? "选择文件夹…" : "更换…") { inbox.choose() }
                }
                HStack(spacing: 16) {
                    Toggle("桌宠提醒", isOn: $inbox.bubble)
                    Toggle("提醒中显示文件名", isOn: $inbox.showNames).disabled(!inbox.bubble)
                }.toggleStyle(.checkbox)
            }.sheetCard()
            HStack {
                Text("本次收件 · \(inbox.arrivals.count)").font(.headline)
                Spacer()
                Button("清空列表") { inbox.clear() }.disabled(inbox.arrivals.isEmpty).help("保留原文件")
            }
            if inbox.arrivals.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: inbox.running ? "tray" : "folder.badge.plus").font(.system(size: 34))
                        .foregroundStyle(Color.lpGreen)
                    Text(inbox.running ? (inbox.ready ? "等下一份文件到达" : "正在准备…") : "先选一个文件夹").font(.headline)
                    Text("新文件稳定后才出现。暂停监听会清空列表，原文件保留。").foregroundStyle(Color.lpMuted)
                    Spacer()
                }.frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) { ForEach(inbox.arrivals) { item in row(item) } }
                }
            }
            Text(inbox.message.isEmpty ? "只监听当前目录，最多 4096 个文件。不会读取子文件夹。" : inbox.message).foregroundStyle(
                Color.lpMuted
            ).font(.caption).lineLimit(2)
        }.padding(17)
    }
    func row(_ item: Arrival) -> some View {
        let file = PocketItem(payload: .file(item.url))
        let ext = item.url.pathExtension.lowercased()
        let image = file.imageFile
        let app = inbox.app
        return HStack(spacing: 10) {
            Image(systemName: file.icon).font(.system(size: 17)).foregroundStyle(Color.lpGreen).frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(
                    item.url.lastPathComponent)
                Text(
                    ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) + " · "
                        + item.modified.formatted(date: .omitted, time: .shortened)
                ).font(.caption).foregroundStyle(Color.lpMuted)
            }
            Spacer()
            if image && app.modules.allows(.images) { Button("压缩") { inbox.act(.compress, item) } }
            if ext == "zip" { Button("解压") { inbox.act(.extract, item) } }
            if ext == "pdf" { Button("预览") { inbox.act(.preview, item) } }
            Button("定位") { inbox.act(.finder, item) }
            Menu("更多") {
                if app.modules.allows(.fileUse) { Button("谁在用这个文件？") { app.workbench.fileUse.show([item.url]) } }
                if app.modules.allows(.pocket) {
                    Button("放进桌宠背包") { inbox.act(.bag, item) }
                    if app.modules.allows(.phone) { Button("发到手机…") { inbox.act(.phone, item) } }
                }
                if image && app.modules.allows(.screenshots) {
                    Button("打开标注") { inbox.act(.edit, item) }
                    Button("识别文字") { inbox.act(.read, item) }
                }
                Divider()
                Button("复制文件") { inbox.act(.copy, item) }
                Button("复制路径") { inbox.act(.copyPath, item) }
            }.fixedSize()
        }.sheetCard(10)
    }
}
