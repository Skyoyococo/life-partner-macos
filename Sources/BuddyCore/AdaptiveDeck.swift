import Foundation

/// The paired phone gets a category, never the name of a foreground app or document.
public enum RemoteDeck: String, CaseIterable, Identifiable, Sendable {
    case movie, music, reader, browser, code, general
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .movie: "视频"
        case .music: "音乐"
        case .reader: "阅读"
        case .browser: "网页"
        case .code: "AI 值班"
        case .general: "通用"
        }
    }
    public var hint: String {
        switch self {
        case .movie: "IINA、QuickTime Player、VLC · 前后 10 秒"
        case .music: "音乐、Spotify · 上一首、下一首"
        case .reader: "预览、图书 · 翻页、缩放，记住读到的位置"
        case .browser: "Safari、Chrome、Edge、Firefox、Arc · 导航和切换标签"
        case .code: "Codex、Claude · 查看任务、静默，回到 Mac 处理"
        case .general: "其他应用使用基础遥控"
        }
    }
    public static func showing(_ bundle: String?, disabled: Set<String> = []) -> Self {
        let deck: Self
        switch bundle?.lowercased() {
        case "com.colliderli.iina", "org.videolan.vlc", "com.apple.quicktimeplayerx": deck = .movie
        case "com.apple.music", "com.spotify.client": deck = .music
        case "com.apple.preview", "com.apple.ibooksx": deck = .reader
        case "com.apple.safari", "com.google.chrome", "com.microsoft.edgemac", "org.mozilla.firefox",
            "company.thebrowser.browser":
            deck = .browser
        case "com.openai.codex", "com.anthropic.claudefordesktop", "com.anthropic.claude": deck = .code
        default: deck = .general
        }
        return disabled.contains(deck.rawValue) ? .general : deck
    }
    public enum Action: String, CaseIterable, Sendable {
        case earlier, later, slower, faster, normal, previous, next, smaller, bigger, bookmark, back, forward,
            prevTab, nextTab
        public var owner: RemoteDeck {
            switch self {
            case .earlier, .later, .slower, .faster, .normal: .movie
            case .previous, .next: .music
            case .smaller, .bigger, .bookmark: .reader
            case .back, .forward, .prevTab, .nextTab: .browser
            }
        }
    }
    public func accepts(_ value: String?, from expected: String?, bundle: String?) -> Bool {
        guard expected == rawValue, Self.showing(bundle) == self, let value, let action = Action(rawValue: value)
        else { return false }
        if self == .reader && (action == .next || action == .previous) { return true }
        if [.slower, .faster, .normal].contains(action) {
            return self == .movie && bundle == "com.colliderli.iina"
        }
        return action.owner == self
    }
}
