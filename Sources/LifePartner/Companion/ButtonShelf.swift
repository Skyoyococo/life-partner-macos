import AppKit
import BuddyCore
import SwiftUI

@MainActor final class ButtonShelf: ObservableObject, CompanionSession {
    unowned let work: Workbench
    @Published var rows = [PinnedControl]()
    @Published var message = ""
    @Published var picking = false
    private var lastAction = Date.distantPast
    #if DEBUG
        var example: UUID?
        var received: UUID?
    #endif
    init(_ work: Workbench) { self.work = work }
    var activity: String? { picking ? "选择中" : (rows.isEmpty ? nil : "本次共享 \(rows.count) 个按钮") }
    var allowed: Bool {
        work.app.modules.allows(.moveButton) && work.phone.active && work.phone.permissions.contains(.buttons)
            && !work.app.deskGuard.active
    }
    var published: [[String: Any]] {
        guard allowed else { return [] }
        #if DEBUG
            if work.phone.testing, let example {
                return [["id": example.uuidString, "title": "下一集", "active": true]]
            }
        #endif
        let current = NSWorkspace.shared.frontmostApplication
        return rows.map {
            [
                "id": $0.id.uuidString, "title": $0.label.rawValue,
                "active": $0.owner.process == current && !$0.owner.process.isTerminated,
            ]
        }
    }
    func show() {
        work.windows.present(
            "moveButton", "按钮搬家", 486, 401, peek: true,
            onClose: { [weak self] in
                guard let self else { return }
                if picking { work.capture.cancelControl() }
                work.plus.release(.moveButton, self)
            }
        ) { ButtonPanel(shelf: self, phone: self.work.phone) }
    }
    func suspend() { revoke() }
    func revoke() {
        stop()
        message = "已收回全部按钮，需要重新选择。"
        if work.windows["moveButton"] == nil { work.plus.release(.moveButton, self) }
    }
    func stop() {
        if picking { work.capture.cancelControl() }
        rows = []
        picking = false
        #if DEBUG
            example = nil
            received = nil
        #endif
    }
    func pick() {
        guard allowed, rows.count < 6, !picking, !work.app.pet.capturing, work.root != nil else { return }
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else {
            message = "请在系统设置 → 隐私与安全性 → 辅助功能中允许 Life Partner。"
            return
        }
        picking = work.capture.selectControl(hiding: work.windows["moveButton"]) { [weak self] point in
            guard let self else { return }
            picking = false
            guard let point, allowed else { return }
            guard let target = PinnedControl(at: point) else {
                message = "没有识别到受支持的按钮。请确保按钮可见，且框的中心在控件内。"
                return
            }
            guard !rows.contains(where: { CFEqual($0.button, target.button) && $0.label == target.label }) else {
                message = "这个按钮已经在手机上了。"
                return
            }
            guard rows.isEmpty || rows.allSatisfy({ CFEqual($0.owner.window, target.owner.window) }) else {
                message = "每次只共享一个窗口。请先收回旧窗口的按钮。"
                return
            }
            rows.append(target)
            message = "已加入「\(target.label.rawValue)」。请切回播放器，保持按钮可见。"
        }
    }
    func invoke(_ id: UUID) -> Bool {
        guard allowed, !picking, !work.app.pet.capturing, Date().timeIntervalSince(lastAction) > 0.35 else {
            return false
        }
        lastAction = Date()
        #if DEBUG
            if work.phone.testing {
                if example == id {
                    received = id
                    return true
                }
                return false
            }
        #endif
        guard work.root != nil, let item = rows.first(where: { $0.id == id }) else { return false }
        guard item.owner.process == NSWorkspace.shared.frontmostApplication else { return false }
        guard item.press() else {
            rows.removeAll { $0.id == id }
            message = "窗口或按钮已变化，已撤下该按键。"
            if rows.isEmpty && work.windows["moveButton"] == nil { work.plus.release(.moveButton, self) }
            return false
        }
        return true
    }
}

private struct ButtonPanel: View {
    @ObservedObject var shelf: ButtonShelf
    @ObservedObject var phone: PhoneBridge
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("按钮搬家", "rectangle.portrait.and.arrow.right", "把「下一集」「跳过片头」「字幕」等播放器按钮放进手机遥控。")
            HStack {
                Label(
                    phone.active ? "已配对" : "请先连接手机", systemImage: phone.active ? "checkmark.circle.fill" : "iphone"
                ).foregroundStyle(Color.lpGreen)
                Spacer()
                if phone.active {
                    Toggle(
                        "本次允许",
                        isOn: Binding(
                            get: { phone.permissions.contains(.buttons) }, set: { phone.permit(.buttons, $0) })
                    ).toggleStyle(.switch)
                }
                Button("手机遥控") { phone.show() }.disabled(shelf.work.root == nil && !phone.active)
            }.sheetCard()
            if shelf.work.root == nil && !phone.active {
                Label("预览只展示设置。请在正式版配对手机并允许本次共享。", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(Color.lpMuted)
            }
            HStack {
                Text("本次按钮  \(shelf.rows.count) / 6").font(.headline)
                Spacer()
                Button("框选按钮…") { shelf.pick() }.buttonStyle(.borderedProminent).disabled(
                    !shelf.allowed || shelf.rows.count >= 6 || shelf.picking)
            }
            ScrollView {
                VStack(spacing: 7) {
                    if shelf.rows.isEmpty {
                        Image(systemName: "rectangle.dashed.and.paperclip").font(.system(size: 32))
                            .foregroundStyle(Color.lpGreen).padding(.top, 21)
                        Text("先切回播放器，再框选可见的按钮。\n手机遥控的「控制」页会出现对应按键。").multilineTextAlignment(.center).frame(
                            maxWidth: .infinity
                        ).foregroundStyle(Color.lpMuted)
                    }
                    ForEach(shelf.rows) { item in
                        HStack {
                            Text(item.label.rawValue).bold()
                            Text(item.owner.process.localizedName ?? "播放器").foregroundStyle(Color.lpMuted)
                            Spacer()
                            Button("收回") { shelf.rows.removeAll { $0.id == item.id } }
                        }.sheetCard(8)
                    }
                }
            }
            HStack {
                Text(shelf.message.isEmpty ? "支持可访问的播放器按钮。切走应用暂停，窗口或按钮变化时拒绝操作。无需触控板或录屏权限。" : shelf.message).font(
                    .caption
                ).foregroundStyle(Color.lpMuted)
                Spacer()
                Button("全部收回") { shelf.revoke() }.disabled(shelf.rows.isEmpty)
            }
        }.padding(17)
    }
}
