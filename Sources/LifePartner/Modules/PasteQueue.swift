import AppKit
import BuddyCore
import Carbon.HIToolbox
import SwiftUI

/// Entries are references to the existing in-memory strings. They cannot outlive a
/// deleted clipboard entry, a history clear, or either module's off switch.
@MainActor final class PasteQueue: ObservableObject {
    unowned let app: AppDelegate
    var work: Workbench { app.workbench }
    var clips: ClipboardHistory { app.clipboard }
    @Published private(set) var history = [String]()
    @Published private(set) var items = [String]()
    @Published var collect = false
    @Published var status = ""
    private var last: String?
    init(_ app: AppDelegate) { self.app = app }
    func connect() {
        app.modules.register(
            .queue,
            state: { [weak self] in
                guard let self else { return nil }
                return !items.isEmpty ? "\(items.count) 条待粘贴" : (collect ? "正在收集" : nil)
            },
            change: { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    clips.openQueue = { [weak self] in self?.show() }
                    clips.historyChanged = { [weak self] values, added in
                        guard let self else { return }
                        if work.windows["queue"] != nil { history = values }
                        items.removeAll { !values.contains($0) }
                        if let previous = last, !values.contains(previous) { last = nil }
                        if values.isEmpty || !clips.enabled {
                            collect = false
                            status = ""
                        }
                        if let added, collect, !items.contains(added) { items.append(added) }
                    }
                } else {
                    stop()
                }
            })
    }
    func stop() {
        clips.openQueue = nil
        clips.historyChanged = { _, _ in }
        clips.endPaste()
        clear()
        history.removeAll()
        status = ""
    }
    func clear() {
        items.removeAll()
        last = nil
        collect = false
    }
    func show() {
        guard app.modules.allows(.queue), !app.deskGuard.active else { return }
        clips.close()
        clips.checkNow()
        history = clips.items
        work.windows.present(
            "queue", "Life Partner · 连续粘贴", 662, 491, peek: true,
            onClose: { [weak self] in
                self?.history.removeAll()
            }, content: { QueuePanel(queue: self) })
    }
    func add(_ text: String) {
        guard clips.items.contains(text), app.modules.allows(.queue), !items.contains(text) else { return }
        items.append(text)
    }
    func remove(_ text: String) { items.removeAll { $0 == text } }
    func move(_ i: Int, _ d: Int) {
        guard items.indices.contains(i), items.indices.contains(i + d) else { return }
        items.swapAt(i, i + d)
    }
    var canUndo: Bool { last != nil }
    func putBack() {
        guard let value = last, clips.items.contains(value) else { return }
        remove(value)
        items.insert(value, at: 0)
        last = nil
        status = "上一条已放回队首。"
    }
    func copyNext() {
        guard let first = items.first, !clips.suspended, !clips.pasting, app.modules.allows(.queue) else { return }
        clips.copy(first)
        guard clips.board.string(forType: .string) == first else { return }
        remove(first)
        last = first
        status = "已复制到系统剪贴板，可用 ⌘V 粘贴。"
    }
    func merge(_ separator: String) {
        guard !items.isEmpty, !clips.pasting, !clips.suspended else { return }
        let value = items.joined(separator: separator)
        copyText(value, to: work.board)
        status = "已合并复制，队列保留。"
    }
    func toggleCollect() {
        if !collect && !clips.enabled { clips.setEnabled(true) }
        collect.toggle()
        status = collect ? "之后复制的文字自动排到队尾，关闭面板后也会收集。" : "已停止自动入队。"
    }
    private func tip(_ text: String) {
        status = text
        if !app.pet.temporarilyHidden { app.pet.handFeedback(text, heading: "连续粘贴") }
    }
    func next() {
        guard app.modules.allows(.queue), !clips.suspended, !app.deskGuard.active, !app.pet.capturing,
            !clips.pasting, !IsSecureEventInputEnabled(), NSApp.modalWindow == nil
        else { return }
        clips.checkNow()
        guard !items.isEmpty else {
            show()
            return
        }
        guard work.root != nil, let target = NSWorkspace.shared.frontmostApplication, target != .current,
            NSApp.keyWindow == nil, let focused = TargetInput.focused(target), !TargetInput.protected(focused),
            let role = TargetInput.attribute(focused, kAXRoleAttribute) as? String,
            ![kAXMenuRole, kAXButtonRole, kAXMenuItemRole].contains(role)
        else {
            tip("请先聚焦输入框，检查辅助功能授权。")
            return
        }
        advance {
            guard let current = TargetInput.focused(target), CFEqual(current, focused),
                !TargetInput.protected(current)
            else { return false }
            return TargetInput.press(kVK_ANSI_V, flags: .maskCommand, to: target)
        }
    }
    func advance(_ deliver: () -> Bool) {
        guard let first = items.first, app.modules.allows(.queue) else { return }
        guard clips.pasteOnce(first, deliver: deliver) else {
            tip("未发送。请检查焦点，或点「只复制下一条」手动粘贴。")
            return
        }
        remove(first)
        last = first
        tip(items.isEmpty ? "队列已用完" : "下一条已就绪 · 还剩 \(items.count) 条")
    }
}

private struct QueuePanel: View {
    @ObservedObject var queue: PasteQueue
    @ShotState private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle("连续粘贴", "list.number", "点选历史，再到目标输入框按 \(queue.app.toolbox.title("pasteNext")) 逐条粘贴。")
                Spacer()
                Button(queue.collect ? "停止自动入队" : (queue.clips.enabled ? "后续复制自动入队" : "开启记录并入队")) {
                    queue.toggleCollect()
                }
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("剪贴板历史").font(.headline)
                        Spacer()
                        Button("按复制顺序加入") { for item in matches.reversed() { queue.add(item) } }.disabled(
                            matches.isEmpty)
                    }
                    TextField("搜索历史", text: $query)
                    if matches.isEmpty {
                        empty("doc.on.clipboard", queue.clips.enabled ? "暂无匹配的内容" : "开启记录后再复制文字")
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                ForEach(matches, id: \.self) { item in
                                    let added = queue.items.contains(item)
                                    Button {
                                        if added { queue.remove(item) } else { queue.add(item) }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                                                .foregroundStyle(Color.lpGreen)
                                            label(item)
                                        }.padding(8).background(
                                            added ? Color.lpMint : Color.lpPaper,
                                            in: RoundedRectangle(cornerRadius: 8))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).sheetCard()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("队列 · \(queue.items.count)").font(.headline)
                        Spacer()
                        Button("放回上一条") { queue.putBack() }.disabled(!queue.canUndo)
                        Button("清空") { queue.clear() }.disabled(
                            queue.items.isEmpty && !queue.canUndo && !queue.collect)
                    }
                    if queue.items.isEmpty {
                        empty("list.number", "按你要粘贴的顺序加入")
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 5) {
                                ForEach(Array(queue.items.enumerated()), id: \.element) { i, item in
                                    HStack(spacing: 6) {
                                        Text("\(i+1)").font(.caption.bold()).monospacedDigit().foregroundStyle(
                                            Color.lpGreen)
                                        label(item)
                                        Button {
                                            queue.move(i, -1)
                                        } label: {
                                            Image(systemName: "chevron.up")
                                        }.disabled(i == 0).help("向前")
                                        Button {
                                            queue.move(i, 1)
                                        } label: {
                                            Image(systemName: "chevron.down")
                                        }.disabled(i == queue.items.count - 1).help("向后")
                                        Button {
                                            queue.remove(item)
                                        } label: {
                                            Image(systemName: "xmark")
                                        }.help("移出队列")
                                    }.buttonStyle(.borderless).padding(9).background(
                                        i == 0 ? Color.lpMint : Color.lpPaper,
                                        in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                    HStack {
                        Button("只复制下一条") { queue.copyNext() }
                        Menu("合并复制") {
                            Button("换行分隔") { queue.merge("\n") }
                            Button("空格分隔") { queue.merge(" ") }
                            Button("制表符分隔") { queue.merge("\t") }
                            Button("不加分隔") { queue.merge("") }
                        }.fixedSize()
                    }.disabled(queue.items.isEmpty)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).sheetCard()
            }
            Text(queue.status.isEmpty ? "⌘V 保持原样。快捷粘贴需辅助功能，会尝试还原原剪贴板。仅在内存中保留队列。" : queue.status)
                .font(.caption).foregroundStyle(Color.lpMuted).lineLimit(2)
            HStack {
                if !AXIsProcessTrusted() {
                    Button("辅助功能…") {
                        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                    }
                }
                Text("在工具箱为「粘贴下一条」修改快捷键。").font(.caption).foregroundStyle(Color.lpMuted)
                Spacer()
                Button("收起面板") { queue.work.windows.close("queue") }.buttonStyle(.borderedProminent)
            }
        }.padding(17)
    }
    private var matches: [String] {
        queue.history.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
    }
    private func label(_ item: String) -> some View {
        Text(String(item.prefix(160))).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.leading).frame(
            maxWidth: .infinity, alignment: .leading)
    }
    private func empty(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: icon).font(.title)
            Text(title).font(.callout)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Color.lpMuted)
    }
}
