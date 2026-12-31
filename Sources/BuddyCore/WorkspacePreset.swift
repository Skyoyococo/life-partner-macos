import Foundation

/// One catalog for setup, the module manager, and the documentation checks.
/// Every switch has one home. An area only groups existing switches.
public enum ModuleArea: String, CaseIterable, Identifiable, Sendable {
    case companion = "小青与轮盘"
    case work = "桌面与文件"
    case capture = "屏幕与翻译"
    case habits = "生活与记录"
    case devices = "遥控与守护"
    case automation = "任务与开发"

    public var id: String { rawValue }
    public var symbol: String {
        switch self {
        case .companion: "leaf"
        case .work: "rectangle.on.rectangle"
        case .capture: "viewfinder"
        case .habits: "heart"
        case .devices: "shield"
        case .automation: "terminal"
        }
    }
    public var modules: [PartnerModule] {
        switch self {
        case .companion: [.pet, .volume, .wheel, .appWheel, .mouseWheel, .pocket, .dropWheel, .growth, .visits]
        case .work:
            [
                .macStatus, .windowMagic, .fileUse, .clipboard, .queue, .drawer, .downloads, .desk, .interruption,
                .inputRules, .contextAlerts, .carryOver,
            ]
        case .capture:
            [
                .screenshots, .attachment, .live, .subtitles, .replay, .language, .images, .reading, .requests,
                .tutorial,
            ]
        case .habits:
            [.reminders, .quickLog, .dictation, .receipt, .earnings, .timePrice, .memory, .solutions, .games]
        case .devices:
            [
                .phone, .adaptive, .player, .gestures, .audio, .guardDesk, .cameraScan, .episode, .musicFocus,
                .moveButton,
            ]
        case .automation: [.duty, .awake, .quota, .development, .routines, .countdown, .groupWait, .shareSetup]
        }
    }
}

public enum WorkspacePreset: String, CaseIterable, Identifiable, Sendable {
    case light, office, life, full
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .light: "轻量"
        case .office: "办公"
        case .life: "生活"
        case .full: "全功能"
        }
    }
    public var symbol: String {
        switch self {
        case .light: "leaf.fill"
        case .office: "briefcase.fill"
        case .life: "heart.fill"
        case .full: "square.grid.2x2.fill"
        }
    }
    public var summary: String {
        switch self {
        case .light: "轮盘、截图、翻译与背包"
        case .office: "分屏、文件、字幕与任务"
        case .life: "快记、生活提醒与打工小票"
        case .full: "含鼠标侧键、滚轮调音量与防休眠"
        }
    }
    public var modules: Set<PartnerModule> {
        let basics: Set<PartnerModule> = [
            .pet, .wheel, .pocket, .dropWheel, .screenshots, .clipboard, .language, .reminders, .fileUse,
            .macStatus,
        ]
        switch self {
        case .light: return basics
        case .office:
            return basics.union(ModuleArea.work.modules).union(ModuleArea.capture.modules).union([
                .appWheel, .guardDesk, .audio, .duty, .quota, .development, .routines, .countdown, .groupWait,
                .shareSetup,
            ])
        case .life:
            return basics.union(ModuleArea.habits.modules).union([.growth])
        case .full:
            return Set(PartnerModule.allCases)
        }
    }
    public var policy: ModulePolicy {
        let selected = modules
        return ModulePolicy(stored: PartnerModule.allCases.filter { !selected.contains($0) }.map(\.rawValue))
    }
    /// A preset only supplies starter tiles at first launch or by explicit request.
    public var tiles: [QuickTile] {
        switch self {
        case .light:
            [.record(.water), .record(.expense), .tool("area"), .tool("translate"), .tool("bag"), .tool("note")]
        case .office:
            [
                .tool("area"), .tool("translate"), .tool("clipboard"), .tool("fileUse"), .tool("bag"),
                .tool("windowMagic"),
            ]
        case .life: QuickLayout.standard
        case .full: QuickLayout.work
        }
    }

    public static func matching(_ policy: ModulePolicy) -> Self? {
        allCases.first { $0.policy == policy }
    }
}

/// Consent is scoped to the individual Mac. Upgrades never re-seed an existing layout.
public enum FirstLaunch {
    public static let key = "welcome.4.completed"
    public static let seedKey = "welcome.4.seed"
    public static let layoutKey = "quickPanel.tiles.v1"
    public static let modulesKey = "modules.disabled.v1"
    public static func shouldOffer(hasLedger: Bool, defaults: UserDefaults) -> Bool {
        guard !hasLedger, !defaults.bool(forKey: key) else { return false }
        return [layoutKey, modulesKey, "desktopPet.v1", "modules.configured31", "toolShortcuts"].allSatisfy {
            defaults.object(forKey: $0) == nil
        }
    }
    public static func seedIfNew(hasLedger: Bool, defaults: UserDefaults) -> Bool {
        guard shouldOffer(hasLedger: hasLedger, defaults: defaults) else { return false }
        defaults.set(true, forKey: seedKey)
        let initial = WorkspacePreset.light
        defaults.set(initial.policy.stored, forKey: modulesKey)
        defaults.set(initial.tiles.map(\.id), forKey: layoutKey)
        return true
    }
}

extension PartnerModule {
    public var detail: String {
        switch self {
        case .requests: "给截图编号、听写改动，导出需求和验收清单"
        case .tutorial: "按步骤截取或添加截图，导出 Markdown、HTML 和 PDF"
        case .timePrice: "框选或输入价格，换算工时、添加心愿或生成记账草稿"
        case .cameraScan: "用内置摄像头读手机上的文字、二维码、金额和单号"
        case .groupWait: "把值班、屏幕监测和下载事件放在一起提醒"
        case .episode: "按集数或画面信号停止连播，按需请求睡眠"
        case .musicFocus: "视频播放时暂停音乐，结束后再询问是否继续"
        case .moveButton: "把播放器控件带到已配对的手机上"
        case .solutions: "把问题截图和解决办法配对，按相似报错找回"
        case .contextAlerts: "下次切到应用、打开指定文件或接入磁盘时提醒"
        case .carryOver: "重启前带走勾选的临时内容，恢复前逐项确认"
        case .growth: "随日常记录解锁装扮和小动作，随时换装"
        case .visits: "在可信局域网邀请同伴，碰杯、投票和相约休息"
        case .shareSetup: "导出玩法，预览模块、轮盘、按键和桌宠动作的差异"
        case .pet: "召唤、换角色、休息与提醒气泡"
        case .volume: "在桌宠身上滚动以调节系统音量"
        case .wheel: "按住小青，滑向一个工具后松手"
        case .appWheel: "给不同 App 设置不同的六个方向"
        case .mouseWheel: "按住鼠标侧键或中键打开轮盘"
        case .pocket: "拖入文件临时中转，随手留下文字和链接"
        case .dropWheel: "把文字、图片或文件拖给小青选择操作"
        case .windowMagic: "按住 ⌥ 长按桌宠，分屏或还原窗口"
        case .fileUse: "查看哪些进程正在使用文件或文件夹"
        case .macStatus: "在快记面板查看 CPU 负载与内存压力，收起即停"
        case .clipboard: "可选记录本次运行的文字，退出即清空"
        case .queue: "按顺序逐条粘贴已经选好的内容"
        case .drawer: "把常用内容停靠在屏幕边缘"
        case .downloads: "按需监听下载目录，处理新到文件"
        case .desk: "保存并恢复一组工作窗口的位置"
        case .interruption: "被打断时记住进度，忙完接着做"
        case .inputRules: "为常用应用记住输入法"
        case .screenshots: "选区、标注、识字、打码和固定贴图"
        case .attachment: "把编辑后的图片拖到聊天或文档"
        case .live: "盯住一块屏幕、动态贴图或录制动图"
        case .subtitles: "识别并翻译屏幕中的字幕"
        case .replay: "回看本次识别到的句子"
        case .language: "中英翻译、英文发音、收藏和复习"
        case .images: "压缩、对比、美化、表格和二维码"
        case .reading: "匀速滚动当前阅读内容"
        case .reminders: "设置喝水提醒和吸烟间隔目标"
        case .quickLog: "用文字补记时间、次数和金额"
        case .dictation: "按住说话，确认后才写入账本"
        case .receipt: "汇总今天的使用情况"
        case .earnings: "显示个人估算与心愿进度"
        case .memory: "手动保存以后想找回的内容"
        case .games: "小青的休息室与单词练习"
        case .phone: "在可信局域网里配对手机浏览器"
        case .adaptive: "根据前台应用改变手机按键"
        case .player: "指定手机播放键控制的播放器"
        case .gestures: "用 Mac 摄像头在本机识别手势"
        case .audio: "耳机断开时暂停或静音"
        case .guardDesk: "临时拦住误操作，不能替代系统锁屏"
        case .duty: "接收本机构建和 AI 任务状态"
        case .awake: "只在指定任务进行时阻止休眠"
        case .quota: "按需查询 Codex 或接收 Claude Code 额度"
        case .development: "处理代码片段、时间戳和常用格式"
        case .routines: "用一次操作切换工作场景"
        case .countdown: "预约稍后执行的动作"
        }
    }
}
