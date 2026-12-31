import BuddyCore
import SwiftUI

struct SetupPanel: View {
    @ObservedObject var model: SetupExchange
    private var importing: Bool { model.importing }
    var body: some View {
        let summary = model.summary()
        let problem = model.problem()
        let valid = model.file.parts
        let changes = summary.filter { model.selected.contains($0.part) && $0.different }.count
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                DeskTitle("分享配置", "square.and.arrow.up", "把常用操作教给另一只小青。配置保存在本机 JSON 文件。")
                Spacer()
                Button("导入文件…") { model.choose() }
                Menu("试用示例") {
                    ForEach(SetupExample.allCases, id: \.self) { e in Button(e.rawValue) { model.example(e) } }
                }.fixedSize()
            }
            HStack(alignment: .top, spacing: 13) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(importing ? "选择要应用的部分" : "选择要导出的部分").font(.headline)
                    Divider()
                    ForEach(SetupPart.allCases, id: \.self) { part in
                        Toggle(
                            part.rawValue,
                            isOn: Binding(
                                get: { model.selected.contains(part) },
                                set: { on in
                                    if on { model.selected.insert(part) } else { model.selected.remove(part) }
                                    model.message = ""
                                })
                        ).disabled(!valid.contains(part))
                    }
                    Spacer(minLength: 5)
                    Button(importing ? "返回本机配置" : "刷新本机配置") { model.reset() }
                }.frame(width: 144, alignment: .leading).sheetCard()
                VStack(spacing: 8) {
                    HStack {
                        Text(importing ? model.source + " · 变更预览" : "本机配置").font(.headline)
                        Spacer()
                        Text(importing ? "已选 \(changes) 处变更" : "已选 \(model.selected.count) 类")
                            .foregroundStyle(Color.lpGreen).font(.callout)
                    }
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(SetupPart.allCases, id: \.self) { part in
                                let lines = summary.filter { $0.part == part }
                                if !lines.isEmpty && (importing || model.selected.contains(part)) {
                                    let edited = lines.filter(\.different)
                                    HStack {
                                        Text(part.rawValue).fontWeight(.semibold)
                                        Spacer()
                                        if importing {
                                            Text(edited.isEmpty ? "不变" : "\(edited.count) 处变更").font(.callout)
                                        }
                                    }.padding(7).foregroundStyle(Color.lpGreen)
                                        .background(
                                            model.selected.contains(part)
                                                ? Color.lpMint : Color.lpMuted.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: 8))
                                    let show = importing ? edited : lines
                                    LazyVStack(alignment: .leading, spacing: 6) {
                                        ForEach(show.indices, id: \.self) { i in
                                            let row = show[i]
                                            HStack {
                                                Text(row.title).frame(maxWidth: .infinity, alignment: .leading)
                                                if let old = row.old {
                                                    Text(old).foregroundStyle(Color.lpMuted)
                                                    Image(systemName: "arrow.right").foregroundStyle(Color.lpMuted)
                                                }
                                                Text(row.value).foregroundStyle(
                                                    row.different ? Color.lpGreen : Color.primary)
                                            }.font(.callout).padding(.horizontal, 6)
                                        }
                                    }
                                }
                            }
                            if !importing && model.selected.isEmpty {
                                Text("在左侧选择要分享的内容。").foregroundStyle(Color.lpMuted)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity).sheetCard()
            }
            Text(model.caution).font(.callout).foregroundStyle(Color.lpMuted).lineLimit(2).fixedSize(
                horizontal: false, vertical: true)
            HStack {
                Text(problem ?? model.message).font(.callout).foregroundStyle(
                    problem == nil ? Color.lpGreen : Color.orange
                ).lineLimit(3)
                Spacer()
                Button(importing ? "核对并应用…" : "导出配置…") { if importing { model.apply() } else { model.export() } }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(model.selected.isEmpty || problem != nil || (importing && changes == 0))
            }
        }.padding(18)
    }
}
