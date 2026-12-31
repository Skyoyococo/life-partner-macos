import AppKit
import BuddyCore
import SwiftUI

@MainActor final class RoutineCenter: ObservableObject {
    enum Caller { case user, monitor, phone, timer }
    unowned let app: AppDelegate
    let defaults: UserDefaults?
    private static let key = "routines.v1"
    @Published private(set) var items: [Routine]
    @Published private(set) var lastMessage = ""
    @Published private(set) var clipboardPaused = false
    private var hidden = NSHashTable<NSWindow>.weakObjects()
    private var putToSleep = false
    private var executing = false
    var hasHidden: Bool {
        work.drawer.concealed || hidden.count > 0 || putToSleep || clipboardPaused || app.pet.temporarilyHidden
    }
    private var work: Workbench { app.workbench }
    var matchList: [(String, String)] {
        guard app.modules.allows(.routines) else { return [] }
        return items.filter { $0.onMatch && $0.validForMatch }.map { ($0.id, $0.title) }
    }
    var phoneList: [Routine] {
        guard app.modules.allows(.routines) else { return [] }
        return items.filter { $0.phone && $0.validForPhone }
    }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.key),
            let saved = try? JSONDecoder().decode([Routine].self, from: data), Routine.validSet(saved)
        {
            items = saved
        } else {
            items = Routine.templates
        }
    }
    func save(_ routine: Routine) -> String? {
        if let problem = routine.problem { return problem }
        if items.contains(where: { $0.id != routine.id && $0.title == routine.title }) { return "这个名字已用过，请换一个。" }
        var next = items
        if let i = next.firstIndex(where: { $0.id == routine.id }) {
            next[i] = routine
        } else {
            next.append(routine)
        }
        guard Routine.validSet(next) else { return "最多可保存 \(Routine.cap) 组动作。" }
        apply(next)
        return nil
    }
    func remove(_ id: String) { apply(items.filter { $0.id != id }) }
    private func apply(_ list: [Routine]) {
        guard Routine.validSet(list), let encoded = try? JSONEncoder().encode(list) else { return }
        defaults?.set(encoded, forKey: Self.key)
        items = list
        app.refreshRoutineGroup()
        work.countdown.revalidate()
    }
    private var managed: [NSWindow] {
        let sensitive: [NSWindow?] = [
            app.window, app.desktop.panel, app.toolDesktop.panel, app.language.translation, app.language.book,
        ]
        var windows = sensitive.compactMap { $0 }
        windows += app.capture.editors.compactMap { $0.result }
        windows += app.capture.editors
        windows += app.capture.live.sessions.compactMap { $0.panel }
        windows += work.windows.panels.compactMap { key, window in
            ["routines", "phone"].contains(key) ? nil : window
        }
        return windows
    }
    private func conceal() {
        work.quickLog.voice.cancel()
        work.reader.stop()
        work.drawer.visibility(conceal: true)
        work.pins.stop()
        app.language.cancelPending()
        app.language.library.player.stop()
        app.clipboard.close()
        app.pet.watcher.dismiss()
        app.pet.assignment.dismiss()
        app.pet.quota.dismiss()
        app.pet.delivery.dismiss()
        app.pet.checkpoint.dismiss()
        work.sound.notice.dismiss()
        work.ring.cancel()
        work.magic.cancel()
        work.fileUse.clear()
        app.pet.greeting.dismiss()
        app.reminders.dismiss()
        app.smokingGoal.notice.dismiss()
        if work.phone.running { work.phone.stop("已收起个人面板，配对已关闭。") }
        if let panel = work.phone.panel { panel.orderOut(nil) }
        // No invisible live recording controls. Preserve already recorded content.
        for task in app.capture.live.extras where !task.paused { task.pause() }
        for window in managed where window.isVisible {
            hidden.add(window)
            window.orderOut(nil)
        }
    }
    func restore() {
        let current = Set(managed.map { ObjectIdentifier($0) })
        for window in hidden.allObjects where current.contains(ObjectIdentifier(window)) && !window.isMiniaturized
        {
            window.orderFrontRegardless()
        }
        hidden.removeAllObjects()
        suspendClipboard(false)
        app.pet.setTemporarilyHidden(false)
        if putToSleep {
            work.rest.wake()
            putToSleep = false
        }
        work.drawer.visibility(conceal: false)
        lastMessage = "已恢复面板和剪贴板设置，屏幕采集、摄像头和手机连接请手动恢复。"
    }
    private func suspendClipboard(_ value: Bool) {
        clipboardPaused = value
        app.clipboard.suspended = app.deskGuard.active || value
        if value { app.clipboard.close() }
    }
    @discardableResult func run(_ id: String, via: Caller) -> Bool {
        guard app.modules.allows(.routines), !executing, !app.deskGuard.active, !app.pet.capturing,
            NSApp.modalWindow == nil,
            let routine = items.first(where: { $0.id == id }), routine.problem == nil
        else { return false }
        if via == .timer
            && (!routine.validForTimer || !app.modules.allows(.countdown) || work.rest.sleeping
                || app.pet.temporarilyHidden)
        {
            return false
        }
        if via == .monitor && !(routine.onMatch && routine.validForMatch) { return false }
        if via == .phone && !(routine.phone && routine.validForPhone) { return false }
        if routine.steps.contains(.guardDesk) && !app.toolbox.available("guard") {
            lastMessage = "请先为离席守护设置可用的恢复快捷键。"
            if via == .user, let tool = app.toolbox.items.first(where: { $0.id == "guard" }) {
                app.toolbox.configure(tool)
            }
            return false
        }
        if via == .monitor && work.rest.sleeping {
            work.rest.deferMessage("组合「" + routine.title + "」未执行，当前正在睡眠")
            return false
        }
        executing = true
        defer { executing = false }
        let front = NSWorkspace.shared.frontmostApplication
        var skipped = [String]()
        for action in routine.steps {
            let module: PartnerModule? =
                switch action {
                case .rest, .wake, .hidePet, .petCorner, .petHere: .pet
                case .report: .receipt
                case .note, .bag: .pocket
                case .book: .language
                case .subtitle: .subtitles
                case .shot: .screenshots
                case .watch, .live: .live
                case .clipboardOff, .clipboardResume: .clipboard
                default: nil
                }
            if let module, !app.modules.allows(module) {
                skipped.append(module.title + "已停用")
                continue
            }
            switch action {
            case .conceal: conceal()
            case .restore: restore()
            case .hidePet: app.pet.setTemporarilyHidden(true)
            case .disconnectPhone: work.phone.stop("组合动作已关闭手机连接。")
            case .petHere: app.pet.summon(at: NSEvent.mouseLocation)
            case .petCorner:
                if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                    ?? NSScreen.main
                {
                    app.pet.summon(at: CGPoint(x: screen.visibleFrame.maxX - 12, y: screen.visibleFrame.minY + 20))
                }
            case .greet: app.pet.handFeedback(routine.message, heading: routine.title)
            case .rest:
                if !work.rest.sleeping {
                    putToSleep = true
                    work.rest.sleep(manual: true)
                }
            case .wake:
                putToSleep = false
                work.rest.wake()
            case .clipboardOff: suspendClipboard(true)
            case .clipboardResume: suspendClipboard(false)
            case .stopCamera: app.handRemote.stop()
            case .pausePlayer:
                if defaults == nil || !ForegroundPlayer.pause(front) { skipped.append("未找到可暂停的播放器") }
            case .lower, .higher, .mute, .playToggle:
                let command: RemoteAction =
                    action == .lower ? .quieter : action == .higher ? .louder : action == .mute ? .mute : .toggle
                if defaults == nil || !RemoteEvents.send(command) { skipped.append("媒体控制需要辅助功能权限") }
            case .pauseScreen: app.capture.live.pauseAll()
            case .endScreen:
                let center = app.capture.live
                for session in center.sessions { session.stop() }
                for task in center.extras {
                    if let recording = task as? GifRecorder {
                        recording.pause()
                    } else if let scroll = task as? ScrollSession {
                        scroll.pause()
                    } else {
                        task.stop()
                    }
                }
            case .report: work.receipt(automatic: true)
            case .note: if work.windows["note"] == nil { work.showNote() }
            case .book: app.language.showBook()
            case .bag: work.openBag()
            case .live: app.capture.beginLive(.live)
            case .watch: app.capture.beginLive(.watch)
            case .subtitle: app.capture.beginLive(.subtitle)
            case .shot: app.capture.begin()
            case .guardDesk: app.toolbox.run("guard")
            }
        }
        if let first = skipped.first {
            lastMessage = "已运行「\(routine.title)」，部分步骤跳过 · " + first
            if via == .user, !app.deskGuard.active, !app.pet.capturing {
                app.pet.handFeedback(first, heading: "组合动作")
            }
            return false
        }
        lastMessage = "已运行「" + routine.title + "」"
        return true
    }
}

extension Workbench {
    var routineGroup: ToolGroup {
        ToolGroup(
            scope: .routines, title: "我的组合",
            items: routines.items.map { r in
                tool(r.id, r.title, "square.stack.3d.up", r.steps.map(\.title).joined(separator: " → ")) { work in
                    work.routines.run(r.id, via: .user)
                }
            })
    }
    func editRoutines() {
        windows.present("routines", "Life Partner · 组合动作", 747, 586) { RoutinesEditor(center: routines) }
    }
}

/// Only press an unambiguous pause button in the foreground player. In particular,
/// do not toggle the system play key when the state is unknown.
@MainActor enum ForegroundPlayer {
    static func pause(_ application: NSRunningApplication?, resume: Bool = false, boundTo: AXUIElement? = nil)
        -> Bool
    {
        guard let application, application.processIdentifier != getpid(), AXIsProcessTrusted(),
            application == NSWorkspace.shared.frontmostApplication,
            let bundle = application.bundleIdentifier,
            [
                "com.apple.Music", "com.apple.QuickTimePlayerX", "com.spotify.client", "org.videolan.vlc",
                "com.colliderli.iina", "com.apple.TV", "com.apple.Safari", "com.google.Chrome",
                "com.microsoft.edgemac", "org.mozilla.firefox",
            ].contains(bundle)
        else { return false }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.1)
        func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &raw) == .success else { return nil }
            return raw
        }
        guard let win = read(app, kAXFocusedWindowAttribute), CFGetTypeID(win) == AXUIElementGetTypeID() else {
            return false
        }
        if let boundTo, !CFEqual(boundTo, win) { return false }
        var elements = [win as! AXUIElement]
        var matches = [AXUIElement]()
        var i = 0
        let end = ContinuousClock.now + .milliseconds(300)
        while i < elements.count && i < 380 && ContinuousClock.now < end {
            let item = elements[i]
            i += 1
            if read(item, kAXRoleAttribute) as? String == kAXButtonRole {
                let titles = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap {
                    (read(item, $0) as? String)?.lowercased()
                }
                if titles.contains(where: {
                    (resume
                        ? ["play", "play video", "play (k)", "播放", "播放 (k)", "播放视频"]
                        : ["pause", "pause video", "pause (k)", "暂停", "暂停播放", "暂停 (k)", "暂停视频"]).contains($0)
                }) {
                    matches.append(item)
                }
                if matches.count > 1 { return false }
            } else if elements.count < 380, let children = read(item, kAXChildrenAttribute) as? [AXUIElement] {
                elements.append(contentsOf: children.prefix(381 - elements.count))
            }
        }
        guard matches.count == 1, i == elements.count, application == NSWorkspace.shared.frontmostApplication
        else { return false }
        if let boundTo, let current = TargetInput.element(app, kAXFocusedWindowAttribute) {
            guard CFEqual(current, boundTo) else { return false }
        } else if boundTo != nil {
            return false
        }
        return AXUIElementPerformAction(matches[0], kAXPressAction as CFString) == .success
    }
}
