import AppKit
import BuddyCore
import SwiftUI

struct CarryPanel: View {
    @ObservedObject var model: CarryOver
    @ShotState private var confirm = false
    @ShotState private var clear = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("临时行李箱", "suitcase", "自己勾选要带过重启的内容。取回前不会恢复任何任务。")
            Picker("操作", selection: $model.restoring) {
                Text("退出前打包").tag(false)
                Text("取回行李 \(model.manifest?.parts.count ?? 0)").tag(true)
            }.labelsHidden().pickerStyle(.segmented).onChange(of: model.restoring) { _, _ in model.refresh() }
            HStack {
                if model.restoring {
                    if let expiry = model.manifest?.expires {
                        Text("到期 " + expiry.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                    }
                    Spacer()
                    Button("清空行李…", role: .destructive) { clear = true }.disabled(
                        model.manifest == nil && !model.invalid)
                } else {
                    Picker("保留", selection: $model.hours) {
                        ForEach([1, 4, 12, 24], id: \.self) { Text("\($0) 小时").tag($0) }
                    }.fixedSize()
                    Spacer()
                    Toggle("显示内容摘要", isOn: $model.revealed).controlSize(.small)
                    Button("刷新") { model.refresh() }
                }
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    if model.restoring {
                        if model.manifest == nil { empty("暂无行李，先选择要带走的内容。") }
                        ForEach(model.drafts) { d in
                            HStack {
                                Label(d.title, systemImage: "checklist").lineLimit(2)
                                Spacer()
                                Button(d.watch != nil ? "重新框选…" : d.alarm != nil ? "核对计时…" : "标为完成") {
                                    model.use(d)
                                }
                            }.sheetCard(9)
                        }
                        ForEach(model.manifest?.parts ?? []) { p in
                            row(p.id, p.kind, p.label, model.wasRestored(p.id))
                        }
                    } else {
                        if model.choices.isEmpty { empty("还没有可带走的内容。\n可以先把文件拖给小青，或打开一张贴图。") }
                        ForEach(model.choices) { c in row(c.id, c.kind, model.title(c), false) }
                    }
                }.frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(
                    model.restoring ? "取回到对应工具。剪贴板项只回历史，监测须重新框选。未完任务只取回待办摘要。" : "本机明文暂存，文件只存路径，截图与贴图合并标记。请勿勾选敏感内容。"
                ).font(.caption)
                Text(model.message.isEmpty ? "最多 32 项、共 16 MiB。到期自动清理，应用已退出则下次启动清理。" : model.message)
                    .foregroundStyle(Color.lpMuted).font(.caption).lineLimit(3)
            }.fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("已选 \(model.selected.count) 项").foregroundStyle(Color.lpGreen).fontWeight(.medium)
                Button("取消选择") { model.selected = [] }.disabled(model.selected.isEmpty)
                Spacer()
                Button(model.restoring ? "取回所选…" : "打包所选…") { confirm = true }.buttonStyle(.borderedProminent)
                    .disabled(model.selected.isEmpty)
            }
        }.padding(17)
            .alert(model.restoring ? "取回选中的内容？" : "在本机暂存选中内容？", isPresented: $confirm) {
                Button("取消", role: .cancel) {}
                Button(model.restoring ? "取回" : "确认打包") {
                    if model.restoring { model.restore() } else { model.pack() }
                }
            } message: {
                Text(
                    model.restoring
                        ? "所选图片可能直接在屏幕上显示。不会自动运行命令、开摄像头、配对手机或重新录屏。"
                        : "仅在本机保存 \(model.hours) 小时，未加密。打包会替换上一次行李。原始文件、当前剪贴板不变。")
            }
            .alert("清空已打包的临时行李？", isPresented: $clear) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) { model.clear() }
            } message: {
                Text("只清除暂存副本，已取回的内容会保留。")
            }
    }
    private func empty(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "suitcase").font(.title).foregroundStyle(Color.lpGreen)
            Text(text).multilineTextAlignment(.center).foregroundStyle(Color.lpMuted)
        }.frame(maxWidth: .infinity).padding(.vertical, 56)
    }
    private func row(_ id: UUID, _ kind: CarryManifest.Part.Kind, _ label: String, _ done: Bool) -> some View {
        HStack {
            if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.lpGreen)
            } else {
                Toggle(
                    "",
                    isOn: Binding(
                        get: { model.selected.contains(id) },
                        set: { enabled in
                            if enabled { model.selected.insert(id) } else { model.selected.remove(id) }
                        })
                ).labelsHidden().accessibilityLabel(label).disabled(
                    model.selected.count >= 32 && !model.selected.contains(id))
            }
            Text(kind.rawValue).fontWeight(.medium).frame(width: 80, alignment: .leading)
            Text(label).lineLimit(1).foregroundStyle(Color.lpMuted)
            Spacer()
        }.sheetCard(9)
    }
}
