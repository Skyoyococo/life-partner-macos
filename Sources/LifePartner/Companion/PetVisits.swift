import AppKit
import BuddyCore
import SwiftUI

@MainActor final class PetVisits: NSObject, CompanionSession, ObservableObject {
    enum Phase { case offline, hosting, discovering, connecting, confirming, linked }
    unowned let work: Workbench
    private var link: VisitLink?
    private var deadline: Timer?
    private var endBreak: Timer?
    private var rehearsal: VisitConversation?
    private var lastSend = Date.distantPast
    @Published var network: BuddyCore.IPv4Address?
    @Published private(set) var devices = [BuddyCore.IPv4Address]()
    @Published private(set) var phase: Phase = .offline
    @Published private(set) var conversation = VisitConversation()
    @Published private(set) var invite = ""
    @Published var typed = ""
    @Published var room = ""
    @Published private(set) var options = [String]()
    @Published private(set) var log = [String]()
    @Published var message = ""
    @Published private(set) var until: Date?
    @Published private(set) var restingUntil: Date?
    @Published var showGuest = true { didSet { if !showGuest { work.app.pet.guest.dismiss() } } }
    var simulated: Bool { rehearsal != nil }
    var activity: String? {
        switch phase {
        case .offline: nil
        case .linked: simulated ? "本地演练" : "同伴串门中"
        default: "等待配对"
        }
    }
    init(_ work: Workbench) { self.work = work }
    func show() {
        if phase == .offline { reloadNetworks() }
        work.windows.present(
            "visits", "桌宠串门", 535, 560,
            onClose: { [weak self] in
                guard let self else { return }
                if phase != .linked || simulated {
                    stop()
                    work.plus.release(.visits, self)
                }
            }
        ) { VisitPanel(model: self) }
    }
    func reloadNetworks() {
        guard phase == .offline, work.root != nil else { return }
        devices = BuddyCore.IPv4Address.current().filter {
            $0.privateLAN && $0.mask != 0 && $0.name.hasPrefix("en")
        }
        if network.map(devices.contains) != true { network = devices.first }
    }
    private var canAct: Bool {
        work.app.modules.allows(.visits) && !work.app.deskGuard.active && !work.app.pet.capturing
            && !work.rest.sleeping
    }
    func begin(host: Bool) {
        guard phase == .offline, canAct, work.root != nil, let network, let session = VisitLink(network) else {
            message = "请在正式版选择可信的局域网，检查是否已连接。"
            return
        }
        link = session
        session.failure = { [weak self] reason in self?.end(reason) }
        session.secured = { [weak self] in
            guard let self, canAct else {
                self?.stop()
                return
            }
            phase = .confirming
            invite = ""
            typed = ""
            message = "本次邀请已匹配。请当面核对房间号，双方都确认后才可互动。"
            send(.hello)
        }
        session.incoming = { [weak self] bytes in self?.receive(bytes) }
        session.found = { [weak self] values in
            guard let self, phase == .discovering else { return }
            options = values
            if !values.contains(room) { room = values.first ?? "" }
        }
        session.ready = { [weak self] _ in self?.message = "已开启一次邀请。只把下方密语交给你认识的同伴。" }
        schedule(180)
        if host {
            phase = .hosting
            message = "正在创建本地邀请…"
            room = VisitLink.roomPrefix + String(Int.random(in: 100000...999999))
            invite = VisitInvite.make()
            do { try session.host(room, passphrase: invite) } catch { end("无法创建邀请，请关闭后重新尝试。") }
        } else {
            phase = .discovering
            message = "请选择同伴展示的房间。找不到时请核对本地网络权限，访客 Wi-Fi 可能隔离设备。"
            session.discover()
        }
    }
    func copyInvite() {
        guard phase == .hosting, !invite.isEmpty else { return }
        let board = work.board
        let item = NSPasteboardItem()
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        item.setString(invite, forType: .string)
        board.prepareForNewContents(with: .currentHostOnly)
        if board.writeObjects([item]) { message = "已复制一次性密语。请私下交给同伴，用完后覆盖剪贴板。" }
    }
    func join() {
        guard canAct, phase == .discovering, let link, VisitInvite.normalize(typed) != nil, options.contains(room)
        else { return }
        do {
            try link.connect(room: room, passphrase: typed)
            typed = ""
            phase = .connecting
            message = "正在连接指定同伴…"
        } catch { end("邀请已变化，请重新查找。") }
    }
    func practice() {
        guard phase == .offline, canAct else { return }
        room = "Qing-000000"
        phase = .confirming
        rehearsal = VisitConversation()
        schedule(180)
        send(.hello)
        message = "本机演练，对面由小青扮演。没有使用局域网。"
    }
    private func partner(_ action: VisitAction) {
        guard let data = rehearsal?.packet(action) else { return }
        receive(data)
    }
    private func respond(_ data: Data) {
        guard let action = rehearsal?.receive(data) else { return }
        switch action {
        case .hello: partner(.hello)
        case .accept: partner(.accept)
        case .wave, .water, .coffee: partner(.wave)
        case .lunch: partner(.noodles)
        case .inviteBreak: partner(.joinBreak)
        default: break
        }
    }
    func send(_ action: VisitAction) {
        guard phase != .offline, canAct else { return }
        if action != .hello && action != .accept && action != .returned && !simulated {
            guard Date().timeIntervalSince(lastSend) > 0.85 else {
                message = "稍等一下再发。"
                return
            }
            lastSend = Date()
        }
        guard let data = conversation.packet(action) else { return }
        if conversation.breaking && restingUntil == nil { beginBreak() }
        if action != .hello && action != .accept { append("我 · " + action.title) }
        if simulated { respond(data) } else { link?.send(data) }
        paired()
    }
    private func receive(_ data: Data) {
        guard canAct else {
            end("设备忙，已结束串门。")
            return
        }
        guard let action = conversation.receive(data) else {
            end("消息顺序不符，已结束串门。")
            return
        }
        if action == .leave {
            end("同伴回家了。")
            return
        }
        paired()
        if action == .hello || action == .accept { return }
        if conversation.breaking && restingUntil == nil { beginBreak() }
        if action == .returned {
            endBreak?.invalidate()
            endBreak = nil
            restingUntil = nil
        }
        append("同伴 · " + action.title)
        if showGuest {
            work.app.pet.view?.react("receive")
            work.app.pet.guest.present(
                GuestCard(
                    action: action,
                    open: { [weak self] in
                        self?.work.app.pet.guest.dismiss()
                        if self?.canAct == true { self?.show() }
                    }), duration: 8)
        }
    }
    private func paired() {
        guard conversation.linked, phase != .linked else { return }
        phase = .linked
        options = []
        invite = ""
        typed = ""
        schedule(simulated ? 300 : 1800)
        message = simulated ? "本机演练 · 关闭面板即结束。" : "已停止发现同伴，串门最多 30 分钟。关闭面板可继续。"
        append("两只小青碰面啦")
    }
    private func append(_ value: String) {
        log.insert(value, at: 0)
        if log.count > 10 { log.removeLast() }
    }
    private func schedule(_ seconds: Double) {
        deadline?.invalidate()
        let deadline = Timer(
            timeInterval: seconds, target: self, selector: #selector(expire), userInfo: nil, repeats: false)
        until = Date().addingTimeInterval(seconds)
        RunLoop.main.add(deadline, forMode: .common)
        self.deadline = deadline
    }
    @objc private func expire() { end("本次邀请或串门已到期。") }
    private func beginBreak() {
        restingUntil = Date().addingTimeInterval(300)
        let event = Timer(
            timeInterval: 300, target: self, selector: #selector(back), userInfo: nil, repeats: false)
        endBreak?.invalidate()
        endBreak = event
        RunLoop.main.add(event, forMode: .common)
    }
    @objc func back() {
        guard conversation.breaking else { return }
        endBreak?.invalidate()
        endBreak = nil
        restingUntil = nil
        if canAct {
            send(.returned)
        } else {
            end()
            return
        }
        if showGuest { work.plus.notify("休息结束，欢迎回来。", from: .visits) }
    }
    func suspend() { if phase != .offline { end("已结束串门。再次互动需要重新邀请。") } }
    func end(_ text: String = "已结束。") {
        if let link, let bye = conversation.packet(.leave) { link.send(bye) }
        stop()
        message = text
        if work.windows["visits"] == nil { work.plus.release(.visits, self) }
    }
    func stop() {
        link?.stop()
        link = nil
        deadline?.invalidate()
        deadline = nil
        endBreak?.invalidate()
        endBreak = nil
        work.app.pet?.guest.dismiss()
        options = []
        room = ""
        typed = ""
        invite = ""
        log = []
        until = nil
        restingUntil = nil
        lastSend = .distantPast
        rehearsal = nil
        conversation = VisitConversation()
        phase = .offline
        network = nil
        devices = []
        if work.windows["visits"] != nil && work.app.modules.allows(.visits) { reloadNetworks() }
    }
}

@MainActor private final class GuestCard: CanvasView {
    private let event: VisitAction
    private let open: () -> Void
    init(action: VisitAction, open: @escaping () -> Void) {
        event = action
        self.open = open
        super.init(frame: NSRect(x: 0, y: 0, width: 266, height: 78))
        toolTip = "打开桌宠串门"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { open() }
    override func draw(_ dirtyRect: NSRect) {
        box(bounds, 18, NSColor(0xF5FAF2), border: NSColor(0xC6E4D4))
        QingBrand.draw(NSRect(x: 8, y: 5, width: 72, height: 66))
        text("同伴的小青", NSRect(x: 88, y: 10, width: 152, height: 22), 12, .medium, .accent)
        symbol(event.icon, NSRect(x: 86, y: 34, width: 26, height: 27), 17, .accent)
        text(event.title, NSRect(x: 119, y: 30, width: 140, height: 35), 14, .semibold, .ink)
    }
}
