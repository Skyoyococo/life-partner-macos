import BuddyCore
import SwiftUI

struct KeepButton: View {
    @ObservedObject var modules: ModuleManager
    let source: MemorySource
    let value: String
    var body: some View {
        if modules.allows(.memory) {
            Button {
                modules.app.workbench.memory.remember(value, source)
            } label: {
                Image(systemName: "tray.and.arrow.down").foregroundStyle(Color.lpGreen)
            }
            .buttonStyle(.borderless).help("保存到私人记忆…").accessibilityLabel("保存到私人记忆").disabled(value.isEmpty)
        }
    }
}

struct JournalView: View {
    @ObservedObject var session: JournalSession
    @ObservedObject var modules: ModuleManager
    @ShotState private var deleting: MemoryNote?
    @ShotState private var clear = false
    @FocusState private var focus: Bool
    var temp: Bool { session.request.temporary }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle("私人记忆", "books.vertical", "主动保存的文字与附图 · 本机明文存储")
                Spacer()
                if modules.allows(.clipboard) {
                    Button("从剪贴板…") { session.work.memory.fromClipboard() }
                }
                Button("写一条") { session.editor = MemoryNote("", body: "") }.buttonStyle(.borderedProminent)
            }
            HStack(spacing: 10) {
                Picker("范围", selection: $session.request.temporary) {
                    Text("已保存").tag(false)
                    Text("临时查找").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 186)
                TextField("搜索中文、英文或标签", text: $session.request.query).focused($focus)
                if !session.request.query.isEmpty {
                    Button {
                        session.request.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain).help("清除搜索")
                }
                Button {
                    session.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }.help("重新读取")
            }
            HStack {
                Picker("来源", selection: $session.request.source) {
                    Text("全部来源").tag(MemorySource?.none)
                    ForEach(MemorySource.allCases) { s in Text(s.title).tag(Optional(s)) }
                }.frame(width: 158)
                if !temp { Toggle("仅看置顶", isOn: $session.request.pin) }
                Toggle("近 7 天", isOn: $session.request.recent)
                Spacer()
                Text(temp ? "匹配 \(session.total) 条" : "已保存 \(session.total) / \(MemoryIndex.limit)").font(.caption)
                    .foregroundStyle(Color.lpMuted)
                if !temp && session.total > 0 {
                    Menu {
                        Button("清空全部已保存内容…", role: .destructive) { clear = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }.fixedSize()
                }
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 7) {
                    if session.hits.isEmpty {
                        Spacer()
                        Image(systemName: "text.magnifyingglass").font(.largeTitle).foregroundStyle(Color.lpGreen)
                        Text("没有匹配的内容").font(.callout)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                ForEach(session.hits) { item in
                                    Button {
                                        session.selected = item
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack {
                                                Label(item.origin.title, systemImage: item.origin.icon).lineLimit(
                                                    1)
                                                if item.pinned { Image(systemName: "pin.fill") }
                                                Spacer()
                                                Text(item.date, style: .date)
                                            }.font(.caption).foregroundStyle(Color.lpMuted)
                                            Text(item.headline).fontWeight(.medium).lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                            .background(
                                                item.id == session.selected?.id ? Color.lpMint : Color.lpPaper,
                                                in: RoundedRectangle(cornerRadius: 11)
                                            )
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    HStack {
                        Button("上一页") { session.request.page -= 1 }.disabled(session.request.page == 0)
                        Spacer()
                        Text("第 \(session.request.page+1) 页").font(.caption)
                        Spacer()
                        Button("下一页") { session.request.page += 1 }.disabled(session.hits.count < MemoryIndex.page)
                    }
                }.frame(minWidth: 210, maxWidth: 260, maxHeight: .infinity).sheetCard(9)
                Group {
                    if let item = session.selected {
                        detail(item)
                    } else {
                        ContentUnavailableView(
                            temp ? "即查即用" : "把重要的几句话留下", systemImage: temp ? "magnifyingglass" : "tray",
                            description: Text(temp ? "只查本应用的数据。剪贴板、背包、字幕等内容可以手动另存。" : "写一条，或从截图取字、便签和字幕回看中保存。"))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).sheetCard(14)
            }
            Text(
                !session.message.isEmpty
                    ? session.message
                    : temp
                        ? "临时查找不写入索引。只读已启用模块，关闭面板后释放结果。"
                        : (session.fts ? "SQLite FTS5 · " : "本机查找 · ") + "多个关键词用空格分开。关闭面板后释放索引缓存。"
            )
            .font(.caption).foregroundStyle(Color.lpMuted).lineLimit(2)
        }.padding(17)
            .onAppear {
                session.refresh()
                focus = true
            }
            .onChange(of: modules.policy) { session.refreshTransient() }
            .onChange(of: session.request) { old, current in
                if old.temporary != current.temporary {
                    session.selected = nil
                    session.request.pin = false
                }
                if old.page == current.page && current.page != 0 { session.request.page = 0 }
                session.message = ""
                session.refresh(delay: old.query != current.query)
            }
            .sheet(item: $session.editor) { item in JournalEditor(session: session, item: item) }
            .alert(
                "删除这条记忆？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                presenting: deleting
            ) { note in
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) { session.update(.delete(note)) }
            } message: {
                Text($0.headline)
            }
            .alert("清空全部已保存内容？", isPresented: $clear) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) { session.update(.clear) }
            } message: {
                Text("经验和附图也会删除，此操作无法撤销。原有便签、单词本和生活账本不会改变。")
            }
    }
    private func detail(_ item: MemoryNote) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(item.origin.title, systemImage: item.origin.icon).foregroundStyle(Color.lpGreen)
                Spacer()
                Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(
                    Color.lpMuted)
                if !temp {
                    Button {
                        var pinned = item
                        pinned.pinned.toggle()
                        session.update(.save(pinned))
                    } label: {
                        Image(systemName: item.pinned ? "pin.fill" : "pin")
                    }.buttonStyle(.borderless).help(item.pinned ? "取消置顶" : "置顶")
                }
            }
            if !item.title.isEmpty { Text(item.title).font(.headline).textSelection(.enabled).lineLimit(3) }
            if !item.tags.isEmpty { Text(item.tags).font(.callout).foregroundStyle(Color.lpGreen).lineLimit(2) }
            Divider()
            ScrollView {
                Text(item.body).textSelection(.enabled).font(.system(size: 14)).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("复制") {
                    copyText(item.body, to: session.work.board)
                    session.message = "已复制正文。"
                }
                if modules.allows(.language) && item.body.count < 8000 {
                    Button("翻译") { session.app.language.show(item.body) }
                }
                Spacer()
                if temp {
                    Button("另存为记忆…") {
                        session.editor = MemoryNote(item.title, body: item.body, origin: item.origin)
                    }.buttonStyle(.borderedProminent)
                } else {
                    if item.origin == .solution {
                        Button("查看经验…") {
                            guard modules.allows(.solutions) else {
                                modules.show("solutions")
                                return
                            }
                            (session.work.plus.resolve(.solutions) as? Solutions)?.openSaved(item)
                        }
                    } else {
                        Button("编辑") { session.editor = item }
                    }
                    Button {
                        deleting = item
                    } label: {
                        Image(systemName: "trash")
                    }.help("删除")
                }
            }.disabled(session.saving)
        }
    }
}
private struct JournalEditor: View {
    @ObservedObject var session: JournalSession
    @ShotState var item: MemoryNote
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("保存到私人记忆 · " + item.origin.title, systemImage: item.origin.icon).font(.headline)
            TextField("标题（可选）", text: $item.title)
            TextEditor(text: $item.body).font(.system(size: 14)).scrollContentBackground(.hidden).sheetCard()
                .frame(minHeight: 180)
            TextField("标签，例如 代码 报销 旅行", text: $item.tags)
            HStack {
                Toggle("置顶", isOn: $item.pinned)
                Spacer()
                Text("\(item.body.utf8.count) / 32768 B").font(.caption).foregroundStyle(Color.lpMuted)
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    if !session.hits.contains(where: { $0.id == item.id }) { item.date = Date() }
                    session.update(.save(item))
                }.buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command).disabled(
                    !item.valid || session.saving)
            }
            Text(session.message.isEmpty ? "确认后保存在本机。请勿在这里存放密码或验证码。" : session.message).font(.caption)
                .foregroundStyle(Color.lpMuted)
        }.frame(width: 440, height: 350).padding(18).interactiveDismissDisabled(session.saving)
    }
}
