import AppKit
import BuddyCore
import SwiftUI

struct PhonePairView: View {
    @ObservedObject var bridge: PhoneBridge
    @ShotState var choices = [IPv4Address]()
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DeskTitle("手机遥控", "iphone.radiowaves.left.and.right", bridge.message)
                if bridge.running {
                    if bridge.active { Button("收起面板") { bridge.collapse() }.help("继续遥控，可点菜单栏手机图标重新打开") }
                    Button("断开并关闭") { bridge.stop() }.foregroundStyle(.red)
                }
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 10) {
                    Group {
                        switch bridge.phase {
                        case .closed: unpaired
                        case .new: waiting
                        case .pending(let code): confirm(code)
                        case .linked: connected
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).sheetCard(13)
                }.frame(minWidth: 279, idealWidth: 307, maxWidth: 325)
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(
                            "本次允许 · \(bridge.permissions.count)/\(PhoneAccess.allCases.filter(bridge.available).count)"
                        ).font(
                            .system(size: 15, weight: .semibold))
                        Spacer()
                        Text("断开后重置").font(.caption).foregroundStyle(Color.lpMuted)
                    }
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(PhoneAccess.allCases.filter(bridge.available)) { p in
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(p.title).font(.system(size: 13, weight: .medium))
                                        Text(p.help).foregroundStyle(Color.lpMuted).font(.system(size: 11))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer()
                                    Toggle(
                                        p.title,
                                        isOn: Binding(
                                            get: { bridge.permissions.contains(p) }, set: { bridge.permit(p, $0) })
                                    ).labelsHidden().toggleStyle(.switch).controlSize(.small)
                                }.padding(.vertical, 3)
                                if p == .buttons {
                                    Button("选择播放器按钮…") { bridge.work.plus.open(.moveButton) }.buttonStyle(
                                        .borderless)
                                }
                                if p == .adaptive {
                                    Button("选择跟随的应用类型…") { bridge.openAdaptive() }.buttonStyle(.borderless)
                                }
                                if p != .actions { Divider() }
                            }
                        }.padding(.horizontal, 3)
                    }
                    .scrollIndicators(.visible)
                    if (bridge.permissions.contains(.media) || bridge.permissions.contains(.reading)
                        || bridge.permissions.contains(.pointer)
                        || bridge.permissions.contains(.buttons) || bridge.permissions.contains(.adaptive))
                        && !CGPreflightPostEventAccess()
                    {
                        Button("前往辅助功能设置…") {
                            if let url = URL(
                                string:
                                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                            ) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }.sheetCard(13)
            }
            HStack(spacing: 9) {
                Image(systemName: "lock.shield").font(.title3)
                Text("只在可信私人 Wi-Fi 使用。网页经本机 HTTP 加载，指令和内容单独加密。不要转发配对码。关闭此面板或启动离席守护会断开。").font(.caption).fixedSize(
                    horizontal: false, vertical: true)
            }.foregroundStyle(Color.lpMuted)
        }.padding(17).onAppear { choices = bridge.interfaces }
    }
    private var unpaired: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Image(systemName: "laptopcomputer").font(.system(size: 39))
                Image(systemName: "arrow.left.arrow.right").font(.title3)
                Image(systemName: "iphone").font(.system(size: 39))
            }.frame(maxWidth: .infinity).foregroundStyle(Color.lpGreen).padding(.vertical, 18).background(
                Color.lpMint, in: RoundedRectangle(cornerRadius: 15))
            Text("让手机变成遥控器").font(.headline)
            Text("手机和 Mac 连到同一个局域网。在这里开启服务，用手机扫码，在浏览器打开后回来核对六位数。").lineSpacing(4).foregroundStyle(Color.lpMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker("网卡", selection: $bridge.local) {
                    if choices.isEmpty { Text("未找到可用网卡").tag(nil as IPv4Address?) }
                    ForEach(choices, id: \.self) { i in Text(i.name + " · " + i.address).tag(Optional(i)) }
                }.labelsHidden().disabled(choices.isEmpty)
                Button {
                    choices = bridge.interfaces
                    bridge.local = choices.first
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
            if !bridge.sharedName.isEmpty { fileStatus }
            Button {
                bridge.start()
            } label: {
                Text("开启配对").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(bridge.local == nil)
            Text("仅此时监听所选网卡，二维码 3 分钟有效。").font(.caption).foregroundStyle(Color.lpMuted)
        }
    }
    private var waiting: some View {
        VStack(spacing: 10) {
            Text("手机扫码配对").font(.headline)
            if let qr = bridge.qr {
                Image(decorative: qr, scale: 2).interpolation(.none).resizable().scaledToFit().frame(
                    maxWidth: 237, maxHeight: 237)
                Text(bridge.address).font(.system(.callout, design: .monospaced)).foregroundStyle(Color.lpMuted)
                Text("打开后核对数字。二维码包含本次密钥，请勿分享。").font(.caption).foregroundStyle(Color.lpMuted).fixedSize(
                    horizontal: false, vertical: true)
            } else {
                ProgressView()
            }
        }
    }
    private func confirm(_ code: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "iphone.badge.checkmark").font(.system(size: 45)).foregroundStyle(Color.lpGreen)
            Text("两端数字一致吗？").font(.headline)
            Text(code).font(.system(size: 32, weight: .semibold, design: .monospaced)).tracking(3).padding(
                .vertical, 15
            ).frame(maxWidth: .infinity).background(Color.lpMint, in: RoundedRectangle(cornerRadius: 13))
            Text("请求来自 " + bridge.peer).font(.callout).foregroundStyle(Color.lpMuted)
            Text("确认后，这台手机可以使用右侧勾选的功能。").font(.callout).multilineTextAlignment(.center).fixedSize(
                horizontal: false, vertical: true)
            HStack {
                Button("拒绝") { bridge.stop("已拒绝配对，可重新生成二维码。") }
                Button("一致，允许连接") { bridge.confirm() }.buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }
    }
    private var connected: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("手机已连接", systemImage: "checkmark.circle.fill").font(.title3.bold()).foregroundStyle(
                    Color.lpGreen)
                Text(bridge.peer).monospacedDigit()
                if bridge.pendingShot {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("手机申请截取主屏幕").bold()
                        Text("允许后立刻拍摄主屏幕并发送到这台手机，不包含本应用。").font(.caption).fixedSize(
                            horizontal: false, vertical: true)
                        HStack {
                            Button("拒绝") { bridge.processShot(allow: false) }
                            Button("仅允许这次") { bridge.processShot(allow: true) }.buttonStyle(.borderedProminent)
                        }
                    }.padding(10).background(Color.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                }
                if bridge.permissions.contains(.pointer) {
                    Text("触控板使用前先点「收起面板」，避免远程误触授权开关。").font(.callout).foregroundStyle(Color.lpMuted).fixedSize(
                        horizontal: false, vertical: true)
                }
                if bridge.permissions.contains(.files) {
                    Divider()
                    if !bridge.sharedName.isEmpty { fileStatus }
                    Button("选择文件发给手机…") { bridge.offerFile() }
                    Button("打开桌宠背包") { bridge.work.openBag() }
                }
                if bridge.permissions.contains(.region) {
                    Divider()
                    if !bridge.regionInfo.isEmpty { Text(bridge.regionInfo).font(.callout) }
                    Button("框选手机可看的画面") { bridge.selectRegion() }
                    if let region = bridge.region {
                        HStack {
                            Button(region.paused ? "继续共享" : "暂停共享") {
                                if region.paused { region.resume() } else { region.pause() }
                            }
                            Button("结束共享") { region.stop() }
                        }
                    }
                }
                if bridge.permissions.contains(.player) { Button("设置播放器…") { bridge.work.player.show() } }
                if bridge.permissions.contains(.reading) { Button("设置阅读…") { bridge.work.reader.settings() } }
                if bridge.permissions.contains(.actions) { Button("管理可用组合…") { bridge.work.editRoutines() } }
                Divider()
                Text("收起后可从菜单栏手机图标管理。重新加载网页需重新配对。").font(.caption).foregroundStyle(Color.lpMuted).fixedSize(
                    horizontal: false, vertical: true)
            }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var fileStatus: some View {
        HStack {
            Image(systemName: "doc.fill")
            Text(bridge.sharedName + " · " + bridge.fileSize).font(.caption).lineLimit(2)
            Spacer()
            Button("撤回") { bridge.clearFile() }
        }
    }
}
