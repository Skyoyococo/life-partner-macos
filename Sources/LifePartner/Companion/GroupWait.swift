import AppKit
import BuddyCore
import SwiftUI

@MainActor final class GroupWait: NSObject, CompanionSession, ObservableObject {
    struct Choice: Identifiable {
        let id: WaitGroup.Key
        let title: String
        let symbol: String
    }
    unowned let work: Workbench
    @Published var rows: [Choice] = []
    @Published var selected: Set<WaitGroup.Key> = []
    @Published var goal: WaitGroup.Goal = .all
    @Published var failFast = true
    @Published var minutes = 30
    @Published var filename = ""
    @Published var note = ""
    @Published private(set) var group: WaitGroup?
    private var timer: Timer?
    private var active: Bool { group != nil && group?.outcome == nil }
    var activity: String? {
        guard active, let group else { return nil }
        return "已完成 \(group.succeeded) / \(group.keys.count)"
    }
    init(_ work: Workbench) { self.work = work }
    func show() {
        refresh()
        work.windows.present(
            "groupWait", "组合等待", 505, 452,
            onClose: { [weak self] in
                guard let self else { return }
                if !active {
                    stop()
                    work.plus.release(.groupWait, self)
                }
            }
        ) { GroupWaitView(w: self) }
    }
    func available() -> [Choice] {
        var choices = work.duty.board.items.filter { $0.pulse.phase.active || $0.pulse.phase == .waiting }
            .map { Choice(id: .job($0.id), title: $0.title + " · " + $0.pulse.phase.title, symbol: "terminal") }
        for session in work.capture.live.sessions where session.settings != nil {
            choices.append(
                Choice(
                    id: .watch(session.id),
                    title: session.label + " · "
                        + (session.paused ? "已暂停" : String(session.id.uuidString.prefix(5))), symbol: "eye"))
        }
        if work.downloads.running {
            choices.append(Choice(id: .download, title: "下载收件箱 · 下一个新文件", symbol: "arrow.down.circle"))
        }
        return choices
    }
    func refresh() {
        guard !active else { return }
        group = nil
        rows = available()
        selected.formIntersection(rows.map(\.id))
    }
    func start() {
        guard !active, work.app.modules.allows(.groupWait) else { return }
        let possible = available().filter { selected.contains($0.id) }
        guard possible.count == selected.count,
            let newGroup = WaitGroup(possible.map(\.id), goal: goal, stopOnFailure: failFast)
        else {
            refresh()
            note = "请从当前任务中选择 1 到 8 项。有的任务可能已经结束。"
            return
        }
        rows = possible.map { row in
            switch row.id {
            case .job(let id):
                let name = work.duty.board.items.first { $0.id == id }?.title ?? row.title
                return Choice(id: row.id, title: name, symbol: row.symbol)
            case .download where !filename.isEmpty:
                return Choice(id: row.id, title: "下载 · " + filename, symbol: row.symbol)
            default: return row
            }
        }
        group = newGroup
        if minutes > 0 {
            let t = Timer(
                timeInterval: Double(min(1440, minutes)) * 60, target: self, selector: #selector(timeout),
                userInfo: nil, repeats: false)
            t.tolerance = 1
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        note = "可以关闭窗口继续等。原任务仍可在各自工具中管理。"
        refreshPet()
    }
    func refreshPet() {
        work.app.pet?.view?.groupProgress = active ? (group?.keys.map { group?.results[$0] } ?? []) : []
    }
    @objc func timeout() {
        guard active else { return }
        group?.expire()
        finish()
    }
    func includes(_ key: WaitGroup.Key) -> Bool { group?.observes(key) == true }
    @discardableResult func signal(_ key: WaitGroup.Key, ok: Bool) -> Bool {
        guard group?.update(key, success: ok) == true else { return false }
        if active { refreshPet() } else { finish() }
        return true
    }
    func arrival(_ names: [String]) -> Bool {
        let word = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !names.isEmpty, word.isEmpty || names.contains(where: { $0.localizedCaseInsensitiveContains(word) })
        else { return false }
        return signal(.download, ok: true)
    }
    func reconcileJobs() {
        guard let group, active else { return }
        let ids = Set(work.duty.board.items.map(\.id))
        for key in group.pending { if case .job(let id) = key, !ids.contains(id) { signal(key, ok: false) } }
    }
    private func finish() {
        timer?.invalidate()
        timer = nil
        refreshPet()
        guard let group, let result = group.outcome else { return }
        let count = "\(group.succeeded) / \(group.keys.count)"
        switch result {
        case .done: note = goal == .all ? "全部等到了！" : "有一项完成了！"
        case .timedOut: note = "等待超时，已完成 " + count
        case .incomplete: note = "有任务失败或已移除，已完成 " + count
        case .cancelled: note = "已取消组合，原任务不受影响。"
        }
        if result != .cancelled { work.plus.notify(note, from: .groupWait) }
        if work.windows["groupWait"] == nil {
            stop()
            work.plus.release(.groupWait, self)
        }
    }
    func cancel() {
        guard active else { return }
        group?.cancel()
        finish()
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        group = nil
        selected = []
        rows = []
        filename = ""
        refreshPet()
    }
}

private struct GroupWaitView: View {
    @ObservedObject var w: GroupWait
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("组合等待", "checklist", "只合并选中的完成提醒，等你确认的操作照常出现。")
            if w.group == nil {
                HStack {
                    Button("小青值班") {
                        if w.work.app.modules.allows(.duty) {
                            w.work.duty.show()
                        } else {
                            w.work.app.modules.show("duty")
                        }
                    }
                    Button("屏幕监测") {
                        if w.work.app.modules.allows(.live) {
                            w.work.capture.live.start(.watch)
                        } else {
                            w.work.app.modules.show("watch")
                        }
                    }
                    Button("下载收件箱") {
                        if w.work.app.modules.allows(.downloads) {
                            w.work.downloads.show()
                        } else {
                            w.work.app.modules.show("downloads")
                        }
                    }
                    Spacer()
                    Button("刷新") { w.refresh() }
                }
            }
            if let g = w.group {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(g.goal.rawValue).font(.headline)
                        Spacer()
                        Text(g.outcome == nil ? "还有 \(g.pending.count) 项" : w.note).font(.callout)
                    }
                    ProgressView(value: Double(g.results.count), total: Double(g.keys.count))
                        .accessibilityLabel("处理进度")
                    HStack {
                        Text(w.failFast ? "失败立即提醒" : "等到结束再提醒")
                        Spacer()
                        Text(w.minutes == 0 ? "不限时" : "超时 \(w.minutes) 分钟")
                    }.font(.caption).foregroundStyle(Color.lpMuted)
                }.sheetCard(12)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if w.rows.isEmpty {
                        Text("还没有可等的任务\n启动上面的任一工具，再点「刷新」。").padding(.top, 35).frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center).foregroundStyle(Color.lpMuted)
                    }
                    ForEach(w.rows) { row in
                        HStack {
                            if let g = w.group {
                                let state = g.results[row.id]
                                Image(
                                    systemName: state == true
                                        ? "checkmark.circle.fill"
                                        : state == false ? "exclamationmark.circle" : "circle"
                                )
                                .foregroundStyle(state == false ? Color.orange : Color.lpGreen)
                            } else {
                                Toggle(
                                    "",
                                    isOn: Binding(
                                        get: { w.selected.contains(row.id) },
                                        set: { enabled in
                                            if enabled {
                                                w.selected.insert(row.id)
                                            } else {
                                                w.selected.remove(row.id)
                                            }
                                        })
                                ).labelsHidden().accessibilityLabel(row.title).disabled(
                                    w.selected.count >= 8 && !w.selected.contains(row.id))
                            }
                            Label(row.title, systemImage: row.symbol).lineLimit(1)
                            Spacer()
                            if let g = w.group {
                                let done = g.results[row.id]
                                Text(
                                    done == true
                                        ? "已完成" : done == false ? "失败或已移除" : g.outcome == nil ? "等待中" : "未等待"
                                )
                                .font(.callout).foregroundStyle(done == true ? Color.lpGreen : Color.lpMuted)
                            }
                        }.sheetCard(9)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if w.group == nil {
                if w.selected.contains(.download) {
                    TextField("文件名包含…（留空等任意新文件）", text: $w.filename)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Picker("提醒时机", selection: $w.goal) {
                        ForEach(WaitGroup.Goal.allCases, id: \.rawValue) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    HStack {
                        Toggle("失败或移除时立即提醒", isOn: $w.failFast)
                        Spacer()
                        Picker("超时", selection: $w.minutes) {
                            ForEach([0, 5, 15, 30, 60, 120, 240], id: \.self) {
                                Text($0 == 0 ? "不限" : "\($0) 分钟").tag($0)
                            }
                        }.fixedSize()
                    }
                }.sheetCard()
            }
            HStack {
                Text(w.activity ?? (w.group == nil ? "已选 \(w.selected.count) / 8" : "本组已结束")).font(.headline)
                    .foregroundStyle(Color.lpGreen)
                Spacer()
                if w.activity != nil {
                    Button("取消组合") { w.cancel() }
                } else if w.group != nil {
                    Button("再选一组") {
                        w.note = ""
                        w.refresh()
                    }
                } else {
                    Button("开始等待") { w.start() }.disabled(w.selected.isEmpty).buttonStyle(.borderedProminent)
                }
            }
            Text(w.note.isEmpty ? "不增加截屏或轮询。各任务仍使用原来设定的频率。" : w.note).font(.caption).foregroundStyle(Color.lpMuted)
                .lineLimit(2)
        }.padding(18)
    }
}
