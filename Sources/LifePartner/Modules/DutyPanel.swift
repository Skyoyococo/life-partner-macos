import AppKit
import BuddyCore
import SwiftUI

struct DutyPanel: View {
    @ObservedObject var duty: DutyCenter
    @ObservedObject var modules: ModuleManager
    init(duty: DutyCenter) {
        self.duty = duty
        self.modules = duty.app.modules
    }
    @ShotState private var targetApps: [String: String] = [:]
    private var hookControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("接入本机工具").font(.headline)
            HStack {
                ForEach([DutyAgent.codex, .claude], id: \.rawValue) { agent in
                    Menu(agent.title) {
                        Button("连接并合并事件配置…") { duty.configure(agent, install: true) }
                        Button("复制配置片段") { duty.configure(agent, install: true, copy: true) }
                        Button("移除本工具的事件配置…") { duty.configure(agent, install: false) }
                    }
                }
                Button("复制编译示例") { duty.copyBuild() }
            }
            Text("需支持本地 Hooks。首次连接会询问是否修改配置，Codex 还需在客户端复核。关闭接收不会删除已配置的钩子。")
                .font(.caption).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
            Toggle("Codex 优先尝试在已运行的客户端打开对应会话", isOn: $duty.jumpToCodex)
            Picker("其他任务定位到", selection: $duty.target) {
                Text("默认应用").tag("")
                ForEach(targetApps.sorted(by: { $0.value < $1.value }), id: \.key) { pair in
                    Text(pair.value).tag(pair.key)
                }
                if !duty.target.isEmpty, targetApps[duty.target] == nil { Text("应用未运行").tag(duty.target) }
            }
        }.sheetCard().onAppear {
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                if let key = app.bundleIdentifier, key != Bundle.main.bundleIdentifier {
                    targetApps[key] = app.localizedName ?? key
                }
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle("小青值班", "bell.badge", "本机接收状态 · 不保存对话、代码和提示词")
                if modules.allows(.quota) {
                    Button("额度管家") { duty.app.toolbox.run("quota") }
                }
                Toggle("接收事件", isOn: Binding(get: { duty.listening }, set: { duty.setListening($0) })).toggleStyle(
                    .switch)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        Text("\(duty.board.waiting.count) 项等你 · \(duty.board.active) 项在跑").font(.headline)
                        Spacer()
                        Menu("模拟任务") {
                            ForEach(DutyPhase.allCases, id: \.rawValue) { phase in
                                Button(phase.title) { duty.demo(phase) }
                            }
                        }.fixedSize()
                    }
                    if duty.board.items.isEmpty {
                        HStack(spacing: 12) {
                            Image(systemName: "moon.zzz.fill").font(.title).foregroundStyle(Color.lpGreen)
                            Text("现在不用管我。有任务等你确认时，我会来叫你。").font(.callout)
                            Spacer()
                        }.padding(.vertical, 9).sheetCard()
                    } else {
                        ForEach(duty.board.items) { item in
                            HStack {
                                Image(systemName: item.pulse.phase.icon).foregroundStyle(Color.lpGreen)
                                Text(item.title).fontWeight(.medium)
                                Text(item.pulse.phase.title).font(.callout)
                                Text(Dates.time(item.since)).font(.caption).foregroundStyle(Color.lpMuted)
                                Spacer()
                                Button("定位") { _ = duty.focus(item.id) }
                                Button {
                                    duty.forget(item.id)
                                } label: {
                                    Image(systemName: "xmark.circle")
                                }.buttonStyle(.plain).help("从列表移除，不中断任务")
                            }.sheetCard()
                        }
                    }
                    HStack(spacing: 16) {
                        Toggle("任务完成也提醒", isOn: $duty.completed)
                        Toggle("失败提醒", isOn: $duty.failed)
                        Spacer()
                        Toggle("本次静默", isOn: $duty.quiet)
                    }.sheetCard()
                    TaskAwakeView(power: duty.power, modules: duty.app.modules)
                    hookControls
                }.padding(1)
            }
            Text(duty.message.isEmpty ? "任务只在本次运行保留。点「模拟任务」体验不同状态。" : duty.message)
                .font(.caption).foregroundStyle(Color.lpMuted).lineLimit(3)
        }.padding(17)
    }
}
extension DutyPhase {
    var icon: String {
        switch self {
        case .working: "hammer.fill"
        case .thinking: "ellipsis.bubble.fill"
        case .waiting: "exclamationmark.bubble.fill"
        case .failed: "xmark.octagon.fill"
        case .complete: "shippingbox.fill"
        case .ended: "moon.zzz"
        }
    }
}
