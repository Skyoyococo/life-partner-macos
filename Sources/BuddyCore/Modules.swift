import Foundation

/// Identifiers stay stable across app updates. A disabled parent suspends its children
/// without altering their saved choices.
public enum PartnerModule: String, CaseIterable, Identifiable, Sendable {
    case pet, wheel, duty, audio, guardDesk, gestures
    case phone, adaptive, clipboard, queue, downloads, desk, interruption
    case screenshots, live, subtitles, replay, language, images
    case pocket, games, memory, receipt, earnings, reminders, development, routines
    case dropWheel, appWheel, mouseWheel, attachment, inputRules, drawer, awake
    case volume, player, reading, countdown, quickLog, dictation
    case windowMagic, fileUse, quota, macStatus
    case requests, tutorial, timePrice, cameraScan, groupWait, episode, musicFocus, moveButton, solutions,
        contextAlerts, carryOver, growth, visits, shareSetup
    public var id: String { rawValue }
    public var introduced: String? {
        switch self {
        case .requests, .tutorial, .timePrice, .cameraScan: "4.1"
        case .groupWait, .episode, .musicFocus, .moveButton: "4.2"
        case .solutions, .contextAlerts, .carryOver: "4.3"
        case .growth, .visits, .shareSetup: "5.0"
        default: nil
        }
    }
    public static let additions = allCases.filter { $0.introduced != nil }
    public var parent: Self? {
        switch self {
        case .dropWheel, .appWheel, .mouseWheel: .wheel
        case .requests: .screenshots
        case .tutorial: .screenshots
        case .timePrice: .earnings
        case .moveButton: .phone
        case .solutions: .memory
        case .growth: .pet
        case .visits: .pet
        case .attachment: .screenshots
        case .awake: .duty
        case .volume: .pet
        case .player: .phone
        case .countdown: .routines
        case .dictation: .quickLog
        case .adaptive: .phone
        case .queue: .clipboard
        case .replay: .subtitles
        case .earnings: .receipt
        default: nil
        }
    }
    public var title: String {
        switch self {
        case .requests: "圈图提需求"
        case .tutorial: "图文教程"
        case .timePrice: "时间价签"
        case .cameraScan: "手机举屏识别"
        case .groupWait: "组合等待"
        case .episode: "看完这一集"
        case .musicFocus: "媒体协调"
        case .moveButton: "按钮搬家"
        case .solutions: "经验记忆"
        case .contextAlerts: "条件提醒"
        case .carryOver: "临时行李箱"
        case .growth: "小青养成"
        case .visits: "桌宠串门"
        case .shareSetup: "分享配置"
        case .windowMagic: "小青窗口魔法"
        case .fileUse: "文件占用查询"
        case .macStatus: "Mac 系统状态"
        case .quota: "AI 额度管家"
        case .dropWheel: "拖放轮盘"
        case .appWheel: "按应用切换轮盘"
        case .mouseWheel: "鼠标侧键与中键"
        case .attachment: "截图拖出附件"
        case .inputRules: "自动切换输入法"
        case .drawer: "边缘抽屉"
        case .awake: "任务防休眠"
        case .volume: "桌宠音量旋钮"
        case .player: "锁定播放器"
        case .reading: "自动阅读"
        case .countdown: "定时动作"
        case .quickLog: "一句话补记"
        case .dictation: "按住说话补记"
        case .pet: "桌宠与睡眠"
        case .wheel: "小青快捷轮盘"
        case .duty: "小青值班"
        case .audio: "耳机防外放"
        case .guardDesk: "离席守护"
        case .gestures: "摄像头手势"
        case .phone: "手机遥控"
        case .adaptive: "随应用换键"
        case .clipboard: "剪贴板历史"
        case .queue: "连续粘贴"
        case .downloads: "下载收件"
        case .desk: "工作现场存档"
        case .interruption: "小青帮我记仇"
        case .screenshots: "截图与贴图"
        case .live: "屏幕助手"
        case .subtitles: "双语字幕"
        case .replay: "刚才那句"
        case .language: "划词与单词本"
        case .images: "图像处理"
        case .pocket: "背包、便签与书签"
        case .games: "摸鱼小游戏"
        case .memory: "私人记忆"
        case .receipt: "打工小票"
        case .earnings: "打工结算与心愿"
        case .reminders: "生活提醒"
        case .development: "开发工具"
        case .routines: "组合动作"
        }
    }
    public static func owner(of id: String) -> Self? {
        switch id {
        case "modules": return nil
        case "requests", "tutorial", "timePrice", "cameraScan", "groupWait", "episode", "musicFocus", "moveButton",
            "solutions", "contextAlerts", "carryOver", "growth", "visits", "shareSetup":
            return Self(rawValue: id)
        case "windowMagic", "magicSettings": return .windowMagic
        case "fileUse": return .fileUse
        case "quota": return .quota
        case "volumeOptions": return .volume
        case "inputRules": return .inputRules
        case "drawer": return .drawer
        case "player": return .player
        case "reading", "readingSettings": return .reading
        case "countdown": return .countdown
        case "quickLog": return .quickLog
        case "summon", "sleep", "rest": return .pet
        case "wheel", "wheelSettings": return .wheel
        case "duty": return .duty
        case "audio": return .audio
        case "guard": return .guardDesk
        case "gestures": return .gestures
        case "phone": return .phone
        case "adaptive": return .adaptive
        case "clipboard": return .clipboard
        case "queue", "pasteNext": return .queue
        case "downloads": return .downloads
        case "desk", "saveDesk": return .desk
        case "interruptions", "pauseHere", "resumeHere": return .interruption
        case "area", "window", "full", "delay", "open", "paste", "peekShot": return .screenshots
        case "live", "watch", "gif", "sample", "ruler", "measure", "lens", "scroll": return .live
        case "subtitle": return .subtitles
        case "replay": return .replay
        case "translate", "words": return .language
        case "compare", "compress", "beautify", "table", "makeQR": return .images
        case "pins", "markLine", "bag", "note": return .pocket
        case "games": return .games
        case "memory", "rememberClip": return .memory
        case "receipt": return .receipt
        case "earnings": return .earnings
        case "dev": return .development
        case "routines", "resumeDesk": return .routines
        default:
            if id.hasPrefix("dev.") { return .development }
            if id.hasPrefix("routine.") { return .routines }
            if id.hasPrefix("studio.") { return .images }
            return nil
        }
    }
}

public struct ModulePolicy: Equatable, Sendable {
    public private(set) var disabled: Set<PartnerModule>
    public init(stored: [String] = []) { disabled = Set(stored.compactMap(PartnerModule.init(rawValue:))) }
    public var stored: [String] { disabled.map(\.rawValue).sorted() }
    public mutating func set(_ module: PartnerModule, enabled: Bool) {
        if enabled { disabled.remove(module) } else { disabled.insert(module) }
    }
    public func requiredBy(_ module: PartnerModule) -> PartnerModule? {
        if let parent = module.parent, !allows(parent) { return parent }
        if module == .dropWheel {
            if !allows(.pet) { return .pet }
            if !allows(.pocket) { return .pocket }
        }
        return nil
    }
    public func allows(_ module: PartnerModule) -> Bool {
        return !disabled.contains(module) && requiredBy(module) == nil
    }
    public func allows(tool id: String) -> Bool {
        if id == "rememberClip", !allows(.clipboard) { return false }
        return PartnerModule.owner(of: id).map { allows($0) } ?? true
    }
}
