import AppKit
import BuddyCore
import SwiftUI

@MainActor final class FileUseCenter: ObservableObject {
    private unowned let app: AppDelegate
    @Published private(set) var targets = [URL]()
    @Published private(set) var results = [FileUseResult]()
    @Published private(set) var busy = false
    @Published var message = ""
    @Published var hovering = false
    private var job: Task<Void, Never>?
    init(_ app: AppDelegate) { self.app = app }
    private var allowed: Bool { app.modules.allows(.fileUse) && !app.deskGuard.active && !app.pet.capturing }
    func connect() {
        app.modules.register(
            .fileUse, state: { [weak self] in self?.busy == true ? "正在查询" : nil },
            change: { [weak self] on in
                if !on { self?.clear() }
            })
    }
    func show(_ urls: [URL] = []) {
        guard allowed else { return }
        app.workbench.windows.present(
            "fileUse", "文件占用查询", 535, 408, onClose: { [weak self] in self?.clear() },
            content: { FileUsePanel(model: self, modules: app.modules) })
        if !urls.isEmpty { inspect(urls) }
    }
    func choose() {
        guard allowed else { return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = true
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.treatsFilePackagesAsDirectories = false
        picker.prompt = "查询占用"
        picker.message = "选择最多 \(FileUseProbe.limit) 个文件、目录或磁盘，只检查当前账户可见的进程。"
        if picker.runModal() == .OK { inspect(picker.urls) }
    }
    func activate(_ owner: FileUser) {
        guard allowed, owner.current, let target = NSRunningApplication(processIdentifier: owner.id),
            !target.isTerminated, target.activationPolicy == .regular
        else {
            message = "进程已退出或没有可切换的窗口，请重新检查。"
            return
        }
        if target.isHidden { target.unhide() }
        if target.activate(options: []) {
            app.workbench.windows.close("fileUse")
        } else {
            message = "无法切换到该窗口，请在原应用中检查。"
        }
    }
    func clear() {
        job?.cancel()
        job = nil
        busy = false
        results = []
        targets = []
        hovering = false
        message = ""
    }
    func inspect(_ urls: [URL]) {
        guard allowed, app.workbench.windows["fileUse"] != nil else { return }
        clear()
        guard !urls.isEmpty, urls.count <= FileUseProbe.limit, urls.allSatisfy(\.isFileURL) else {
            message = "请一次选择 1 至 \(FileUseProbe.limit) 个本机文件、文件夹或磁盘。"
            return
        }
        var seen = Set<URL>()
        let selected = urls.filter { seen.insert($0).inserted }
        targets = selected
        busy = true
        job = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                let until = ContinuousClock.now + .seconds(5)
                var found = [FileUseResult]()
                for url in selected where !Task.isCancelled {
                    found.append(FileUseProbe.search(url, until: until))
                }
                return found
            }
            let found = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            busy = false
            job = nil
            guard allowed else {
                clear()
                return
            }
            results = found
        }
    }
}

private struct FileUseDrop: NSViewRepresentable {
    var model: FileUseCenter
    func makeNSView(context: Context) -> Receiver {
        let v = Receiver()
        v.registerForDraggedTypes([.fileURL])
        v.model = model
        return v
    }
    func updateNSView(_ view: Receiver, context: Context) { view.model = model }
    final class Receiver: NSView {
        weak var model: FileUseCenter?
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard let types = sender.draggingPasteboard.types, types.contains(.fileURL),
                !types.contains(where: { ClipboardHistory.privateTypes.contains($0.rawValue) })
            else { return [] }
            model?.hovering = true
            return .copy
        }
        override func draggingExited(_ sender: NSDraggingInfo?) { model?.hovering = false }
        override func draggingEnded(_ sender: NSDraggingInfo) { model?.hovering = false }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            model?.hovering = false
            let urls = Backpack.files(sender.draggingPasteboard)
            guard let model, !urls.isEmpty else { return false }
            model.inspect(urls)
            return true
        }
        override func mouseUp(with event: NSEvent) { model?.choose() }
    }
}

private struct FileUsePanel: View {
    @ObservedObject var model: FileUseCenter
    @ObservedObject var modules: ModuleManager
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle("谁在用这个文件？", "magnifyingglass.circle", "一次检查当前账户的进程，不关闭程序，不修改文件。")
                Button("选择…") { model.choose() }.buttonStyle(.borderedProminent)
            }
            VStack(spacing: 6) {
                Image(systemName: model.hovering ? "tray.and.arrow.down.fill" : "folder.badge.questionmark")
                    .font(.system(size: 26, weight: .medium))
                Text(model.hovering ? "松开立即查询" : "把文件、文件夹或磁盘拖到这里").fontWeight(.medium)
                Text(
                    modules.allows(.dropWheel) && modules.allows(.pet) && modules.allows(.pocket)
                        ? "也可以拖到小青身上，停留后选「谁在用」" : "支持同时选择最多 8 个位置"
                ).font(.caption)
            }.foregroundStyle(Color.lpGreen).frame(maxWidth: .infinity).padding(12)
                .background(Color.lpMint.opacity(model.hovering ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14).stroke(
                        Color.lpGreen.opacity(model.hovering ? 1 : 0.4),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                )
                .overlay(FileUseDrop(model: model))
            if model.busy {
                Spacer()
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text("正在检查 \(model.targets.count) 个位置…")
                    Spacer()
                }
                Spacer()
            } else if model.results.isEmpty {
                Spacer()
                VStack(alignment: .leading, spacing: 6) {
                    Label("磁盘弹不出来？", systemImage: "externaldrive").font(.headline)
                    Text("选中磁盘，查看有哪些应用仍打开着里面的文件。回到原应用保存并关闭文档，再来检查。")
                        .font(.callout).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).sheetCard()
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.results, id: \.url) { result in resultView(result) }
                    }.padding(1)
                }
            }
            HStack {
                Text(model.message.isEmpty ? "结果受权限限制，关闭即清除。打开文件不一定会阻止弹盘。" : model.message)
                    .font(.caption).foregroundStyle(Color.lpMuted).lineLimit(3)
                Spacer()
                if !model.targets.isEmpty {
                    Button(model.busy ? "取消" : "清空") { model.clear() }
                    if !model.busy { Button("重新检查") { model.inspect(model.targets) } }
                }
            }
        }.padding(16)
    }
    private func resultView(_ result: FileUseResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(
                    systemName: result.scope == .volume
                        ? "externaldrive.fill" : result.scope == .folder ? "folder.fill" : "doc.fill"
                ).foregroundStyle(Color.lpGreen)
                Text(result.url.lastPathComponent).lineLimit(1).truncationMode(.middle).font(.headline).help(
                    result.url.path)
                Spacer()
                if let scope = result.scope {
                    Text("\(scope.rawValue) · \(result.users.count) 个进程").font(.caption).foregroundStyle(
                        Color.lpMuted)
                }
            }
            if let warning = result.warning { Text(warning).font(.callout).foregroundStyle(Color.lpMuted) }
            if result.users.isEmpty && result.warning == nil {
                Label("本次未发现可见进程占用", systemImage: "checkmark.circle").foregroundStyle(Color.lpGreen)
            }
            ForEach(result.users) { owner in
                let target = NSRunningApplication(processIdentifier: owner.id)
                HStack(spacing: 10) {
                    Text(target?.localizedName ?? owner.name).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: "PID \(owner.id)").font(.caption.monospacedDigit()).foregroundStyle(
                        Color.lpMuted
                    ).textSelection(.enabled)
                    Spacer()
                    if target?.activationPolicy == .regular {
                        Button("前往应用") { model.activate(owner) }
                    } else {
                        Text("后台进程").font(.caption).foregroundStyle(Color.lpMuted)
                    }
                }
            }
        }.sheetCard()
    }
}
