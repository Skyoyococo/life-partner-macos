import AppKit
import BuddyCore
import Carbon.HIToolbox
import SwiftUI

enum PlaybackApp: String, CaseIterable, Identifiable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"
    case quickTime = "com.apple.QuickTimePlayerX"
    case vlc = "org.videolan.vlc"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .music: "音乐"
        case .spotify: "Spotify"
        case .quickTime: "QuickTime Player"
        case .vlc: "VLC"
        }
    }
    @MainActor var running: NSRunningApplication? {
        let rows = NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).filter {
            !$0.isTerminated
        }
        return rows.count == 1 ? rows.first : nil
    }
    /// Only these literal commands can go to the four supported applications. No remote text is interpolated.
    func script(pauseOnly: Bool) -> String {
        let command: String
        switch self {
        case .music, .spotify:
            command = pauseOnly ? "if player state is playing then pause" : "playpause"
        case .quickTime:
            command = """
                if (count documents) is not 1 then return false
                tell front document
                    if playing then
                        pause
                    \(pauseOnly ? "" : "else\n                    play")
                    end if
                end tell
                """
        case .vlc:
            command = pauseOnly ? "if playing then play" : "play"
        }
        return """
            if application id "\(rawValue)" is not running then return false
            with timeout of 2 seconds
                tell application id "\(rawValue)"
                    \(command)
                    return true
                end tell
            end timeout
            """
    }
}

/// A lock is on a specific process, not on the next instance with the same app name.
@MainActor struct PlaybackTarget: Equatable {
    let kind: PlaybackApp
    let process: NSRunningApplication
    static func resolve(_ app: PlaybackApp) -> PlaybackTarget? {
        guard let process = app.running else { return nil }
        return PlaybackTarget(kind: app, process: process)
    }
    var valid: Bool {
        !process.isTerminated && process.bundleIdentifier == kind.rawValue && kind.running == process
    }
    func control(pauseOnly: Bool) -> Bool {
        guard valid, !IsSecureEventInputEnabled(),
            let script = NSAppleScript(source: kind.script(pauseOnly: pauseOnly))
        else { return false }
        var error: NSDictionary?
        guard script.compileAndReturnError(&error), valid else { return false }
        let reply = script.executeAndReturnError(&error)
        return error == nil && reply.booleanValue
    }
}

@MainActor final class PlayerLock: ObservableObject {
    unowned let app: AppDelegate
    @Published private(set) var target: PlaybackTarget?
    @Published private(set) var message = ""
    private(set) var fromPhone = false
    private var sending = false
    init(_ app: AppDelegate) { self.app = app }
    func connect() {
        app.modules.register(
            .player,
            state: { [weak self] in
                guard let target = self?.target else { return nil }
                return target.valid ? "锁定 " + target.kind.label : "目标已退出"
            }, change: { [weak self] on in if !on { self?.unlock() } })
    }
    func unlock() {
        target = nil
        fromPhone = false
        message = ""
    }
    func disconnect() { if fromPhone { unlock() } }
    @discardableResult func lock(_ kind: PlaybackApp, remote: Bool = false) -> Bool {
        guard app.modules.allows(.player), let current = PlaybackTarget.resolve(kind) else {
            message = "请先打开一个「" + kind.label + "」实例。原有选择已保留。"
            return false
        }
        target = current
        fromPhone = remote
        message = ""
        return true
    }
    func selectFromPhone(_ value: String?) -> Bool {
        guard app.modules.allows(.player), let value else { return false }
        if value == "system" {
            unlock()
            return true
        }
        guard let kind = PlaybackApp(rawValue: value) else { return false }
        return lock(kind, remote: true)
    }
    func toggle() -> Bool {
        guard !sending, let target, app.modules.allows(.player), app.workbench.defaults != nil else {
            return false
        }
        sending = true
        defer { sending = false }
        let ok = target.control(pauseOnly: false)
        message = ok ? "" : "目标已退出、文稿不唯一或缺少自动化许可。未转发给其他播放器。"
        return ok
    }
    func show() {
        app.workbench.windows.present("player", "锁定播放器", 480, 385) { PlayerPanel(lock: self) }
    }
}

private struct PlayerPanel: View {
    @ObservedObject var lock: PlayerLock
    @ShotState private var revision = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            DeskTitle("锁定播放器", "play.rectangle", "让手机的播放键只控制选中的播放器，不用切回它的窗口。")
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(PlaybackApp.allCases) { player in
                        HStack {
                            Image(systemName: lock.target?.kind == player ? "lock.fill" : "play.circle")
                                .foregroundStyle(Color.lpGreen)
                            Text(player.label)
                            Spacer()
                            if lock.target?.kind == player && lock.target?.valid == true {
                                Button("解除锁定") { lock.unlock() }
                            } else {
                                Button("锁定") { lock.lock(player) }.disabled(player.running == nil)
                            }
                        }.sheetCard(10)
                    }
                }.id(revision)
            }
            HStack {
                Button("刷新") { revision += 1 }
                Spacer()
                if lock.target != nil { Button("改用系统播放键") { lock.unlock() } }
                Button("手机遥控") { lock.app.workbench.phone.show() }
            }
            Text(lock.message.isEmpty ? "只列出支持的应用。首次操作可能需要允许自动化。QuickTime 只支持一个文稿。音量键始终调节系统音量。" : lock.message)
                .font(.caption).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
        }.padding(17)
    }
}
