import AppKit
import BuddyCore
import IOKit.pwr_mgt
import SwiftUI

@MainActor final class EpisodeStop: ObservableObject, CompanionSession {
    unowned let work: Workbench
    enum Mode: String, CaseIterable {
        case quickTime = "QuickTime"
        case vlc = "VLC"
        case browser = "网页片尾字样"
    }
    @Published var mode: Mode = .quickTime
    @Published var episodes = 1
    @Published var sleep = false
    @Published var phrase = "下一集"
    @Published var message = ""
    @Published private(set) var active = false
    @Published private(set) var countdown = 0
    @Published private(set) var remaining = 0
    @Published private(set) var area: RegionSource?
    private var job: Task<Void, Never>?
    private var epoch = UUID()
    var activity: String? { countdown > 0 ? "睡眠倒计时" : active ? "还剩 \(remaining) 集" : nil }
    init(_ work: Workbench) { self.work = work }
    func show() {
        work.windows.present(
            "episode", "看完这一集", 500, 360, peek: true,
            onClose: { [weak self] in
                guard let self else { return }
                if countdown > 0 || !active {
                    stop()
                    work.plus.release(.episode, self)
                }
            }
        ) { EpisodePanel(item: self) }
    }
    func select() {
        guard !active, work.app.modules.allows(.screenshots) else {
            work.app.modules.show("area")
            return
        }
        work.capture.frame(for: "圈住将来会出现「下一集」的区域", hiding: work.windows["episode"]) { [weak self] _, source in
            guard let self, let source else { return }
            area = nil
            guard let pid = source.ownerPID, source.windowID != nil,
                let app = NSRunningApplication(processIdentifier: pid),
                RemoteDeck.showing(app.bundleIdentifier) == .browser
            else {
                message = "请只框选一个浏览器窗口内的区域。"
                return
            }
            area = source
            message = "已选 \(source.name)。播放期间保持同一个网页在前台。"
        }
    }
    func start() {
        guard !active, work.mayOperatePlayer, work.app.modules.allows(.episode) else {
            message = "请在正式应用里操作，退出守护、休息或截屏后重试。"
            return
        }
        if mode == .browser {
            guard work.app.modules.allows(.screenshots), let area, let pid = area.ownerPID, let id = area.windowID,
                let process = NSRunningApplication(processIdentifier: pid),
                !phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                let bound = PlayerWindow(process, sourceID: id), bound.web, bound.current
            else {
                message = "请允许辅助功能，切回框选的原网页窗口，填写片尾文字再开始。"
                return
            }
            sleep = false
            begin()
            follow(area, bound)
        } else {
            if sleep {
                let prompt = NSAlert()
                prompt.messageText = "本次看完后让 Mac 睡眠？"
                prompt.informativeText = "将先尝试暂停选中的播放器，再显示 30 秒倒计时。到时系统可能中断下载或其他工作。关闭倒计时窗口可以取消。"
                prompt.addButton(withTitle: "取消")
                prompt.addButton(withTitle: "本次允许")
                guard prompt.runModal() == .alertSecondButtonReturn else { return }
            }
            let kind: PlaybackApp = mode == .vlc ? .vlc : .quickTime
            guard let source = PlayerSignals(kind), let frame = source.frame(), frame.playing else {
                message = "请先在 \(kind.label) 播放一段有时长的视频，允许自动化。QuickTime 只打开一个文稿。"
                return
            }
            begin()
            follow(source, frame)
        }
    }
    private func begin() {
        epoch = UUID()
        active = true
        remaining = episodes
        message = "已开始。可关闭面板，在这里随时取消。"
    }
    private func follow(_ source: PlayerSignals, _ first: FilmPosition) {
        let key = epoch
        job = Task { [weak self] in
            var counter = EpisodeCounter(self?.episodes ?? 1)
            var position: FilmPosition? = first
            let limit = ContinuousClock.now + .seconds(28800)
            while !Task.isCancelled, let self, epoch == key {
                guard work.mayOperatePlayer, ContinuousClock.now < limit, let p = position else {
                    finish("播放状态不可用或已达 8 小时，已停止。")
                    return
                }
                let step = counter.consume(p)
                if remaining != counter.remaining { remaining = counter.remaining }
                switch step {
                case .changed:
                    finish("切换了视频，未操作新内容。")
                    return
                case .between: if message != "在等下一集开始…" { message = "在等下一集开始…" }
                case .watching: if message == "在等下一集开始…" { message = "下一集已开始。" }
                case .stop:
                    guard !p.playing || source.target.control(pauseOnly: true) else {
                        finish("暂停失败，已取消睡眠。")
                        return
                    }
                    if sleep { startSleepCountdown(source, p.id) } else { finish("已到片尾，已停止连播。") }
                    return
                }
                let interval: Duration = p.playing && p.remaining < 6 ? .milliseconds(450) : .seconds(2)
                position = nil
                do { try await Task.sleep(for: interval) } catch { return }
                guard epoch == key, !Task.isCancelled, work.mayOperatePlayer else {
                    if epoch == key { finish("监测已停止。") }
                    return
                }
                position = source.frame()
            }
        }
    }
    private func follow(_ source: RegionSource, _ player: PlayerWindow) {
        let key = epoch
        let word = String(phrase.prefix(60))
        job = Task { [weak self] in
            var check = EpisodeMarker()
            var detector = WatchDetector(.appears(word))
            var pixels = [UInt8]()
            var visible = false
            let limit = ContinuousClock.now + .seconds(14400)
            do {
                while !Task.isCancelled, let self, epoch == key {
                    guard work.app.modules.allows(.screenshots), work.mayOperatePlayer, player.current,
                        ContinuousClock.now < limit
                    else {
                        finish("已离开指定页面、超时或权限变化，已停止监测。")
                        return
                    }
                    let image = try await source.snapshot()
                    try Task.checkCancellation()
                    let tiny = LiveSession.sample(image)
                    if pixels != tiny {
                        let result = try await ShotScanner.shared.read(.text, image: image)
                        try Task.checkCancellation()
                        visible = detector.recognized(result.text)
                        pixels = tiny
                    }
                    if check.update(visible) {
                        remaining -= 1
                        if remaining == 0 {
                            guard work.mayOperatePlayer, player.pause() else {
                                finish("看到片尾字样，没找到唯一的暂停按钮，请手动暂停。")
                                return
                            }
                            finish("已识别片尾并按下暂停。")
                            return
                        }
                        message = "已看到片尾。等待字幕消失后再计下一集。"
                    }
                    try await Task.sleep(for: .seconds(1.4))
                }
            } catch {
                if !Task.isCancelled, self?.epoch == key { self?.finish("无法识别原窗口，已停止。") }
            }
        }
    }
    private func startSleepCountdown(_ video: PlayerSignals, _ movie: String) {
        let key = epoch
        countdown = 30
        message = "到片尾了。关闭面板或点取消，Mac 会保持唤醒。"
        show()
        work.plus.notify("即将睡眠，30 秒内可以取消。", from: .episode)
        let until = Date().addingTimeInterval(30)
        job = Task { [weak self] in
            while let self, !Task.isCancelled, epoch == key, countdown > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard epoch == key else { return }
                countdown = max(0, Int(ceil(until.timeIntervalSinceNow)))
            }
            guard let self, !Task.isCancelled, epoch == key else { return }
            guard until.timeIntervalSinceNow > -3, work.mayOperatePlayer,
                work.windows["episode"]?.isVisible == true,
                work.app.modules.allows(.episode), let current = video.frame(), !current.playing,
                current.id == movie
            else {
                finish("状态发生变化，已取消睡眠。")
                return
            }
            let service = IOPMFindPowerManagement(kIOMainPortDefault)
            guard service != 0 else {
                finish("系统未允许睡眠。")
                return
            }
            defer { IOServiceClose(service) }
            let ok = IOPMSleepSystem(service) == kIOReturnSuccess
            finish(ok ? "已请求系统睡眠。" : "系统拒绝了睡眠请求。")
        }
    }
    func stop() {
        epoch = UUID()
        job?.cancel()
        job = nil
        active = false
        countdown = 0
        remaining = 0
        area = nil
        sleep = false
    }
    func suspend() {
        let running = active
        stop()
        if running { message = "设备状态变化，已取消监测与睡眠。" }
        if work.windows["episode"] == nil { work.plus.release(.episode, self) }
    }
    func finish(_ text: String, notify: Bool = true) {
        stop()
        message = text
        if notify { work.plus.notify(text, from: .episode) }
        if work.windows["episode"] == nil { work.plus.release(.episode, self) }
    }
}

private struct EpisodePanel: View {
    @ObservedObject var item: EpisodeStop
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            DeskTitle("看完这一集", "moon.zzz", "只跟随你选定的播放器，遇到无法判断的状态就停止。")
            Picker("来源", selection: $item.mode) {
                ForEach(EpisodeStop.Mode.allCases, id: \.rawValue) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(item.active)
            VStack(alignment: .leading, spacing: 12) {
                if item.mode == .browser {
                    HStack {
                        TextField("片尾字样", text: $item.phrase)
                        Button(item.area == nil ? "框选区域…" : "重新框选…") { item.select() }.disabled(
                            item.work.defaults == nil)
                    }
                    Text("仅限前台网页视频。框选片尾才出现的文字，需先消失再出现。需要录屏和辅助功能。找不到唯一暂停键时只提醒。")
                        .font(.caption).foregroundStyle(Color.lpMuted)
                } else {
                    Toggle("暂停后倒计时 30 秒，再让 Mac 睡眠", isOn: $item.sleep)
                    Text("在播放时开启。QuickTime 仅支持单个文稿，VLC 可跟随播放列表。手动切片可能结束监测。需允许自动化。")
                        .font(.caption).foregroundStyle(Color.lpMuted)
                }
                Divider()
                Stepper("看完 \(item.episodes) 集（含本集）", value: $item.episodes, in: 1...8)
            }.disabled(item.active).sheetCard()
            if item.work.defaults == nil {
                Label("预览可调整选项。控制播放和睡眠需要正式版。", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(Color.lpMuted)
            }
            if item.active {
                Label(
                    item.countdown > 0 ? "\(item.countdown) 秒后进入睡眠" : "还剩 \(item.remaining) 集",
                    systemImage: "moon.stars.fill"
                )
                .font(.title2.bold()).foregroundStyle(Color.lpGreen)
            }
            Spacer(minLength: 1)
            HStack {
                Text(item.message.isEmpty ? "原生播放器最长 8 小时，网页最长 4 小时。" : item.message).font(.caption)
                    .foregroundStyle(Color.lpMuted)
                Spacer()
                if item.active {
                    Button(item.countdown > 0 ? "取消睡眠" : "停止") { item.finish("已取消。", notify: false) }
                } else {
                    Button("开始") { item.start() }.buttonStyle(.borderedProminent).disabled(
                        item.work.defaults == nil)
                }
            }
        }.padding(18)
    }
}
