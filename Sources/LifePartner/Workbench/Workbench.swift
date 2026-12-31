import AppKit
import BuddyCore
import SwiftUI

@MainActor final class Workbench: NSObject {
    unowned let app: AppDelegate
    let root: URL?
    let defaults: UserDefaults?
    let windows = PanelRack()
    lazy var plus = Companions(self)
    var onWatchMatch: (String) -> Void = { _ in }
    let activity: Activity
    let bag: Backpack
    let rest: RestMode
    let pins: ReadingPins
    let countdown: Countdown
    let routines: RoutineCenter
    let reader: AutoReader
    let player: PlayerLock
    let phone: PhoneBridge
    let ring: ToolRing
    let magic: WindowMagic
    let fileUse: FileUseCenter
    let drawer: EdgeDrawer
    let inputRules: InputRules
    let duty: DutyCenter
    let quota: QuotaCenter
    let sound: AudioGuard
    let memory: MemoryCenter
    let earnings: Earnings
    let arcade: ArcadeHub
    let interruptions: Interruptions
    let replay: CaptionReplay
    let queue: PasteQueue
    let desk: DeskShelf
    let downloads: DownloadInbox
    let quickLog: QuickLog
    var taskCompleted: () -> Void = {}
    var board: NSPasteboard { app.clipboard.board }
    var capture: Capture { app.capture }

    init(_ app: AppDelegate, root: URL?, defaults: UserDefaults?) {
        quickLog = QuickLog(app)
        rest = RestMode(app, defaults: defaults)
        pins = ReadingPins(app)
        countdown = Countdown(app, defaults: defaults)
        routines = RoutineCenter(app, defaults: defaults)
        reader = AutoReader(app, defaults: defaults)
        player = PlayerLock(app)
        phone = PhoneBridge(app)
        ring = ToolRing(app, defaults: defaults)
        magic = WindowMagic(app, defaults: defaults)
        fileUse = FileUseCenter(app)
        drawer = EdgeDrawer(app, defaults: defaults)
        inputRules = InputRules(app, defaults: defaults)
        duty = DutyCenter(app, defaults: defaults)
        quota = QuotaCenter(app, root: root, defaults: defaults)
        sound = AudioGuard(app, defaults: defaults)
        memory = MemoryCenter(app)
        earnings = Earnings(app, root: root)
        arcade = ArcadeHub(app)
        interruptions = Interruptions(app, root: root, defaults: defaults)
        replay = CaptionReplay(app)
        queue = PasteQueue(app)
        desk = DeskShelf(app, root: root)
        downloads = DownloadInbox(app, defaults: defaults)
        bag = Backpack(defaults)
        activity = Activity(root: root, defaults: defaults, enabled: app.modules.allows(.receipt))
        self.app = app
        self.root = root
        self.defaults = defaults
        super.init()
    }
    func tool(
        _ id: String, _ name: String, _ icon: String, _ help: String, _ action: @escaping (Workbench) -> Void
    ) -> Tool {
        Tool(id: id, title: name, symbol: icon, help: help) { [weak self] in
            if let self { action(self) }
        }
    }

    var portable: ToolGroup {
        ToolGroup(
            scope: .office, title: "值班与守护",
            items: [
                tool("duty", "小青值班", "bell.badge", "AI 任务提醒 · Codex、Claude Code 与本地编译") { $0.duty.show() },
                tool(
                    "quota", "AI 额度管家", "gauge.with.dots.needle.50percent", "Codex 和 Claude Code · 剩余额度、重置时间与每日记录"
                ) { $0.quota.show() },
                tool("audio", "耳机防外放", "headphones", "蓝牙耳机切换保护 · 静音和暂停") { $0.sound.show() },
                tool("phone", "手机遥控", "iphone.radiowaves.left.and.right", "OPPO 与其他手机 · 扫码配对使用") {
                    $0.phone.show()
                },
                tool("player", "锁定播放器", "play.rectangle", "手机播放键只控制指定的音乐、Spotify、QuickTime 或 VLC") {
                    $0.player.show()
                },
                tool("adaptive", "随应用换键", "iphone.gen3", "手机遥控 · 跟随视频、音乐、阅读、网页和 AI") { $0.phone.openAdaptive() },
            ])
    }
    var additionalGroups: [ToolGroup] {
        [
            ToolGroup(
                scope: .pet, title: "小青快捷操作",
                items: [
                    tool("wheel", "快捷轮盘", "circle.hexagongrid", "长按桌宠或召唤键，移到工具上松开") { $0.ring.toggle() },
                    tool("wheelSettings", "轮盘设置", "dial.medium", "鼠标和快捷键长按、等待时间与六个方向") { $0.ring.showSettings() },
                    tool("games", "小青的休息室", "gamecontroller.fill", "五款小游戏 · 贪吃蛇、2048、反应、单词消消乐和猜词") {
                        $0.arcade.show()
                    },
                    tool("interruptions", "小青帮我记仇", "bookmark.square", "记录被打断的事，定时提醒和继续工作") {
                        $0.interruptions.show()
                    },
                    tool("pauseHere", "记住此刻", "bookmark.fill", "标记当前应用与阅读位置") { $0.interruptions.mark() },
                    tool("resumeHere", "接着刚才", "arrow.uturn.backward", "返回最近一次被打断的应用") {
                        $0.interruptions.resumeLatest()
                    },
                ]),
            ToolGroup(
                scope: .office, title: "文字与记忆",
                items: [
                    tool("reading", "自动阅读", "arrow.up.and.down.circle", "在已选浏览器匀速滚动 · 再按停止") {
                        $0.reader.toggle()
                    },
                    tool("readingSettings", "阅读设置", "slider.horizontal.3", "允许的浏览器、阅读速度、指针调速与时限") {
                        $0.reader.settings()
                    },
                    tool("queue", "连续粘贴", "list.number", "从剪贴板历史排队，依次粘贴") { $0.queue.show() },
                    tool("pasteNext", "粘贴下一条", "text.insert", "发送队首文字 · 保留原来的 ⌘V") { $0.queue.next() },
                    tool("memory", "私人记忆", "books.vertical", "搜索已保存的笔记、标签和工具内容") { $0.memory.show() },
                    tool("rememberClip", "记住剪贴板", "doc.badge.plus", "确认后将当前文字保存到私人记忆") {
                        $0.memory.fromClipboard()
                    },
                ]),
            ToolGroup(
                scope: .office, title: "工作现场",
                items: [
                    tool("windowMagic", "小青窗口魔法", "macwindow", "八向窗口轮盘 · 分屏、最大化、双窗、还原 · 快捷键轻按或按住选方向") {
                        $0.ring.toggleMagic()
                    },
                    tool("magicSettings", "窗口魔法设置", "uiwindow.split.2x1", "八个方向、窗口间距、右侧搭档与长按桌宠") {
                        $0.magic.settings()
                    },
                    tool("fileUse", "文件占用查询", "magnifyingglass.circle", "谁在用文件、文件夹或磁盘 · 一键前往对应应用") {
                        $0.fileUse.show()
                    },
                    tool("drawer", "边缘抽屉", "sidebar.right", "窗口贴到屏幕左右侧 · 悬停预览，单击锁定") { $0.drawer.show() },
                    tool("inputRules", "自动切换输入法", "keyboard", "按应用选择拼音、ABC 或记住上次输入法") { $0.inputRules.show() },
                    tool("desk", "工作现场存档", "macwindow.on.rectangle", "保存和恢复布局、贴图、备注和链接") { $0.desk.show() },
                    tool("saveDesk", "保存当前现场", "rectangle.stack.badge.plus", "为现在的桌面布局留一个存档") {
                        $0.desk.show(saveNow: true)
                    },
                    tool("downloads", "下载收件", "tray.and.arrow.down", "新文件提醒 · 压缩、取字、解压和分享") {
                        $0.downloads.show()
                    },
                ]),
            ToolGroup(
                scope: .office, title: "收支与设置",
                items: [
                    tool("quickLog", "一句话补记", "square.and.pencil", "写一句或按住说话 · 先预览，再新增或修正时间") {
                        $0.quickLog.show()
                    },
                    tool("receipt", "打工小票", "receipt", "日周月小结 · 按住预览，导出图片") { $0.receipt() },
                    tool("earnings", "打工结算与心愿", "wallet.pass.fill", "月薪、日薪和时薪 · 结余和心愿进度") { $0.earnings.show() },
                    tool("modules", "模块管理", "square.grid.2x2", "功能开关 · 常驻任务和内存占用") { $0.app.modules.show() },
                ]),
        ]
    }
    var pocket: ToolGroup {
        ToolGroup(
            scope: .pet, title: "小青的口袋",
            items: [
                tool("bag", "桌宠背包", "backpack.fill", "文件、图片、代码暂存和稍后阅读") { $0.openBag() },
                tool("note", "随手便签", "note.text", "本机自动保存 · 长按快捷键临时查看") { $0.showNote() },
                tool("markLine", "标记此行", "bookmark", "快捷键直接记录 · 面板启动时延迟 2 秒") { work in
                    if work.app.toolbox.pressedTool == "markLine" {
                        work.pins.mark()
                    } else {
                        work.pins.afterDelay()
                    }
                },
                tool("pins", "蛇尾书签", "bookmark.fill", "找回刚才读到的那一行") { work in
                    work.windows.present("pins", "蛇尾书签", 490, 485) { ReadingShelf(book: work.pins) }
                },
                tool("rest", "睡眠设置", "moon.zzz", "自动睡眠、提醒汇总和省电选项") { $0.showRest() },
                tool("sleep", "睡觉和唤醒", "moon", "手动让桌宠睡觉 · 再按唤醒") { $0.rest.toggle() },
            ])
    }

    var secondary: [ToolGroup] {
        [
            ToolGroup(
                scope: .screen, title: "录制与辅助",
                items: [
                    tool("replay", "刚才那句", "text.bubble", "字幕回看 · 查词、收藏和朗读") { $0.replay.show() },
                    tool("gif", "录制 GIF", "record.circle", "框选区域 · 控制录制时长、帧率、分辨率") { $0.capture.beginLive(.gif) },
                    tool("sample", "屏幕取色", "eyedropper.halffull", "点击屏幕获取 HEX、RGB、RGBA") { $0.pickColor() },
                    tool("ruler", "屏幕尺子", "ruler", "测距、渲染像素、坐标和 CSS 尺寸") { $0.capture.beginLive(.ruler) },
                    tool("lens", "屏幕放大镜", "plus.magnifyingglass", "2 到 12 倍放大 · 再按关闭") { $0.lens() },
                    tool("scroll", "滚动长截图", "rectangle.portrait.on.rectangle.portrait", "向下滚动 · 自动拼接和手动修正") {
                        $0.capture.beginLive(.scroll)
                    },
                    tool("subtitle", "双语字幕", "captions.bubble", "框取视频字幕 · 中英互译、点词查词") {
                        $0.capture.beginLive(.subtitle)
                    },
                ]),
            ToolGroup(
                scope: .image, title: "图像处理",
                items: [
                    tool("peekShot", "截图预览", "photo.on.rectangle", "按住看最近打开的图片 · 松手隐藏") { $0.peekShot() },
                    tool("makeQR", "生成二维码", "qrcode", "输入文字或链接 · 可复制、保存") { $0.qr() },
                ]
                    + ImageTool.allCases.map { kind in
                        tool(kind.id, kind.rawValue, kind.icon, kind.help) { work in work.imageStudio(kind) }
                    }),
            ToolGroup(
                scope: .development, title: "开发工具",
                items: DevTool.allCases.map { kind in
                    tool(kind.id, kind.rawValue, kind.icon, "本机处理 · \(kind.rawValue)") { $0.dev(kind) }
                }),
            ToolGroup(
                scope: .routines, title: "组合管理",
                items: [
                    tool("countdown", "定时动作", "timer", "滚轮选时长 · 暂停、询问恢复或执行本地组合") { $0.countdown.show() },
                    tool("routines", "组合动作", "square.stack.3d.up", "创建、编辑、排序和运行多个步骤") { $0.editRoutines() },
                    tool("resumeDesk", "恢复现场", "rectangle.on.rectangle", "恢复收起的生活面板、剪贴板和桌宠") {
                        $0.routines.restore()
                    },
                ]),
        ]
    }
    func connect() {
        phone.hiddenDecks = Set(defaults?.stringArray(forKey: "phone.hiddenDecks") ?? [])
        app.modules.register(
            .adaptive,
            state: { [weak phone] in
                phone?.active == true && phone?.permissions.contains(.adaptive) == true ? "手机已授权" : nil
            }, change: { _ in })
        quickLog.connect()
        countdown.connect()
        reader.connect()
        player.connect()
        ring.connect()
        magic.connect()
        fileUse.connect()
        drawer.connect()
        inputRules.connect()
        duty.connect()
        quota.connect()
        sound.connect()
        memory.connect()
        earnings.connect()
        arcade.connect()
        interruptions.connect()
        replay.connect()
        queue.connect()
        desk.connect()
        downloads.connect()
        plus.connect()
        app.language.library.usage = { [weak self] m, n in
            self?.activity.count(m, by: n)
            if m == .review && n > 0 { self?.growth?.review() }
        }
        capture.measured = { [weak self] id, rect in self?.ruler(id, rect: rect) }
        capture.imageTool = { [weak self] kind, image in
            guard let self else { return }
            guard app.modules.allows(.images) else {
                app.modules.show(kind.id)
                return
            }
            imageStudio(kind, image)
        }
        capture.captured = { [weak self] in self?.activity.count(.screenshot) }
        activity.autoShow = { [weak self] in
            if self?.rest.deferMessage("打工小票已就绪") != true { self?.receipt(automatic: true) }
        }
        activity.petEnabled = app.pet.panel != nil
        capture.live.workflows = { [weak self] in self?.routines.matchList ?? [] }
        onWatchMatch = { [weak self] id in self?.routines.run(id, via: .monitor) }
        rest.onChange = { [weak self] in
            if $0 {
                self?.plus.suspend()
                self?.reader.stop()
                self?.quickLog.voice.cancel()
            } else {
                self?.plus.resumeContext()
            }
            self?.resting($0)
            self?.drawer.visibility()
        }
        capture.live.presentExtra = { [weak self] in self?.openExtra($0, source: $1) ?? false }
        capture.live.prepared = { [weak self] session in self?.prepareWaiting(session) }
        if app.modules.allows(.pet) { rest.connect() }
        if app.modules.allows(.receipt) { activity.start() }
        bag.attachments = capture.attachments
        bag.changed = { [weak app] n in
            app?.pet.view?.bagCount = n
            app?.workbench.memory.changed(.bag)
        }
        app.toolbox.releasePeek = { [weak self] id, start in self?.release(id, from: start) }
        app.clipboard.smartAction = { [weak self] suggestion, text in self?.smart(suggestion, text) }
    }

    func shutdown() {
        plus.shutdown()
        ring.cancel()
        magic.stop()
        fileUse.clear()
        quickLog.clear()
        countdown.stop()
        reader.stop()
        player.unlock()
        ring.sideButton.stop()
        capture.attachments.clear()
        drawer.stop()
        inputRules.stop()
        duty.stop()
        quota.stop()
        sound.stop()
        memory.stop()
        earnings.stop()
        arcade.stop()
        interruptions.stop()
        replay.stop()
        queue.stop()
        desk.stop()
        downloads.stop()
        phone.stop()
        pins.stop()
        rest.stop()
        activity.stop()
        windows.closeAll()
    }

    func smart(_ action: ClipSuggestion, _ value: String) {
        switch action {
        case .translate: app.language.show(value)
        case .qr: qr(value)
        case .dev(let kind): dev(kind, value)
        }
    }
    func dev(_ kind: DevTool, _ text: String? = nil) {
        guard app.modules.allows(.development) else {
            app.modules.show("dev")
            return
        }
        windows.present("dev", "Life Partner · 开发工具", 760, 566, replace: true) {
            DeveloperPanel(tool: kind, input: text ?? kind.example, board: board) { [weak self] value in
                if let self { copyText(value, to: board) }
            }
        }
    }
    func qr(_ text: String = "") {
        guard app.modules.allows(.images) else {
            app.modules.show("makeQR")
            return
        }
        windows.present("makeQR", "二维码", 414, 486, replace: true) {
            QRPanel(input: text, board: board)
        }
    }

    func showNote() {
        guard app.modules.allows(.pocket) else { return }
        if windows["note"] != nil {
            windows.close("note")
            return
        }
        windows.present("note", "随手便签", 396, 296, peek: true) {
            PocketNote(
                board: board, modules: app.modules, input: defaults?.string(forKey: "note.v1") ?? "",
                defaults: defaults)
        }
    }
    private func peekShot() {
        if windows["peekShot"] != nil {
            windows.close("peekShot")
            return
        }
        let image = try? app.capture.editors.last?.canvas.analysisImage()
        windows.present("peekShot", "截图预览", 500, 358, peek: true) {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit().padding(8)
            } else {
                ContentUnavailableView(
                    "暂无打开的截图", systemImage: "photo", description: Text("截图后再按住快捷键，即可预览最近的编辑结果。"))
            }
        }
    }
    func release(_ id: String, from start: NSPoint, at p: NSPoint = NSEvent.mouseLocation) {
        let window: NSWindow?
        switch id {
        case "translate": window = app.language.translation
        case "clipboard": window = app.clipboard.panel
        default: window = windows[id]
        }
        if let window, window.frame.contains(p), hypot(p.x - start.x, p.y - start.y) > 2 { return }
        if id == "translate" { app.language.cancelPending() }
        if id == "clipboard" { app.clipboard.close() } else { window?.close() }
    }
}

private struct PocketNote: View {
    let board: NSPasteboard
    let modules: ModuleManager
    @ShotState var input: String
    let defaults: UserDefaults?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DeskTitle("随手便签", "note.text", "仅存本机 · 自动保存")
            TextEditor(text: $input).font(.system(size: 15)).scrollContentBackground(.hidden).sheetCard()
            HStack {
                Text("\(input.count) / 8000").font(.caption).foregroundStyle(Color.lpMuted)
                Spacer()
                KeepButton(modules: modules, source: .note, value: input)
                Button("复制全文") { copyText(input, to: board) }.disabled(input.isEmpty)
            }
        }.padding(14).onChange(of: input) {
            let s = String(input.prefix(8000))
            if input != s { input = s }
            defaults?.set(s, forKey: "note.v1")
        }
    }
}
