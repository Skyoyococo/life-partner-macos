import Foundation

/// Only the listed actions are executable. Saved or paired callers cannot inject
/// AppleScript, commands, keystrokes, URLs, paths or other routines.
public enum RoutineAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case conceal, restore, hidePet, disconnectPhone, petHere, petCorner, greet, rest, wake, clipboardOff,
        clipboardResume, stopCamera
    case pausePlayer, playToggle, lower, higher, mute
    case pauseScreen, endScreen, report, note, bag, book
    case live, watch, subtitle, shot, guardDesk
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .conceal: "暂时收起个人面板和贴图"
        case .restore: "恢复收起的面板和贴图"
        case .hidePet: "暂时隐藏桌宠和浮动提醒"
        case .disconnectPhone: "断开手机并关闭配对"
        case .petHere: "让桌宠走到鼠标旁"
        case .petCorner: "让桌宠移到右下角"
        case .greet: "让桌宠捎句话"
        case .rest: "让桌宠睡觉"
        case .wake: "唤醒桌宠"
        case .clipboardOff: "暂停剪贴板历史"
        case .clipboardResume: "恢复剪贴板历史"
        case .stopCamera: "停止手势遥控"
        case .pausePlayer: "暂停前台播放器"
        case .playToggle: "按一次系统播放 / 暂停键"
        case .lower: "调低一格音量"
        case .higher: "调高一格音量"
        case .mute: "切换静音"
        case .pauseScreen: "暂停屏幕助手"
        case .endScreen: "结束监测和动态贴图"
        case .report: "展示今天的打工小票"
        case .note: "打开随手便签"
        case .bag: "打开桌宠背包"
        case .book: "打开单词本"
        case .live: "框选动态贴图"
        case .watch: "框选屏幕监测"
        case .subtitle: "框选双语字幕"
        case .shot: "框选截图"
        case .guardDesk: "开启离席守护"
        }
    }
    public var finalOnly: Bool { [.live, .watch, .subtitle, .shot, .guardDesk].contains(self) }
    public var watchSafe: Bool {
        [
            .petHere, .petCorner, .greet, .lower, .pauseScreen, .report, .rest, .wake, .stopCamera, .note, .book,
            .bag,
        ].contains(self)
    }
    public var phoneSafe: Bool {
        [.petHere, .petCorner, .greet, .lower, .higher, .playToggle, .mute, .pauseScreen, .rest, .wake].contains(
            self)
    }
    public var timerSafe: Bool {
        [.petHere, .petCorner, .greet, .rest, .lower, .stopCamera, .pauseScreen].contains(self)
    }
    public var media: Bool { [.pausePlayer, .playToggle, .lower, .higher, .mute].contains(self) }
}
public struct Routine: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var title: String
    public var steps: [RoutineAction]
    public var message: String
    public var onMatch: Bool
    public var phone: Bool
    public static let cap = 18
    public init(
        id: String = UUID().uuidString, title: String, steps: [RoutineAction], message: String = "今天也辛苦啦",
        onMatch: Bool = false, phone: Bool = false
    ) {
        self.id = "routine." + id
        self.title = title
        self.steps = steps
        self.message = message
        self.onMatch = onMatch
        self.phone = phone
    }
    public static var templates: [Routine] {
        [
            Routine(id: "break", title: "准备摸鱼", steps: [.conceal, .lower, .lower, .petCorner, .live]),
            Routine(id: "away", title: "离开工位", steps: [.stopCamera, .pausePlayer, .guardDesk]),
            Routine(
                id: "finished", title: "任务完成", steps: [.petHere, .greet], message: "刚刚等的任务有结果啦！", onMatch: true),
            Routine(
                id: "evening", title: "下班啦", steps: [.endScreen, .stopCamera, .disconnectPhone, .report, .greet],
                message: "收工！今天也辛苦啦。"),
            Routine(
                id: "meeting", title: "开始开会",
                steps: [.disconnectPhone, .stopCamera, .pauseScreen, .clipboardOff, .rest, .hidePet, .conceal]),
        ]
    }
    public var validForTimer: Bool { !steps.isEmpty && steps.allSatisfy(\.timerSafe) }
    public var validForMatch: Bool { !steps.isEmpty && steps.allSatisfy(\.watchSafe) }
    public var validForPhone: Bool { !steps.isEmpty && steps.allSatisfy(\.phoneSafe) }
    public var problem: String? {
        if !id.hasPrefix("routine.") || id.count > 64
            || id.contains(where: { !$0.isASCII || !($0.isLetter || $0.isNumber || ".-".contains($0)) })
        {
            return "组合标识无效"
        }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 16 {
            return "请用 1 至 16 个字命名"
        }
        if steps.isEmpty || steps.count > 12 { return "请设置 1 至 12 个步骤" }
        if steps.dropLast().contains(where: \.finalOnly) { return "框选和守护需要放在最后一步" }
        if steps.contains(.greet)
            && (message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || message.count > 38)
        {
            return "捎话内容限 1 至 38 字"
        }
        if (onMatch && !validForMatch) || (phone && !validForPhone) { return "此组合包含仅限在 Mac 手动触发的步骤" }
        return nil
    }
    public static func validSet(_ list: [Routine]) -> Bool {
        list.count <= cap && Set(list.map(\.id)).count == list.count && list.allSatisfy { $0.problem == nil }
    }
}
