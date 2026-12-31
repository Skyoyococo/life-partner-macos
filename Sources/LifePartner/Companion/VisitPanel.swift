import BuddyCore
import SwiftUI

struct VisitPanel: View {
    @ObservedObject var model: PetVisits
    private var talk: VisitConversation { model.conversation }
    private var active: Bool { model.phase == .linked }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("桌宠串门", "person.2", "仅限可信的同一局域网。用一次性密语配对，双方确认后才能互动。")
            if active {
                together
            } else {
                HStack(spacing: 17) {
                    DressedQing(look: model.work.growth?.look ?? .plain).frame(width: 93)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.phase == .offline ? "邀请另一只小青来做客" : model.room.isEmpty ? "附近的邀请" : model.room)
                            .font(.title3.bold())
                        Text("只交换下方的固定动作。文件、键鼠控制和生活记录都不会开放给同伴。")
                            .foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }.sheetCard()
                switch model.phase {
                case .offline: offline
                case .hosting:
                    VStack(alignment: .leading, spacing: 10) {
                        Text("请让同伴在「去串门」里选择上面的房间").font(.headline)
                        HStack {
                            Text(model.invite).font(.system(size: 16, weight: .medium, design: .monospaced))
                                .minimumScaleFactor(0.7).lineLimit(1)
                            Spacer()
                            Button("复制密语") { model.copyInvite() }.disabled(model.invite.isEmpty)
                        }
                        Text("仅本次有效。请当面提供，不要发到公共群聊。").font(.callout).foregroundStyle(Color.lpMuted)
                    }.sheetCard()
                case .discovering:
                    VStack(alignment: .leading, spacing: 11) {
                        if model.options.isEmpty {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("正在查找 3 分钟内发出的邀请…")
                            }
                        } else {
                            Picker("房间", selection: $model.room) {
                                ForEach(model.options, id: \.self) { Text($0).tag($0) }
                            }
                        }
                        HStack {
                            SecureField("同伴提供的一次性密语", text: $model.typed)
                                .onChange(of: model.typed) { _, v in
                                    if v.count > 48 { model.typed = String(v.prefix(48)) }
                                }
                                .onSubmit { model.join() }
                            Button("敲门") { model.join() }
                                .disabled(
                                    VisitInvite.normalize(model.typed) == nil
                                        || !model.options.contains(model.room))
                        }
                    }.sheetCard()
                case .connecting:
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("等待连接…")
                    }.sheetCard()
                case .confirming:
                    VStack(alignment: .leading, spacing: 12) {
                        Text(talk.peerAccepted ? "同伴已确认，等你同意" : "请确认对方是你邀请的同伴").font(.headline)
                        Button(talk.selfAccepted ? "已同意，等待同伴确认" : "已核对房间，同意串门") { model.send(.accept) }
                            .buttonStyle(.borderedProminent).disabled(talk.selfAccepted || !talk.peerIntroduced)
                    }.frame(maxWidth: .infinity, alignment: .leading).sheetCard()
                case .linked: EmptyView()
                }
            }
            Spacer(minLength: 0)
            Text(model.message.isEmpty ? "每次只接待一位同伴。开启守护、Mac 睡眠或关闭模块会结束串门。" : model.message)
                .font(.callout).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
            HStack {
                if model.phase == .offline {
                    Button("本机演练") { model.practice() }
                    Text("无需联网").font(.caption).foregroundStyle(Color.lpMuted)
                } else {
                    if let until = model.until {
                        Text("至 " + until.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                            .foregroundStyle(Color.lpMuted)
                    }
                    Spacer()
                    if active { Toggle("来访气泡", isOn: $model.showGuest).controlSize(.small) }
                    Button(active ? "送客回家" : "取消邀请") { model.end() }
                }
            }
        }.padding(18)
    }
    private var offline: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.work.root == nil {
                Text("预览版可在本机演练，正式版可邀请同伴。")
            } else {
                HStack {
                    if model.devices.isEmpty {
                        Text("暂未找到可用的本地无线或有线网络。")
                        Spacer()
                    } else {
                        Picker("本机地址", selection: $model.network) {
                            ForEach(model.devices, id: \.self) {
                                Text($0.name + " · " + $0.address).tag(Optional($0))
                            }
                        }
                    }
                    Button("刷新") { model.reloadNetworks() }
                }
            }
            HStack(spacing: 12) {
                Button {
                    model.begin(host: true)
                } label: {
                    Label("我来开门", systemImage: "house").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.begin(host: false)
                } label: {
                    Label("去串门", systemImage: "figure.walk").frame(maxWidth: .infinity)
                }
            }.controlSize(.large).disabled(model.network == nil)
            Text("邀请有效期 3 分钟，确认后可互动 30 分钟。").font(.callout).foregroundStyle(Color.lpMuted)
        }.sheetCard()
    }
    private func action(_ event: VisitAction, _ title: String? = nil) -> some View {
        Button {
            model.send(event)
        } label: {
            Label(title ?? event.title, systemImage: event.icon)
        }
    }
    private var together: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                DressedQing(look: model.work.growth?.look ?? .plain).frame(width: 88).scaleEffect(x: -1, y: 1)
                VStack(spacing: 6) {
                    Text(model.simulated ? "本机演练" : model.room).font(.headline)
                    HStack {
                        Text("我")
                        Image(systemName: "heart.fill").foregroundStyle(Color.lpGreen)
                        Text("来访的小青")
                    }.foregroundStyle(Color.lpMuted)
                }.frame(maxWidth: .infinity)
                DressedQing(look: .plain).frame(width: 88)
            }.sheetCard(9)
            HStack {
                action(.wave)
                action(.water)
                action(.coffee)
                Spacer()
                action(.lunch, talk.myVote != nil && talk.peerVote != nil ? "再投一次" : "午饭投票")
                    .disabled(talk.poll && (talk.myVote == nil || talk.peerVote == nil))
            }
            if talk.poll {
                HStack {
                    if let vote = talk.myVote { Text("我选了" + vote.title).fontWeight(.medium) } else { forMeal }
                    Spacer()
                    Text(talk.peerVote.map { "同伴选了" + $0.title } ?? "等同伴投票").foregroundStyle(Color.lpGreen)
                }.sheetCard(9)
            }
            HStack {
                Image(systemName: "moon.stars").foregroundStyle(Color.lpGreen)
                if let time = model.restingUntil {
                    Text("休息到 " + time.formatted(date: .omitted, time: .shortened))
                    Spacer()
                    Button("我回来了") { model.back() }
                } else if talk.invitation {
                    Text("同伴想休息 5 分钟")
                    Spacer()
                    action(.joinBreak, "一起")
                    action(.decline)
                } else if talk.invited {
                    Text("已发出休息邀请，等待同伴回应。")
                    Spacer()
                } else {
                    Text("离开座位，活动一下")
                    Spacer()
                    action(.inviteBreak)
                }
            }.sheetCard(9)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(model.log.indices.prefix(3)), id: \.self) { i in
                    if model.log.indices.contains(i) {
                        Text(model.log[i]).foregroundStyle(i == 0 ? Color.lpGreen : Color.lpMuted).lineLimit(1)
                    }
                }
            }.font(.callout)
        }
    }
    private var forMeal: some View {
        ForEach([VisitAction.rice, .noodles, .salad], id: \.rawValue) { food in
            Button(food.title) { model.send(food) }
        }
    }
}
