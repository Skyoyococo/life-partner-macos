import AppKit
import BuddyCore
import Carbon.HIToolbox
@preconcurrency import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class PhoneBridge: NSObject, ObservableObject {
    unowned let app: AppDelegate
    var work: Workbench { app.workbench }
    private var server: PhoneServer?
    private var gate: PhoneGate?
    private var status: NSStatusItem?
    private var timer: Timer?
    private var lastLog = Date.distantPast
    private var lastRequest = Date.distantPast
    private var photo: Data?
    private var shotTask: Task<Void, Never>?
    private var shareTask: Task<Void, Never>?
    private var generation = UUID()
    private var shared: Data?
    private(set) var region: PhoneRegion?
    @Published private(set) var sharedName = ""
    @Published private(set) var fileSize = ""
    @Published private(set) var pendingShot = false
    @Published private(set) var phase: PhoneGate.Phase = .closed
    @Published private(set) var address = ""
    @Published private(set) var qr: CGImage?
    @Published private(set) var message = "服务已关闭"
    @Published private(set) var permissions: Set<PhoneAccess> = [.media]
    @Published private(set) var regionInfo = ""
    @Published var local: IPv4Address?
    var testing = false
    var tokens = [String: String]()
    @Published var hiddenDecks = Set<String>() {
        didSet { app.workbench?.defaults?.set(Array(hiddenDecks).sorted(), forKey: "phone.hiddenDecks") }
    }
    var panel: DeskPanel? { work.windows["phone"] }
    var running: Bool { server != nil }
    var peer: String { gate?.remote ?? "" }
    var active: Bool { phase == .linked && gate?.valid() == true }
    var url: String {
        guard phase == .new, let gate, !address.isEmpty else { return "" }
        return "http://" + address + "/#" + gate.fragment
    }
    var interfaces: [IPv4Address] {
        if work.root == nil { return [] }
        return IPv4Address.current().filter {
            $0.privateLAN && $0.mask != 0 && ($0.name.hasPrefix("en") || $0.name.hasPrefix("bridge"))
        }
    }
    init(_ app: AppDelegate) {
        self.app = app
        super.init()
    }
    private var previousApplication: NSRunningApplication?
    func collapse() {
        panel?.orderOut(nil)
        if let front = previousApplication, !front.isTerminated,
            NSWorkspace.shared.frontmostApplication == .current
        {
            NSApp.yieldActivation(to: front)
            front.activate()
        }
    }
    func show() {
        guard app.modules.allows(.phone) else {
            app.modules.show("phone")
            return
        }
        if let other = NSWorkspace.shared.frontmostApplication, other != .current { previousApplication = other }
        if !running, local == nil || !interfaces.contains(where: { $0 == local }) { local = interfaces.first }
        work.windows.present(
            "phone", "Life Partner · 手机遥控", 762, 602, onClose: { [weak self] in self?.stop() },
            content: {
                PhonePairView(bridge: self)
            })
    }
    func start() {
        guard app.modules.allows(.phone) else { return }
        guard !running, let local, interfaces.contains(local), !app.deskGuard.active else {
            message = "请先连接可信的家庭或个人热点网络，再刷新网卡。"
            return
        }
        do { try begin(PhoneServer(local: local)) } catch { message = "无法启用该网卡，请检查本地网络权限或重新选择。" }
    }
    #if DEBUG
        var mockBundle: String?
        var inputs = [PhoneInstruction]()
        func startTest() throws {
            precondition(work.root == nil && !running)
            testing = true
            inputs.removeAll()
            try begin(PhoneServer.testing())
        }
    #endif
    private func begin(_ server: PhoneServer) throws {
        guard PhoneHTTP.routes.allSatisfy({ PhoneServer.readAsset($0) != nil }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        generation = UUID()
        self.server = server
        gate = PhoneGate()
        phase = .new
        message = "正在准备本地连接…"
        server.ready = { [weak self, weak server] location in
            guard let self, let server, self.server === server else { return }
            address = location
            qr = ImageIOKit.qr(url, size: 540)
            message = "扫码打开浏览器，核对两端的六位数"
        }
        server.failed = { [weak self, weak server] in
            guard let self, let server, self.server === server else { return }
            stop("连接中断，请检查 Wi-Fi 和本地网络权限。")
        }
        server.large = { [weak self] address in
            guard let self else { return false }
            return active && !app.deskGuard.active && peer == address && permissions.contains(.files)
        }
        server.post = { [weak self, weak server] address, data in
            guard let self, let server, self.server === server else { return nil }
            return await receive(address, data)
        }
        let t = Timer(timeInterval: 3, target: self, selector: #selector(check), userInfo: nil, repeats: true)
        timer = t
        RunLoop.main.add(t, forMode: .common)
        for event in [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(suspended), name: event, object: nil)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(
            systemSymbolName: "iphone.radiowaves.left.and.right", accessibilityDescription: "手机遥控")
        item.button?.toolTip = "手机遥控已开启，点此管理或断开"
        item.button?.target = self
        item.button?.action = #selector(menu)
        status = item
        server.start()
    }
    @objc private func menu() {
        guard let b = status?.button else { return }
        let m = NSMenu()
        m.addItem(CommandItem(phase == .linked ? "管理已连接的手机" : "查看配对码") { [weak self] in self?.show() })
        m.addItem(CommandItem("断开并关闭服务") { [weak self] in self?.stop() })
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY), in: b)
    }
    @objc private func suspended() { stop("Mac 已进入休眠或切换用户，手机已断开。") }
    @objc private func check() {
        guard server != nil else { return }
        if !testing, let local, !interfaces.contains(local) {
            stop("网络已切换，手机已断开。")
            return
        }
        if gate?.valid() != true {
            stop("配对超时或长时间没有操作，已断开。")
            return
        }
        if let region, region.stale { region.pause() }
        if -lastRequest.timeIntervalSinceNow > 40 {
            if pendingShot { pendingShot = false }
            photo = nil
        }
    }
    func stop(_ detail: String = "服务已关闭") {
        work.buttons?.revoke()
        work.reader.disconnect()
        work.player.disconnect()
        generation = UUID()
        server?.stop()
        server = nil
        gate?.close()
        gate = nil
        shotTask?.cancel()
        shotTask = nil
        shareTask?.cancel()
        shareTask = nil
        timer?.invalidate()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = nil
        region?.stop()
        phase = .closed
        address = ""
        qr = nil
        message = detail
        tokens.removeAll()
        permissions = [.media]
        pendingShot = false
        photo = nil
        clearFile()
    }
    func confirm() {
        guard !app.deskGuard.active, gate?.confirm() == true else {
            stop("二维码已过期，请重新配对。")
            return
        }
        phase = .linked
        message = "已连接 · 10 分钟无操作或满 2 小时断开"
        status?.button?.toolTip = "已连接手机 · " + peer + " · 点此断开"
    }
    func permit(_ type: PhoneAccess, _ on: Bool) {
        guard !app.deskGuard.active else { return }
        if on {
            guard available(type) else { return }
            permissions.insert(type)
        } else {
            permissions.remove(type)
            if type == .buttons { work.buttons?.revoke() }
            if type == .reading { work.reader.disconnect() }
            if type == .player { work.player.disconnect() }
            if type == .duty { tokens.removeAll() }
            if type == .region { region?.stop() }
            if type == .files { clearFile() }
            if type == .screenshot {
                pendingShot = false
                shotTask?.cancel()
                shotTask = nil
                photo = nil
            }
        }
    }

    private func response(_ values: [String: Any] = [:]) -> Data {
        var dict = values
        dict["ok"] = true
        return Data([0]) + ((try? JSONSerialization.data(withJSONObject: dict)) ?? Data())
    }
    private func error(_ message: String) -> Data {
        Data([0]) + ((try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data())
    }
    private func sessionData() -> Data {
        guard active else { return response(["status": "pending"]) }
        var values: [String: Any] = ["status": "linked", "access": permissions.map(\.rawValue)]
        appendAdaptive(&values)
        if permissions.contains(.buttons), available(.buttons) {
            values["buttons"] = work.buttons?.published ?? []
        }
        if permissions.contains(.reading), available(.reading) {
            values["reading"] = work.reader.active ? work.reader.speed : 0
        }
        if permissions.contains(.media) { values["playerLocked"] = work.player.target != nil }
        if permissions.contains(.player), available(.player) {
            values["player"] = work.player.target?.kind.rawValue ?? "system"
        }
        if permissions.contains(.watch) {
            let monitored = app.capture.live.sessions.filter { $0.settings != nil }
            values["waiting"] = monitored.filter { !$0.paused }.count
            values["paused"] = monitored.filter(\.paused).count
            values["done"] = Int(work.activity.log.total(.watch, days: [Date()]))
        }
        if permissions.contains(.records), let day = try? app.ledger.days(ending: Date(), count: 1).first {
            values["counts"] = Kind.allCases.map(day.display)
            values["packs"] = app.packs.items.prefix(80).map(\.label)
            values["pack"] = app.packs.selected?.label ?? ""
        }
        if permissions.contains(.actions) {
            values["routines"] = work.routines.phoneList.map { ["id": $0.id, "title": $0.title] }
        }
        if permissions.contains(.files), shared != nil {
            values["file"] = sharedName
            values["size"] = fileSize
        }
        if permissions.contains(.region) { values["region"] = region?.paused == false }
        if permissions.contains(.screenshot) {
            values["shot"] = photo != nil ? "ready" : pendingShot || shotTask != nil ? "waiting" : "idle"
        }
        return response(values)
    }
    private func receive(_ ip: String, _ data: Data) async -> Data? {
        guard !app.deskGuard.active, let (nonce, item) = gate?.accept(data, from: ip) else { return nil }
        let started = generation
        defer { if started == generation { gate?.discard(nonce) } }
        if phase == .new, case .pending(let digits) = gate?.phase {
            phase = .pending(digits)
            qr = nil
            message = "请核对屏幕上的六位数，确认手机在你手中。"
            if !testing { show() }
        }
        let responseData: Data
        if let permission = item.permission, !active || !permissions.contains(permission) || !available(permission)
        {
            responseData = error("请先在 Mac 上授权「" + permission.title + "」。")
        } else if case .command(let request) = item {
            responseData = await handle(request)
        } else if case .photo(let data) = item {
            responseData = await receivePhoto(data)
        } else {
            return nil
        }
        guard generation == started, !Task.isCancelled, gate?.valid() == true,
            let encrypted = gate?.seal(responseData, for: nonce)
        else { return nil }
        if case .command(let request) = item, request.command == .disconnect {
            gate?.close()
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(180))
                if self?.generation == started { self?.stop("手机已主动断开。") }
            }
        }
        return encrypted
    }

    private func handle(_ request: PhoneInstruction) async -> Data {
        let type = request.command
        if [.hello, .state].contains(type) { return sessionData() }
        if type == .disconnect { return response() }
        guard active, !app.deskGuard.active, !app.pet.capturing, NSApp.modalWindow == nil,
            !IsSecureEventInputEnabled()
        else { return error("Mac 正忙或处于安全输入状态") }
        switch type {
        case .hello, .state, .disconnect: return response()
        case .reading, .player:
            #if DEBUG
                if testing {
                    inputs.append(request)
                    return sessionData()
                }
            #endif
            if type == .reading {
                guard work.reader.command(request.value) else { return error("请在 Mac 开启阅读权限并将鼠标放在已选浏览器上") }
            } else {
                guard work.player.selectFromPhone(request.value) else { return error("请在 Mac 打开对应的播放器，再试一次") }
            }
            return sessionData()
        case .button:
            guard let id = request.pinnedID, work.buttons?.invoke(id) == true else {
                return error("按钮失效或播放器未在前台，请在 Mac 重新框选。")
            }
            return sessionData()
        case .replay:
            return response(["lines": work.replay.tape.rows.map(\.pair)])
        case .adaptive:
            guard adaptiveAction(request) else { return error("请检查前台应用、输入状态与 Mac 授权，或取消固定布局。") }
            return response()
        case .duty:
            guard jobAction(request) else { return error("任务已变化或不可用，请刷新。") }
            return sessionData()
        case .media, .move, .tap, .scroll:
            if [.move, .tap].contains(type), panel?.isVisible == true { return error("请先在 Mac 上收起遥控面板") }
            #if DEBUG
                if testing {
                    inputs.append(request)
                    return response(["simulated": true])
                }
            #endif
            if type == .media, request.value == "play", request.option == "locked", work.player.target == nil {
                return error("锁定目标已变化，请刷新遥控器")
            }
            if type == .media, request.value == "play", work.player.target != nil {
                return work.player.toggle() ? response() : error("锁定播放器不可用，未改发给其他应用")
            }
            if type == .tap || type == .scroll || (type == .media && ["previous", "next"].contains(request.value))
            {
                work.reader.stop()
            }
            guard PhoneControls.send(request) else { return error("请检查 Mac 辅助功能权限和前台应用") }
            return response()
        case .record:
            guard -lastLog.timeIntervalSinceNow >= 0.7 else { return error("刚刚记录过一次，请稍等。") }
            do {
                let entry = try request.record(packs: app.packs)
                app.finishPendingCount()
                try app.storeRecord(entry)
                lastLog = Date()
                return sessionData()
            } catch { return self.error("记录失败，请核对金额、分类或烟包。") }
        case .readClip:
            guard let text = app.clipboard.allowedPhoneText() else { return error("剪贴板为空、受保护、已暂停或文字过长。") }
            return response(["text": text])
        case .writeClip:
            guard !app.clipboard.suspended, let value = request.value, !value.isEmpty, value.utf8.count <= 32768
            else { return error("请发送 32 KiB 以内的文字，并检查剪贴板状态。") }
            work.board.clearContents()
            return work.board.setString(value, forType: .string) ? response() : error("Mac 剪贴板不可写")
        case .routine:
            guard let id = request.value, work.routines.run(id, via: .phone) else {
                return error("无法运行，请检查组合授权和辅助功能。")
            }
            return response()
        case .requestShot:
            guard !pendingShot, shotTask == nil, -lastRequest.timeIntervalSinceNow > 4 else {
                return error("请稍等，或先在 Mac 上处理请求。")
            }
            lastRequest = Date()
            photo = nil
            pendingShot = true
            if !testing { show() }
            return sessionData()
        case .shot:
            guard let photo else { return error("主屏截图不可用，请重新请求。") }
            self.photo = nil
            return Data([1]) + photo
        case .view:
            guard let region, !region.paused, let frame = await region.frame(), self.region === region,
                permissions.contains(.region), !region.paused
            else { return error("选区已暂停，请在 Mac 上检查来源") }
            return Data([1]) + frame
        case .download:
            guard let shared, let expected = request.value, expected == sharedName else {
                return error("文件已撤回或已更换，请刷新。")
            }
            return Data([2]) + shared
        }
    }
    func processShot(allow: Bool) {
        guard pendingShot else { return }
        pendingShot = false
        guard allow, permissions.contains(.screenshot), active, !testing, !app.deskGuard.active,
            !app.pet.capturing, !IsSecureEventInputEnabled(), -lastRequest.timeIntervalSinceNow <= 40
        else { return }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            message = "请先在系统设置中允许 Life Partner 录屏。"
            return
        }
        let start = generation
        shotTask = Task { [weak self] in
            guard let self else { return }
            defer { if start == generation, !Task.isCancelled { shotTask = nil } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: true)
                guard let screen = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let mine = content.applications.filter { $0.processID == getpid() }
                guard !mine.isEmpty else { throw CocoaError(.fileNoSuchFile) }
                let filter = SCContentFilter(display: screen, excludingApplications: mine, exceptingWindows: [])
                let src = RegionSource(
                    filter: filter, area: CGRect(origin: .zero, size: screen.frame.size), window: nil)
                let cg = try await src.snapshot()
                let jpg = await Task.detached { ImageOps.data(cg, jpeg: 0.87) }.value
                try Task.checkCancellation()
                guard active, permissions.contains(.screenshot), start == generation, let jpg,
                    !IsSecureEventInputEnabled()
                else { return }
                lastRequest = Date()
                photo = jpg
                work.capture.captured()
                message = "主屏截图已准备好，手机读取一次后释放。"
            } catch { if !Task.isCancelled { message = "截图失败，请检查录屏权限。" } }
        }
    }
    private func receivePhoto(_ data: Data) async -> Data {
        let start = generation
        let png = await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let img = ImageOps.decoded(data, maximum: 14_000_000),
                let flattened = ImageOps.limited(img, longest: 3000)
            else { return nil }
            return ImageOps.data(flattened)
        }.value
        guard active, permissions.contains(.files), generation == start, !Task.isCancelled else {
            return error("文件传输已关闭")
        }
        guard let png, work.bag.store(.image(png)) else { return error("无法接收，请缩小图片或腾出桌宠背包。") }
        message = "已收到手机照片，打开桌宠背包查看。"
        app.pet.view?.react("receive")
        return response()
    }
    func offer(_ item: PocketItem) {
        guard permissions.contains(.files) else {
            message = "请先开启「照片与文件」权限。"
            return
        }
        clearFile()
        let start = generation
        shareTask = Task { [weak self] in
            do {
                let (label, data) = try await Task.detached(priority: .utility) { () throws -> (String, Data) in
                    switch item.payload {
                    case .file(let url):
                        let attrs = try url.resourceValues(forKeys: [
                            .isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey,
                        ])
                        guard url.isFileURL, attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                            let size = attrs.fileSize, size <= 12 * 1024 * 1024
                        else { throw CocoaError(.fileReadTooLarge) }
                        let f = try FileHandle(forReadingFrom: url)
                        defer { try? f.close() }
                        let bytes = try f.read(upToCount: 12 * 1024 * 1024 + 1)
                        guard let bytes, bytes.count == size else { throw CocoaError(.fileReadUnknown) }
                        return (url.lastPathComponent, bytes)
                    case .image(let bytes): return ("Life Partner.png", bytes)
                    case .link(let u): return ("链接.txt", Data(u.absoluteString.utf8))
                    case .text(let s): return ("小青的文本.txt", Data(s.utf8))
                    }
                }.value
                guard !Task.isCancelled, let self, generation == start, permissions.contains(.files) else {
                    return
                }
                guard !data.isEmpty, data.count <= 12 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
                sharedName = String(label.filter { !$0.isNewline && $0 != "/" }.suffix(140))
                shared = data
                fileSize = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                message = "配对手机可下载这份文件，可随时撤回。"
            } catch { if !Task.isCancelled { self?.message = "请选择不超过 12 MiB 的单个本机文件，暂不支持目录和链接文件。" } }
        }
    }
    func clearFile() {
        shareTask?.cancel()
        shareTask = nil
        shared = nil
        sharedName = ""
        fileSize = ""
    }
    func offerFile() {
        let chooser = NSOpenPanel()
        chooser.title = "选一份文件发到配对手机 · 最大 12 MiB"
        chooser.canChooseDirectories = false
        chooser.allowsMultipleSelection = false
        guard chooser.runModal() == .OK, let url = chooser.url else { return }
        offer(PocketItem(payload: .file(url)))
    }
    func selectRegion() {
        guard active, permissions.contains(.region), !app.deskGuard.active else { return }
        panel?.orderOut(nil)
        app.capture.beginLive(.sharing)
    }
    func share(_ source: RegionSource) -> Bool {
        guard active, permissions.contains(.region), !app.deskGuard.active else { return false }
        region?.stop()
        let stream = PhoneRegion(self, source: source)
        region = stream
        work.capture.live.addJob(stream)
        regionInfo = stream.label
        return true
    }
    func updateRegion(_ stream: PhoneRegion, ended: Bool) {
        guard region === stream else { return }
        if ended {
            work.capture.live.removeJob(stream)
            region = nil
            regionInfo = ""
        } else {
            regionInfo = stream.label + (stream.paused ? " · 已暂停" : "")
        }
    }
}
