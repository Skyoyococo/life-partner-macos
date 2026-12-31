import Foundation

public struct FilmPosition: Equatable, Sendable {
    public let id: String
    public let playing: Bool
    public let position: TimeInterval
    public let length: TimeInterval
    public init?(id: String, playing: Bool, position: TimeInterval, length: TimeInterval) {
        guard !id.isEmpty, length.isFinite, position.isFinite, position >= 0, position <= length + 2, length >= 4,
            length < 604800
        else { return nil }
        self.id = id
        self.playing = playing
        self.position = position
        self.length = length
    }
    public var remaining: Double { max(0, length - position) }
}

/// Count the tail once. Seeking to the beginning of a different movie without
/// ever observing the previous tail is ambiguous, so stop rather than guessing.
public struct EpisodeCounter: Sendable {
    public enum Step: Sendable, Equatable { case watching, between, stop, changed }
    public private(set) var remaining: Int
    private var previous: FilmPosition?
    private var between = false
    private var finished: Step?
    public init(_ count: Int) { remaining = min(8, max(1, count)) }
    public mutating func consume(_ p: FilmPosition) -> Step {
        if let finished { return finished }
        defer { previous = p }
        if let old = previous {
            let same = p.id == old.id && abs(p.length - old.length) < 2
            let wrapped = p.position < min(6, p.length * 0.4) && old.remaining < min(4, old.length * 0.4)
            if between {
                if !same || wrapped { between = false } else { return .between }
            } else if wrapped || !same {
                guard old.playing && old.remaining <= 3.5 && (wrapped || p.position <= 5) else {
                    finished = .changed
                    return .changed
                }
                remaining -= 1
                if remaining <= 0 {
                    finished = .stop
                    return .stop
                }
            }
        }
        if (p.playing || previous?.playing == true) && p.remaining <= min(1.05, p.length * 0.16) {
            remaining -= 1
            if remaining == 0 {
                finished = .stop
                return .stop
            }
            between = true
            return .between
        }
        return .watching
    }
}

/// Require a clear area and two consecutive matches. Holding the same frame
/// through multiple polls counts as a single episode.
public struct EpisodeMarker: Sendable {
    private var clear = 0
    private var matches = 0
    private var armed = false
    public init() {}
    public mutating func update(_ visible: Bool) -> Bool {
        if !visible {
            clear = min(2, clear + 1)
            matches = 0
            if clear == 2 { armed = true }
            return false
        }
        clear = 0
        guard armed else { return false }
        matches += 1
        if matches < 2 { return false }
        armed = false
        matches = 0
        return true
    }
}

/// A remote only receives the canonical label and a random, short-lived key.
/// In particular "next" on a web form and arbitrary app buttons are not media.
public enum MediaButton: String, Sendable, CaseIterable {
    case next = "下一集"
    case intro = "跳过片头"
    case outro = "跳过片尾"
    case caption = "字幕"
    case previous = "上一集"
    case mini = "画中画"
    case fullscreen = "全屏"
    case pause = "暂停"
    case play = "播放"
    case sound = "静音"
    case back = "快退"
    case forward = "快进"
    public init?(label: String, web: Bool) {
        let t = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).folding(
            options: .widthInsensitive, locale: nil)
        switch t {
        case "下一集", "next episode", "播放下一集", "play next episode": self = .next
        case "上一集", "previous episode", "播放上一集": self = .previous
        case "skip intro", "跳过片头", "跳过开场": self = .intro
        case "skip credits", "跳过片尾", "跳过字幕": self = .outro
        case "字幕", "切换字幕", "打开字幕", "关闭字幕", "subtitles", "toggle subtitles", "closed captions",
            "subtitles/closed captions (c)", "字幕 (c)":
            self = .caption
        case "画中画", "进入画中画", "picture in picture", "picture-in-picture", "enter picture in picture": self = .mini
        case "全屏", "全屏 (f)", "全屏幕", "进入全屏", "fullscreen", "full screen", "full screen (f)", "enter full screen":
            self = .fullscreen
        case "暂停", "暂停 (k)", "暂停播放", "暂停视频", "pause", "pause video", "pause (k)": self = .pause
        case "播放", "播放视频", "播放 (k)", "play", "play video", "play (k)": self = .play
        case "mute", "静音", "静音 (m)", "mute (m)": self = .sound
        case "快退", "快退 10 秒", "rewind", "go back 10 seconds": self = .back
        case "快进", "快进 10 秒", "fast forward", "go forward 10 seconds": self = .forward
        default:
            guard !web else { return nil }
            switch t {
            case "next", "下一个", "下一首": self = .next
            case "previous", "上一个", "上一首": self = .previous
            default: return nil
            }
        }
    }
}

/// Track only the song our own pause succeeded on. Observing a changed audio
/// route, a manual song change, or a manual resume permanently cancels the offer.
public struct MusicHandoff: Sendable {
    public struct Song: Sendable, Equatable {
        public let id: String
        public let playing: Bool
        public init(id: String, playing: Bool) {
            self.id = id
            self.playing = playing
        }
    }
    private let song: Song
    private let route: String
    public init?(pausedByUs: Bool, original: Song, route: String?) {
        guard original.playing, pausedByUs, !original.id.isEmpty, let route, !route.isEmpty else { return nil }
        self.song = original
        self.route = route
    }
    public func permits(_ item: Song?, route: String?) -> Bool {
        guard let item, !item.playing, item.id == song.id, route == self.route else { return false }
        return true
    }
}
