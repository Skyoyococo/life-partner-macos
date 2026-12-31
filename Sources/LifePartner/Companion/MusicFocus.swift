import AppKit
import BuddyCore
import SwiftUI

/// A single viewing session. There is no background "resume" command.
@MainActor final class MusicFocus: ObservableObject, CompanionSession {
    enum Phase { case off, waiting, paused, offer }
    unowned let work: Workbench
    @Published var video: PlaybackApp = .quickTime
    @Published var audio: PlaybackApp = .music
    @Published var message = ""
    @Published private(set) var phase: Phase = .off
    private var saved: MusicHandoff?
    private var music: PlayerSignals?
    private var movie: PlayerSignals?
    private var job: Task<Void, Never>?
    private var epoch = UUID()
    private var seenPause = 0
    private var offeredAt = Date.distantPast
    var activity: String? {
        switch phase {
        case .off: nil
        case .waiting: "等待视频开始"
        case .paused: "已暂停音乐"
        case .offer: "等待你确认"
        }
    }
    init(_ work: Workbench) { self.work = work }
    func show() {
        work.windows.present(
            "musicFocus", "媒体协调", 486, 332, peek: true,
            onClose: { [weak self] in
                guard let self else { return }
                if phase == .offer { stop() }
                work.plus.release(.musicFocus, self)
            }
        ) { MusicFocusPanel(focus: self) }
    }
    func start() {
        guard phase == .off, work.app.modules.allows(.musicFocus), work.mayOperatePlayer else {
            message = "请在正式应用里退出守护、休息或截屏后重试。"
            return
        }
        guard let movie = PlayerSignals(video), let music = PlayerSignals(audio), movie.frame() != nil else {
            message = "请先打开指定的两个播放器并允许自动化，QuickTime 限一个有时长的文稿。"
            return
        }
        self.movie = movie
        self.music = music
        epoch = UUID()
        let id = epoch
        phase = .waiting
        message = "视频开始时会检查音乐是否正在播放。可以关闭面板。"
        job = Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(28800)
            while !Task.isCancelled, let self, id == epoch {
                guard work.mayOperatePlayer, ContinuousClock.now < deadline else {
                    end("监测已结束。")
                    return
                }
                step()
                if id != epoch { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }
    private func step() {
        guard let music, let movie else {
            stop()
            return
        }
        let frame = movie.frame()
        let route = work.sound.routeIdentity
        if phase == .waiting {
            guard let frame else {
                end("视频播放器不可用，未操作音乐。")
                return
            }
            guard frame.playing else { return }
            guard let route, let original = music.song(), original.playing else {
                end("音乐未播放或状态不可用，保持原状。")
                return
            }
            guard work.mayOperatePlayer, route == work.sound.routeIdentity,
                let grant = MusicHandoff(
                    pausedByUs: music.setMusic(original, resume: false), original: original, route: route)
            else {
                end("无法暂停，请检查自动化权限或播放状态。")
                return
            }
            saved = grant
            phase = .paused
            message = "已暂停 \(audio.label)。视频停止后会先问你。"
            return
        }
        guard let saved, saved.permits(music.song(), route: route) else {
            end("歌曲、播放状态或声音输出已变化。已取消恢复。")
            return
        }
        if phase == .offer {
            if frame?.playing == true || -offeredAt.timeIntervalSinceNow > 90 {
                end("已取消恢复，音乐保持原状。", notify: false)
            }
            return
        }
        if frame?.playing == true {
            seenPause = 0
            return
        }
        seenPause += 1
        guard !movie.target.valid || seenPause >= 3 || (frame?.remaining ?? 9) <= 1.2 else { return }
        guard frame != nil || !movie.target.valid else {
            end("无法核实视频状态，音乐保持暂停。")
            return
        }
        phase = .offer
        offeredAt = Date()
        message = "视频已停止。继续播放刚才的歌曲吗？90 秒内未确认将保持暂停。"
        show()
    }
    func resume() {
        guard phase == .offer, -offeredAt.timeIntervalSinceNow <= 90, work.mayOperatePlayer, let saved, let music,
            let movie,
            !movie.target.valid || movie.frame()?.playing == false, let track = music.song(),
            saved.permits(track, route: work.sound.routeIdentity), music.setMusic(track, resume: true)
        else {
            end("播放器、歌曲或声音输出已变化，未恢复播放。")
            return
        }
        end("已继续播放。", notify: false)
    }
    func stop() {
        epoch = UUID()
        job?.cancel()
        job = nil
        phase = .off
        music = nil
        movie = nil
        saved = nil
        seenPause = 0
    }
    func suspend() { if phase != .off { end("设备状态变化，协调已结束，音乐保持原状。", notify: false) } }
    func end(_ text: String, notify: Bool = true) {
        stop()
        message = text
        if work.windows["musicFocus"] == nil {
            if notify { work.plus.notify(text, from: .musicFocus) }
            work.plus.release(.musicFocus, self)
        }
    }
}

private struct MusicFocusPanel: View {
    @ObservedObject var focus: MusicFocus
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            DeskTitle("媒体协调", "music.note.tv", "视频开始时暂停音乐，结束后由你决定是否继续。")
            VStack(alignment: .leading, spacing: 12) {
                Picker("跟随视频", selection: $focus.video) {
                    ForEach(PlaybackApp.allCases.filter { $0.video }) { Text($0.label).tag($0) }
                }
                Picker("暂停音乐", selection: $focus.audio) {
                    ForEach(PlaybackApp.allCases.filter { !$0.video }) { Text($0.label).tag($0) }
                }
            }.disabled(focus.phase != .off).sheetCard()
            Label(focus.activity ?? "尚未开始", systemImage: focus.phase == .paused ? "pause.fill" : "music.note")
                .font(.headline).foregroundStyle(Color.lpGreen)
            let hint =
                focus.work.defaults == nil ? "预览可选择播放器。控制播放需要正式版和系统自动化权限。" : "提前打开两个播放器。只检查播放状态，不录音。首次使用可能需允许自动化。"
            Text(focus.message.isEmpty ? hint : focus.message)
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 1)
            HStack {
                Text("停止或切换设备不会自动播放。").font(.caption).foregroundStyle(Color.lpMuted)
                Spacer()
                if focus.phase == .off {
                    Button("开始协调") { focus.start() }.buttonStyle(.borderedProminent).disabled(
                        focus.work.defaults == nil)
                } else if focus.phase == .offer {
                    Button("保持暂停") { focus.end("已保持暂停。", notify: false) }
                    Button("继续播放") { focus.resume() }.buttonStyle(.borderedProminent)
                } else {
                    Button("停止协调") { focus.end("已停止。", notify: false) }
                }
            }
        }.padding(18)
    }
}
