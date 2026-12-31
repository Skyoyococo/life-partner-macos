import AppKit
import BuddyCore
import SwiftUI
import UniformTypeIdentifiers

/// No polling, recent-file database or keyboard hook. Bind a document observer
/// only to the chosen app while it is frontmost. Read only kAXDocument.
@MainActor final class ContextAlerts: NSObject, ObservableObject, CompanionSession {
    static let key = "context.alerts.rules.v1"
    unowned let work: Workbench
    @Published private(set) var rules: [ContextRule] = []
    @Published var kind: ContextRule.Kind = .app
    @Published var appID = ""
    @Published var appName = ""
    @Published var target = ""
    @Published var name = ""
    @Published var note = ""
    @Published var repeating = false
    @Published var status = ""
    private var matcher = ContextMatcher()
    private var observer: AXObserver?
    private var window: AXUIElement?
    private var process: AXUIElement?
    private var pending: Task<Void, Never>?
    private var observedApp: String?
    private(set) var observing = false
    var activity: String? { observing ? "已启用 \(rules.filter(\.enabled).count) 条提醒" : nil }
    init(_ work: Workbench) {
        self.work = work
        super.init()
        guard let bytes = work.defaults?.data(forKey: Self.key), bytes.count < 786432,
            let items = try? JSONDecoder().decode([ContextRule].self, from: bytes),
            items.count <= 48, items.allSatisfy(\.valid), Set(items.map(\.id)).count == items.count
        else { return }
        rules = items
    }
    func show() {
        work.windows.present(
            "contextAlerts", "条件提醒", 570, 545,
            onClose: { [weak self] in
                guard let self else { return }
                resetInput()
                if work.defaults != nil || rules.isEmpty { work.plus.release(.contextAlerts, self) }
            }
        ) { ContextPanel(model: self) }
    }
    func chooseApp() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.applicationBundle]
        open.directoryURL = URL(fileURLWithPath: "/Applications")
        guard open.runModal() == .OK, let url = open.url, let bundle = Bundle(url: url)?.bundleIdentifier,
            bundle != Bundle.main.bundleIdentifier
        else { return }
        appID = bundle
        appName = url.deletingPathExtension().lastPathComponent
    }
    func chooseTarget() {
        let open = NSOpenPanel()
        open.canChooseDirectories = kind != .file
        open.canChooseFiles = kind == .file
        if kind == .volume { open.directoryURL = URL(fileURLWithPath: "/Volumes") }
        guard open.runModal() == .OK, let url = open.url else { return }
        if kind == .volume {
            guard
                let data = try? url.resourceValues(forKeys: [
                    .volumeUUIDStringKey, .volumeNameKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey,
                ]),
                data.volumeIsRootFileSystem != true, data.volumeIsLocal == true,
                let uuid = data.volumeUUIDString, let label = data.volumeName
            else {
                status = "请选择有唯一标识的已连接本地数据盘。"
                return
            }
            target = uuid
            name = label
        } else {
            target = url.standardizedFileURL.path
            name = url.lastPathComponent
        }
        status = ""
    }
    func resetInput() {
        appID = ""
        appName = ""
        target = ""
        name = ""
        note = ""
        repeating = false
    }
    var draft: ContextRule {
        let label = kind == .app ? appName : kind == .volume ? name : appName + " · " + name
        return ContextRule(
            kind: kind, label: label, bundle: kind == .volume ? "" : appID, target: kind == .app ? "" : target,
            text: note, repeating: repeating)
    }
    func add() {
        let item = draft
        guard item.valid, rules.count < 48 else {
            status = "最多 48 条。请选好目标并写下提醒。"
            return
        }
        if item.document, work.defaults != nil,
            !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        {
            status = "读取指定应用的文稿路径需要辅助功能，请授权后再添加。"
            return
        }
        guard
            !rules.contains(where: {
                $0.kind == kind && $0.target == item.target && $0.bundle == item.bundle && $0.text == item.text
            })
        else {
            status = "已有这条提醒。"
            return
        }
        rules.insert(item, at: 0)
        resetInput()
        save()
        status = work.defaults == nil ? "预览不监听真实应用或磁盘，可试用「预览」按钮。" : "已保存，下次符合条件时提醒。"
    }
    func toggle(_ id: UUID) {
        if let index = rules.firstIndex(where: { $0.id == id }) {
            rules[index].enabled.toggle()
            save()
        }
    }
    func delete(_ id: UUID) {
        rules.removeAll { $0.id == id }
        save()
    }
    private func save() {
        if rules.isEmpty {
            work.defaults?.removeObject(forKey: Self.key)
        } else if let bytes = try? JSONEncoder().encode(rules) {
            work.defaults?.set(bytes, forKey: Self.key)
        }
        configure()
    }
    private var canCheck: Bool {
        work.app.modules.allows(.contextAlerts) && !work.app.deskGuard.active && !work.app.pet.capturing
            && !work.rest.sleeping
    }
    func configure() {
        detach()
        let active = rules.filter(\.enabled)
        guard work.defaults != nil, !active.isEmpty, work.app.modules.allows(.contextAlerts) else { return }
        let center = NSWorkspace.shared.notificationCenter
        if active.contains(where: { $0.kind != .volume }) {
            center.addObserver(
                self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification,
                object: nil)
            if let app = NSWorkspace.shared.frontmostApplication { bind(app, baseline: true) }
        }
        if active.contains(where: { $0.kind == .volume }) {
            center.addObserver(
                self, selector: #selector(mounted(_:)), name: NSWorkspace.didMountNotification, object: nil)
        }
        observing = true
    }
    @objc private func mounted(_ event: Notification) {
        guard canCheck, let url = event.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
            let id = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        else { return }
        signal(volume: id)
    }
    @objc private func activated(_ event: Notification) {
        unbind()
        guard canCheck, let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            let key = app.bundleIdentifier
        else { return }
        signal(app: key)
        if observing { bind(app, baseline: false) }
    }
    func signal(app: String? = nil, file: String? = nil, volume: String? = nil) {
        guard canCheck else { return }
        let hits = matcher.fire(rules, app: app, file: file, volume: volume)
        guard !hits.isEmpty else { return }
        let text =
            hits.prefix(2).map(\.text).joined(separator: " · ") + (hits.count > 2 ? " 等 \(hits.count) 条" : "")
        work.plus.notify(text, from: .contextAlerts)
        status = "刚刚提醒了 " + String(hits.count) + " 条。"
        let ids = Set(hits.filter { !$0.repeating }.map(\.id))
        if !ids.isEmpty {
            rules.removeAll { ids.contains($0.id) }
            save()
            if work.windows["contextAlerts"] == nil { work.plus.release(.contextAlerts, self) }
        }
    }
    private func bind(_ app: NSRunningApplication, baseline: Bool) {
        unbind()
        guard canCheck, let key = app.bundleIdentifier, app.processIdentifier != getpid(),
            rules.contains(where: { $0.enabled && $0.document && $0.bundle == key }), AXIsProcessTrusted()
        else { return }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.1)
        var ref: AXObserver?
        let result = AXObserverCreate(
            app.processIdentifier,
            { _, _, _, context in
                guard let context else { return }
                MainActor.assumeIsolated {
                    Unmanaged<ContextAlerts>.fromOpaque(context).takeUnretainedValue().scheduleRead()
                }
            }, &ref)
        guard result == .success, let ref else { return }
        process = appElement
        observedApp = key
        observer = ref
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        for name in [
            kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
            kAXFocusedUIElementChangedNotification,
        ] {
            AXObserverAddNotification(ref, appElement, name as CFString, pointer)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ref), .commonModes)
        if baseline { checkDocument(baseline: true) } else { scheduleRead() }
    }
    private func scheduleRead() {
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
            self?.pending = nil
            self?.checkDocument(baseline: false)
        }
    }
    private func checkDocument(baseline: Bool) {
        guard canCheck, let element = process, let key = observedApp, let observer,
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == key,
            let current = TargetInput.element(element, kAXFocusedWindowAttribute)
        else { return }
        if window.map({ !CFEqual($0, current) }) != false {
            if let window {
                AXObserverRemoveNotification(observer, window, kAXTitleChangedNotification as CFString)
            }
            window = current
            AXUIElementSetMessagingTimeout(current, 0.12)
            AXObserverAddNotification(
                observer, current, kAXTitleChangedNotification as CFString,
                Unmanaged.passUnretained(self).toOpaque())
        }
        guard let value = TargetInput.attribute(current, kAXDocumentAttribute) as? String,
            let url = value.hasPrefix("/") ? URL(fileURLWithPath: value) : URL(string: value), url.isFileURL
        else {
            _ = matcher.fire(rules)
            status = "这个窗口没有提供文稿路径。可以改用「切到应用」。"
            return
        }
        if baseline {
            _ = matcher.fire(rules, app: key, file: url.standardizedFileURL.path)
        } else {
            signal(app: key, file: url.standardizedFileURL.path)
        }
    }
    private func unbind() {
        pending?.cancel()
        pending = nil
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        window = nil
        process = nil
        observedApp = nil
        matcher = ContextMatcher()
    }
    private func detach() {
        unbind()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        observing = false
    }
    func suspend() { unbind() }
    func stop() {
        detach()
        rules = []
        resetInput()
        status = ""
    }
}

private struct ContextPanel: View {
    @ObservedObject var model: ContextAlerts
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("条件提醒", "bell.and.waves.left.and.right", "碰到指定情境时让小青提醒你，一次或重复。")
            VStack(alignment: .leading, spacing: 10) {
                Picker("条件", selection: $model.kind) {
                    ForEach(ContextRule.Kind.allCases, id: \.rawValue) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().onChange(of: model.kind) { _, _ in
                    model.name = ""
                    model.target = ""
                    model.status = ""
                }
                HStack {
                    if model.kind != .volume {
                        Button(model.appName.isEmpty ? "选择应用…" : model.appName) { model.chooseApp() }.lineLimit(1)
                        Menu("运行中") {
                            ForEach(
                                NSWorkspace.shared.runningApplications.filter {
                                    $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                                        && $0.processIdentifier != getpid()
                                }, id: \.processIdentifier
                            ) { app in
                                Button(app.localizedName ?? "应用") {
                                    model.appID = app.bundleIdentifier ?? ""
                                    model.appName = app.localizedName ?? model.appID
                                }
                            }
                        }.fixedSize()
                    }
                    if model.kind != .app {
                        Button(model.name.isEmpty ? "选择目标…" : model.name) { model.chooseTarget() }.lineLimit(1)
                    }
                    Spacer()
                }
                HStack {
                    TextField("提醒内容，最多 140 字", text: $model.note)
                    Toggle("重复", isOn: $model.repeating)
                    Button("添加") { model.add() }.buttonStyle(.borderedProminent).disabled(
                        !model.draft.valid || model.rules.count >= 48 || model.note.count > 140)
                }
                Text(hint).font(.caption).foregroundStyle(Color.lpMuted).fixedSize(
                    horizontal: false, vertical: true)
            }.sheetCard()
            HStack {
                Text("我的提醒").font(.headline)
                Spacer()
                Text("\(model.rules.count) / 48").foregroundStyle(Color.lpMuted)
            }
            ScrollView {
                VStack(spacing: 7) {
                    if model.rules.isEmpty {
                        Text("下次打开日历，提醒自己确认调休。").padding(.top, 38).foregroundStyle(Color.lpMuted)
                    }
                    ForEach(model.rules) { row in
                        HStack {
                            Toggle("启用", isOn: Binding(get: { row.enabled }, set: { _ in model.toggle(row.id) }))
                                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.text).lineLimit(2)
                                Text(row.kind.rawValue + " · " + row.label + (row.repeating ? " · 重复" : " · 一次"))
                                    .font(.caption).lineLimit(1).foregroundStyle(Color.lpMuted)
                            }
                            Spacer()
                            Button("预览") { model.work.plus.notify(row.text, from: .contextAlerts) }
                            Button {
                                model.delete(row.id)
                            } label: {
                                Image(systemName: "trash")
                            }.help("移除这条提醒")
                        }.sheetCard(9)
                    }
                }.frame(maxWidth: .infinity)
            }
            Text(model.status.isEmpty ? "停用模块会停止监听，保留规则。未开启时不会读取前台文稿。" : model.status).font(.caption)
                .foregroundStyle(Color.lpMuted)
        }.padding(17)
    }
    var hint: String {
        switch model.kind {
        case .app: "下次应用切到前台时提醒。"
        case .file: "只读所选应用报告的文稿路径，不读文件内容。需要辅助功能。"
        case .folder: "匹配所选应用报告的文稿或其所在目录。未提供路径的应用无法触发。需要辅助功能。"
        case .volume: "选择磁盘根目录或其中一个文件夹。按卷标识匹配，下次连接时提醒。"
        }
    }
}
