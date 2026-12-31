import AppKit
import BuddyCore
import Carbon.HIToolbox

extension PlaybackApp {
    var video: Bool { self == .vlc || self == .quickTime }
    private var songID: String { self == .music ? "persistent ID of current track" : "id of current track" }
    /// Fixed templates only. Track and movie identifiers are opaque results,
    /// never interpolated into executable script or persisted.
    var stateScript: String {
        let body: String
        switch self {
        case .quickTime:
            body = """
                if (count documents) is not 1 then return false
                tell front document
                    return {(name as text), (playing as boolean), (current time as real), (duration as real)}
                end tell
                """
        case .vlc:
            body =
                "return {((name of current item) as text), (playing as boolean), (current time as real), ((duration of current item) as real)}"
        case .music, .spotify:
            body = """
                if player state is stopped then return false
                return {((\(songID)) as text), (player state is playing), (player state is paused)}
                """
        }
        return program(body)
    }
    func musicScript(resume: Bool) -> String {
        guard !video else { return "return false" }
        return program(
            """
            if player state is not \(resume ? "paused" : "playing") then return false
            \(resume ? "play" : "pause")
            return true
            """)
    }
    private func program(_ body: String) -> String {
        """
        if application id "\(rawValue)" is not running then return false
        with timeout of 1 second
            tell application id "\(rawValue)"
                \(body)
            end tell
        end timeout
        """
    }
}

/// One compiled state query per actively monitored process. The original
/// PlayerLock owns target validation and native pause-only commands.
@MainActor final class PlayerSignals {
    let target: PlaybackTarget
    private let query: NSAppleScript
    init?(_ app: PlaybackApp) {
        guard let target = PlaybackTarget.resolve(app), let script = NSAppleScript(source: app.stateScript) else {
            return nil
        }
        self.target = target
        query = script
    }
    private func execute(_ script: NSAppleScript) -> NSAppleEventDescriptor? {
        guard target.valid, !IsSecureEventInputEnabled() else { return nil }
        var error: NSDictionary?
        if !script.isCompiled && !script.compileAndReturnError(&error) { return nil }
        guard target.valid else { return nil }
        let value = script.executeAndReturnError(&error)
        return error == nil && target.valid ? value : nil
    }
    func frame() -> FilmPosition? {
        guard target.kind.video, let reply = execute(query), reply.numberOfItems == 4,
            let id = reply.atIndex(1)?.stringValue, let playing = reply.atIndex(2)?.booleanValue,
            let t = reply.atIndex(3)?.doubleValue, let end = reply.atIndex(4)?.doubleValue
        else { return nil }
        return FilmPosition(id: id, playing: playing, position: t, length: end)
    }
    typealias Song = MusicHandoff.Song
    func song() -> Song? {
        guard !target.kind.video, let reply = execute(query), reply.numberOfItems == 3,
            let id = reply.atIndex(1)?.stringValue, !id.isEmpty,
            let playing = reply.atIndex(2)?.booleanValue, let paused = reply.atIndex(3)?.booleanValue,
            playing != paused
        else { return nil }
        return Song(id: id, playing: playing)
    }
    func setMusic(_ song: Song, resume: Bool) -> Bool {
        guard !target.kind.video, song.playing != resume, self.song() == song,
            let script = NSAppleScript(source: target.kind.musicScript(resume: resume))
        else { return false }
        return execute(script)?.booleanValue == true
    }
}

extension Workbench {
    /// Never control a real player in a disposable preview, while capturing,
    /// under desk guard, or while another modal question is in progress.
    var mayOperatePlayer: Bool {
        defaults != nil && !app.deskGuard.active && !app.pet.capturing && !rest.sleeping
            && NSApp.modalWindow == nil && !IsSecureEventInputEnabled()
    }
}
