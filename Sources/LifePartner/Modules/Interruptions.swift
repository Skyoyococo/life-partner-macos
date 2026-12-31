import AppKit
import BuddyCore
import Carbon.HIToolbox
import SwiftUI

@MainActor final class Interruptions: NSObject, ObservableObject {
    unowned let app: AppDelegate
    var work: Workbench { app.workbench }
    private let disk: LocalShelf<BreakPoint>
    private let defaults: UserDefaults?
    private var read: Task<Void, Never>?
    private var loaded = false
    private(set) var timer: Timer?
    @Published private(set) var entries = [BreakPoint]()
    @Published private(set) var message = ""
    @Published var includeText: Bool { didSet { defaults?.set(includeText, forKey: "breakpoint.select") } }
    @Published var minutes: Int { didSet { defaults?.set(minutes, forKey: "breakpoint.time") } }
    @Published var pointer: Bool { didSet { defaults?.set(pointer, forKey: "breakpoint.point") } }
    init(_ app: AppDelegate, root: URL?, defaults: UserDefaults?) {
        self.app = app
        disk = LocalShelf(root, "breakpoints-v1.json")
        self.defaults = defaults
        includeText = defaults?.bool(forKey: "breakpoint.select") ?? false
        minutes = defaults?.integer(forKey: "breakpoint.time") ?? 0
        pointer = defaults?.object(forKey: "breakpoint.point") as? Bool ?? true
        super.init()
    }
    func connect() {
        app.modules.register(
            .interruption, state: { [weak self] in self?.timer == nil ? nil : "已定时" },
            change: {
                [weak self] enabled in
                if enabled { self?.rearm() } else { self?.stop() }
            })
    }
    func rearm() {
        guard app.modules.allows(.interruption) else { return }
        if load() {
            schedule()
            releaseList()
        }
    }
    private func releaseList() {
        if work.windows["interruptions"] == nil {
            entries = []
            loaded = false
        }
    }
    private func load() -> Bool {
        if loaded { return true }
        do {
            entries = try disk.read()
            loaded = true
            return true
        } catch {
            message = "未能读取中断记录，已保留原文件。"
            return false
        }
    }
    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard let due = BreakPoint.upcoming(entries), !app.deskGuard.active else { return }
        let t = Timer(
            fireAt: max(Date().addingTimeInterval(0.3), due), interval: 0, target: self,
            selector: #selector(remind), userInfo: nil, repeats: false)
        t.tolerance = 1
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        read?.cancel()
        read = nil
        entries = []
        loaded = false
        work.pins.clearResumeMarker()
        app.pet?.checkpoint.dismiss()
    }
    @objc func remind() {
        timer?.invalidate()
        timer = nil
        guard !app.deskGuard.active, app.modules.allows(.interruption), load() else { return }
        defer { releaseList() }
        let due = entries.filter { $0.finished == nil && ($0.until ?? .distantFuture) <= Date() }
        if due.isEmpty {
            schedule()
            return
        }
        if app.pet.capturing {
            let delay = Timer(
                timeInterval: 8, target: self, selector: #selector(remind), userInfo: nil, repeats: false)
            timer = delay
            RunLoop.main.add(delay, forMode: .common)
            return
        }
        let ids = Set(due.map(\.id))
        var next = entries
        for i in next.indices where ids.contains(next[i].id) { next[i].until = nil }
        guard store(next) else { return }
        if work.rest.deferMessage("有 \(due.count) 件被打断的事") || app.pet.temporarilyHidden { return }
        tell("接着刚才的事吧", "有 \(due.count) 条中断记录等你回来。")
    }
    private func tell(_ title: String, _ body: String) {
        app.pet.view?.react("point")
        app.pet.checkpoint.present(
            PartnerNotice(
                title, body, action: "查看", open: { [weak self] in self?.show() },
                close: { [weak self] in self?.app.pet.checkpoint.dismiss() }), duration: 18)
    }
    @discardableResult private func store(_ next: [BreakPoint]) -> Bool {
        guard app.modules.allows(.interruption), loaded else { return false }
        do {
            try disk.write(next)
            entries = next
            schedule()
            work.memory.changed(.checkpoint)
            return true
        } catch {
            message = "无法保存，请检查磁盘空间。"
            return false
        }
    }
    func show() {
        guard app.modules.allows(.interruption), !app.deskGuard.active else { return }
        app.pet.checkpoint.dismiss()
        _ = load()
        work.windows.present(
            "interruptions", "Life Partner · 小青帮我记仇", 568, 534, peek: true,
            onClose: { [weak self] in self?.releaseList() }, content: { InterruptionPanel(book: self) })
    }
    private func anchor(_ owner: NSRunningApplication) -> (CGWindowID?, CGPoint?) {
        let map =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for row in map
        where row[kCGWindowLayer as String] as? Int == 0
            && row[kCGWindowOwnerPID as String] as? pid_t == owner.processIdentifier
        {
            guard let id = row[kCGWindowNumber as String] as? CGWindowID,
                let bounds = ReadingPins.windowBounds(id), !bounds.isEmpty
            else { continue }
            if pointer, let p = CGEvent(source: nil)?.location, bounds.contains(p) {
                return (id, CGPoint(x: (p.x - bounds.minX) / bounds.width, y: (p.y - bounds.minY) / bounds.height))
            }
            return (id, nil)
        }
        return (nil, nil)
    }
    func mark(_ note: String = "") {
        guard app.modules.allows(.interruption), !app.deskGuard.active, !IsSecureEventInputEnabled(),
            !app.pet.capturing
        else { return }
        read?.cancel()
        var owner: NSRunningApplication?
        if work.root != nil {
            owner = NSWorkspace.shared.frontmostApplication
            if owner == .current {
                owner = DeskProcess.visible().first.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
            }
        }
        let (window, unit) = owner.map(anchor) ?? (nil, nil)
        let minutes = self.minutes
        read = Task { [weak self] in
            guard let self else { return }
            var text = ""
            if includeText, let owner, owner == NSWorkspace.shared.frontmostApplication {
                let result = await SelectionReader(history: app.clipboard).read(
                    pid: owner.processIdentifier, badgeOnly: false, compatible: false,
                    active: { [weak self] in self?.app.deskGuard.active == false })
                if result == .secure { return }
                if case .text(let raw) = result { text = String(raw.prefix(500)) }
            }
            guard !Task.isCancelled, !app.deskGuard.active, !IsSecureEventInputEnabled(),
                app.modules.allows(.interruption)
            else { return }
            let point = BreakPoint(
                owner?.bundleIdentifier ?? "", label: owner?.localizedName ?? "手动记录", window: window,
                launch: owner?.launchDate, position: unit, selection: text, note: note, minutes: minutes)
            if append(point) && work.windows["interruptions"] == nil && !work.rest.sleeping
                && !app.pet.temporarilyHidden
            {
                tell("小青记住了", minutes > 0 ? "\(minutes) 分钟后提醒你。" : "随时点这里补充下一步。")
            }
            read = nil
        }
    }
    @discardableResult func append(_ point: BreakPoint) -> Bool {
        guard load() else { return false }
        defer { releaseList() }
        guard let next = BreakPoint.adding(point, to: entries) else {
            message = "40 条记录都有提醒，请先处理其中一条。"
            show()
            return false
        }
        guard store(next) else { return false }
        message = "已记录，可补充下一步或设置提醒。"
        return true
    }
    func change(_ item: BreakPoint, _ edit: (inout BreakPoint) -> Void) {
        guard load(), let i = entries.firstIndex(where: { $0.id == item.id }) else { return }
        var next = entries
        edit(&next[i])
        store(next)
        releaseList()
    }
    func forget(_ point: BreakPoint) {
        guard load() else { return }
        store(entries.filter { $0.id != point.id })
        releaseList()
    }
    func resumeLatest() {
        guard app.modules.allows(.interruption), !app.deskGuard.active, load() else { return }
        guard let pending = entries.first(where: { $0.finished == nil }) else {
            message = "没有未完成的记录。"
            show()
            return
        }
        resume(pending)
        releaseList()
    }
    func resume(_ point: BreakPoint) {
        guard app.modules.allows(.interruption), !app.deskGuard.active, !app.pet.capturing else { return }
        guard !point.bundle.isEmpty,
            let target = NSRunningApplication.runningApplications(withBundleIdentifier: point.bundle).first(
                where: { !$0.isTerminated })
        else {
            message = "原应用未打开，记录仍在。可以先打开应用，或标为完成。"
            show()
            return
        }
        app.pet.checkpoint.dismiss()
        work.windows.close("interruptions")
        NSApp.yieldActivation(to: target)
        _ = target.unhide()
        guard target.activate() else {
            message = "无法切换到原应用。"
            show()
            return
        }
        if let id = point.window, let date = point.launch, let launch = target.launchDate,
            abs(launch.timeIntervalSince(date)) < 0.01,
            let row = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first,
            row[kCGWindowOwnerPID as String] as? pid_t == target.processIdentifier
        {
            work.pins.returnToWindow(target, id: id, unit: point.position)
        }
        if point.finished == nil {
            change(point) {
                $0.finished = Date()
                $0.until = nil
            }
        }
        if !app.pet.temporarilyHidden && !work.rest.sleeping {
            app.pet.handFeedback(
                point.note.isEmpty ? "已回到原应用，接着来吧。" : String(point.note.prefix(25)), heading: "接着刚才")
        }
    }
}

private struct InterruptionPanel: View {
    @ObservedObject var book: Interruptions
    @ShotState private var note = ""
    @ShotState private var edited: BreakPoint?
    @ShotState private var draft = ""
    @ShotState private var history = false
    @ShotState private var options = false
    var body: some View {
        let daily = book.entries.filter { Calendar.current.isDateInToday($0.date) }
        let rows = book.entries.filter { ($0.finished != nil) == history }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle(
                    "小青帮我记仇", "bookmark.square",
                    "今天被打断 \(daily.count) 次 · 已接续 \(daily.filter{$0.finished != nil}.count) 次")
                Spacer()
                Button {
                    options.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }.help("记录选项").popover(isPresented: $options) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("主动标记时").font(.headline)
                        Toggle("记住光标在原页面上的相对位置", isOn: $book.pointer)
                        Toggle("保存选中文字，最多 500 字", isOn: $book.includeText)
                        Text("选中文字需要辅助功能。记录最多保留 40 条，明文保存在本机。避免标记包含隐私的内容。")
                            .font(.caption).foregroundStyle(Color.lpMuted)
                    }.padding(15).frame(width: 298)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                TextField("回来后接着做什么？可以留空", text: $note)
                HStack {
                    Picker("提醒", selection: $book.minutes) {
                        Text("不提醒").tag(0)
                        ForEach([1, 5, 10, 15, 20, 25, 30, 45, 60, 90, 120], id: \.self) { n in
                            Text("\(n) 分钟后").tag(n)
                        }
                    }.frame(width: 160)
                    Spacer()
                    Button("记住此刻") {
                        book.mark(note)
                        note = ""
                    }.buttonStyle(.borderedProminent)
                }
            }.sheetCard()
            Picker("记录", selection: $history) {
                Text("待接续").tag(false)
                Text("已完成").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            if rows.isEmpty {
                ContentUnavailableView(
                    history ? "还没有已完成的记录" : "没有被打断的事", systemImage: "bookmark",
                    description: Text("可给「记住此刻」和「接着刚才」分别设置快捷键。"))
            } else {
                ScrollView { LazyVStack(spacing: 8) { ForEach(rows) { row($0) } } }
            }
            Text(book.message.isEmpty ? "只在你主动标记时记录，不自动截屏或读取剪贴板。" : book.message).font(.caption).foregroundStyle(
                Color.lpMuted)
        }.padding(17)
            .sheet(item: $edited) { item in
                VStack(alignment: .leading, spacing: 14) {
                    Text("接下来要做的事").font(.headline)
                    TextField("最多 320 字", text: $draft, axis: .vertical).lineLimit(2...5)
                    HStack {
                        Spacer()
                        Button("取消") { edited = nil }
                        Button("保存") {
                            book.change(item) { $0.note = String(draft.prefix(320)) }
                            edited = nil
                        }.buttonStyle(.borderedProminent)
                    }
                }.frame(width: 340).padding(18)
            }
    }
    func row(_ item: BreakPoint) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.label).font(.headline).lineLimit(1)
                Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(
                    Color.lpMuted)
                Spacer()
                if let t = item.until {
                    Label(t.formatted(date: .omitted, time: .shortened), systemImage: "bell").font(.caption)
                        .foregroundStyle(Color.lpGreen)
                }
                if item.finished != nil { Text("间隔 \(item.elapsed()) 分钟").font(.caption) }
                if !item.bundle.isEmpty { Button("回到应用") { book.resume(item) } }
                Menu("更多") {
                    Button("编辑下一步…") {
                        draft = item.note
                        edited = item
                    }
                    if item.finished == nil {
                        Button("标为完成") {
                            book.change(item) {
                                $0.finished = Date()
                                $0.until = nil
                            }
                        }
                        ForEach([5, 15, 30, 60], id: \.self) { m in
                            Button("\(m) 分钟后提醒") {
                                book.change(item) { $0.until = Date().addingTimeInterval(Double(m * 60)) }
                            }
                        }
                        if item.until != nil { Button("取消提醒") { book.change(item) { $0.until = nil } } }
                    } else {
                        Button("重新待办") { book.change(item) { $0.finished = nil } }
                    }
                    Divider()
                    Button("移除", role: .destructive) { book.forget(item) }
                }.fixedSize()
            }
            if !item.note.isEmpty { Text(item.note).textSelection(.enabled) }
            if !item.selection.isEmpty {
                Text(item.selection).font(.callout).foregroundStyle(Color.lpMuted).textSelection(.enabled)
                    .lineLimit(5)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).sheetCard()
    }
}
