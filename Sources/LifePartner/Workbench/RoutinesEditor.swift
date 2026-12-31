import AppKit
import BuddyCore
import SwiftUI

struct RoutinesEditor: View {
    @ObservedObject var center: RoutineCenter
    @ShotState private var draft: Routine
    @ShotState private var info = ""
    @ShotState private var removePrompt = false
    @ShotState private var shortcut = ""
    init(center: RoutineCenter) {
        self.center = center
        _draft = State(initialValue: center.items.first ?? Routine(title: "新组合", steps: []))
    }
    private var saved: Routine? { center.items.first { $0.id == draft.id } }
    private var status: String { info.isEmpty ? center.lastMessage : info }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                DeskTitle("组合动作", "square.stack.3d.up", "保存后可在工具箱、桌宠和快捷记录中选用")
                Button("恢复现场") {
                    center.restore()
                    info = ""
                }
                Button {
                    edit(Routine(title: "新组合", steps: []))
                } label: {
                    Label("新建", systemImage: "plus")
                }.buttonStyle(.borderedProminent)
                    .disabled(center.items.count >= Routine.cap)
            }
            HStack(alignment: .top, spacing: 13) {
                sidebar.frame(width: 180)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        TextField("给组合起个名", text: $draft.title).font(.headline).textFieldStyle(.roundedBorder)
                        Button(shortcut.isEmpty || saved == nil ? "设快捷键" : shortcut) {
                            if let item = center.app.toolbox.items.first(where: { $0.id == draft.id }) {
                                center.app.toolbox.configure(item)
                                lookupKey()
                            }
                        }.disabled(saved == nil).help("保存后设置快捷键")
                    }
                    HStack {
                        Text("按顺序执行 · \(draft.steps.count)/12").font(.callout).foregroundStyle(Color.lpMuted)
                        Spacer()
                        Menu("添加步骤") {
                            ForEach(RoutineAction.allCases) { step in
                                Button(step.title) {
                                    let index =
                                        draft.steps.last?.finalOnly == true && !step.finalOnly
                                        ? max(0, draft.steps.count - 1) : draft.steps.count
                                    draft.steps.insert(step, at: index)
                                }.disabled(step.finalOnly && draft.steps.contains(where: \.finalOnly))
                            }
                        }.fixedSize().disabled(draft.steps.count >= 12)
                    }
                    stepList
                    if draft.steps.contains(.greet) {
                        TextField("让小青说点什么", text: $draft.message).textFieldStyle(.roundedBorder)
                    }
                    if draft.steps.contains(.guardDesk) {
                        Text("使用守护快捷键 \(center.app.toolbox.title("guard")) 恢复。守护期间自动暂停剪贴板和屏幕助手。").font(.caption)
                            .foregroundStyle(Color.lpMuted)
                    }
                    if draft.steps.contains(.pausePlayer) {
                        Text("仅在前台播放器中找到明确的暂停按钮时生效，需要辅助功能权限。").font(.caption).foregroundStyle(Color.lpMuted)
                    }
                    HStack(spacing: 17) {
                        Toggle("监测完成时可选", isOn: $draft.onMatch).disabled(!draft.validForMatch)
                        Toggle("允许配对手机运行", isOn: $draft.phone).disabled(!draft.validForPhone)
                        Spacer()
                    }
                    Text(permissionText).font(.caption).foregroundStyle(Color.lpMuted).lineLimit(2)
                }.sheetCard(14)
            }
            HStack {
                Button("删除", role: .destructive) { removePrompt = true }.disabled(saved == nil)
                    .confirmationDialog("删除这个组合和绑定的快捷键？", isPresented: $removePrompt) {
                        Button("删除组合", role: .destructive) {
                            center.remove(draft.id)
                            edit(center.items.first ?? Routine(title: "新组合", steps: []))
                        }
                        Button("取消", role: .cancel) {}
                    }
                Text(status).foregroundStyle(Color.lpMuted).font(.caption).lineLimit(2)
                Spacer()
                Button("运行") {
                    if draft != saved {
                        info = "修改后请先保存"
                        return
                    }
                    center.app.workbench.windows.close("routines")
                    center.app.toolbox.run(draft.id)
                }.disabled(draft != saved)
                Button("保存组合") { save() }.buttonStyle(.borderedProminent)
            }
        }.padding(17).onAppear(perform: lookupKey).onChange(of: draft.steps) {
            if !draft.validForMatch { draft.onMatch = false }
            if !draft.validForPhone { draft.phone = false }
            info = ""
        }
    }
    private var sidebar: some View {
        VStack(spacing: 9) {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(center.items) { r in
                        Button {
                            edit(r)
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "square.stack.3d.up").foregroundStyle(Color.lpGreen)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(r.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Text("\(r.steps.count) 步 · " + center.app.toolbox.title(r.id)).foregroundStyle(
                                        Color.lpMuted
                                    ).font(.caption)
                                }
                                Spacer()
                            }.padding(10).background(
                                draft.id == r.id ? Color.lpMint : .white, in: RoundedRectangle(cornerRadius: 11))
                        }.buttonStyle(.plain)
                    }
                }
            }
            Menu("从模板新建") {
                ForEach(Routine.templates) { r in
                    Button(r.title) {
                        let title =
                            center.items.contains(where: { $0.title == r.title }) ? r.title + " 副本" : r.title
                        edit(Routine(title: title, steps: r.steps, message: r.message))
                    }
                }
            }.disabled(center.items.count >= Routine.cap)
        }
    }
    @ViewBuilder private var stepList: some View {
        if draft.steps.isEmpty {
            ContentUnavailableView("添加第一步", systemImage: "list.number", description: Text("框选或离席守护会自动排在最后。"))
        } else {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(draft.steps.indices, id: \.self) { i in
                        let action = draft.steps[i]
                        HStack(spacing: 9) {
                            Text("\(i+1)").font(.system(size: 11, weight: .semibold, design: .monospaced)).frame(
                                width: 19, height: 19
                            ).background(Color.lpMint, in: Circle())
                            Text(action.title).lineLimit(1)
                            Spacer()
                            if action.finalOnly { Text("末步").foregroundStyle(Color.lpMuted).font(.caption) }
                            Button {
                                draft.steps.swapAt(i - 1, i)
                            } label: {
                                Image(systemName: "chevron.up")
                            }.disabled(i == 0 || action.finalOnly).help("上移")
                            Button {
                                draft.steps.swapAt(i, i + 1)
                            } label: {
                                Image(systemName: "chevron.down")
                            }.disabled(i + 1 >= draft.steps.count || draft.steps[i + 1].finalOnly).help("下移")
                            Button {
                                draft.steps.remove(at: i)
                            } label: {
                                Image(systemName: "xmark")
                            }.help("移除这一步")
                        }.buttonStyle(.plain).padding(10).background(
                            Color.lpPaper, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }
    var permissionText: String {
        if let problem = draft.problem { return problem }
        if draft.validForPhone && draft.validForMatch { return "两种触发方式各自授权。仅限已配对且获准控制组合的手机。" }
        if draft.validForPhone { return "包含媒体操作，可由手机主动触发。" }
        if draft.validForMatch { return "此组合不支持手机端运行。" }
        return "含隐私、框选或设备控制等步骤，仅限在 Mac 手动运行。"
    }
    func save() {
        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let err = center.save(draft) {
            info = err
        } else {
            lookupKey()
            info = "已保存，桌宠的动作菜单也会同步更新。"
        }
    }
    func edit(_ r: Routine) {
        draft = r
        info = ""
        lookupKey()
    }
    func lookupKey() { shortcut = center.app.toolbox.title(draft.id) }
}
