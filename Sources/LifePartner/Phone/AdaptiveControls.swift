import AppKit
import BuddyCore
import Carbon.HIToolbox
import SwiftUI

@MainActor enum TargetInput {
    static func focused(_ application: NSRunningApplication) -> AXUIElement? {
        guard application.processIdentifier != getpid(), !application.isTerminated, AXIsProcessTrusted(),
            !IsSecureEventInputEnabled(), application == NSWorkspace.shared.frontmostApplication
        else { return nil }
        let ax = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.12)
        return element(ax, kAXFocusedUIElementAttribute)
    }
    nonisolated static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success else { return nil }
        return raw
    }
    nonisolated static func element(_ target: AXUIElement, _ name: String) -> AXUIElement? {
        guard let raw = attribute(target, name), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
    nonisolated static func protected(_ item: AXUIElement) -> Bool {
        (attribute(item, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
            || (attribute(item, "AXProtectedContent") as? Bool) == true
    }
    static func press(_ code: Int, flags: CGEventFlags = [], to app: NSRunningApplication) -> Bool {
        guard CGPreflightPostEventAccess(), !IsSecureEventInputEnabled(), !app.isTerminated,
            NSWorkspace.shared.frontmostApplication == app, app.processIdentifier != getpid(),
            let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false)
        else { return false }
        down.flags = flags
        up.flags = flags
        down.postToPid(app.processIdentifier)
        up.postToPid(app.processIdentifier)
        return true
    }
}

@MainActor enum PlayerSkip {
    /// Only fixed controls on the named foreground player. No URL, application name
    /// or script is accepted over the network.
    static func tenSeconds(_ app: NSRunningApplication, forward: Bool) -> Bool {
        guard let bundle = app.bundleIdentifier, RemoteDeck.showing(bundle) == .movie,
            app == NSWorkspace.shared.frontmostApplication, !IsSecureEventInputEnabled()
        else { return false }
        let script: String
        let sign = forward ? "+ 10" : "- 10"
        switch bundle {
        case "com.colliderli.iina":
            let code = forward ? kVK_RightArrow : kVK_LeftArrow
            return TargetInput.press(code, to: app) && TargetInput.press(code, to: app)
        case "com.apple.QuickTimePlayerX":
            script = """
                tell application id "com.apple.QuickTimePlayerX"
                    if not frontmost or (count documents) is 0 then return false
                    tell front document
                        set t to (current time) \(sign)
                        if t < 0 then set t to 0
                        if t > duration then set t to duration
                        set current time to t
                    end tell
                    return true
                end tell
                """
        case "org.videolan.vlc":
            script = """
                tell application id "org.videolan.vlc"
                    if not frontmost then return false
                    set t to (current time) \(sign)
                    if t < 0 then set t to 0
                    set current time to t
                    return true
                end tell
                """
        default: return false
        }
        var error: NSDictionary?
        return NSAppleScript(source: "with timeout of 2 seconds\n" + script + "\nend timeout")?
            .executeAndReturnError(&error).booleanValue == true
    }
}

extension PhoneBridge {
    func available(_ permission: PhoneAccess) -> Bool {
        switch permission {
        case .adaptive: app.modules.allows(.adaptive)
        case .reading: app.modules.allows(.reading)
        case .player: app.modules.allows(.player)
        case .buttons: app.modules.allows(.moveButton)
        case .duty: app.modules.allows(.duty)
        case .replay: app.modules.allows(.replay)
        case .clipboard: app.modules.allows(.clipboard)
        case .files: app.modules.allows(.pocket)
        case .actions: app.modules.allows(.routines)
        case .screenshot: app.modules.allows(.screenshots)
        case .watch: app.modules.allows(.live)
        default: true
        }
    }
    func refreshModules() {
        for item in permissions where !available(item) { permit(item, false) }
        objectWillChange.send()
    }
    func openAdaptive() {
        guard app.modules.allows(.adaptive) else { return }
        work.windows.present("adaptive", "Life Partner · 随应用换键", 534, 466) { AdaptiveSettings(phone: self) }
    }
    var visibleBundle: String? {
        #if DEBUG
            if testing { return mockBundle }
        #endif
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }
    var deck: RemoteDeck { RemoteDeck.showing(visibleBundle, disabled: hiddenDecks) }
    func appendAdaptive(_ values: inout [String: Any]) {
        if permissions.contains(.adaptive), available(.adaptive) {
            values["deck"] = deck.rawValue
            values["speed"] = deck == .movie && visibleBundle == "com.colliderli.iina"
            values["bookmark"] = deck == .reader && app.modules.allows(.pocket)
        }
        if permissions.contains(.duty), available(.duty) {
            let duty = work.duty
            let visible = Array(
                (duty.board.waiting + duty.board.items.filter { $0.pulse.phase != .waiting }).prefix(8))
            tokens = tokens.filter { entry in visible.contains { $0.id == entry.key } }
            let tasks = visible.map { item -> [String: String] in
                let token = tokens[item.id] ?? UUID().uuidString
                tokens[item.id] = token
                return ["key": token, "agent": item.pulse.agent.title, "phase": item.pulse.phase.title]
            }
            values["jobs"] =
                [
                    "items": tasks, "waiting": duty.board.waiting.count,
                    "running": duty.board.items.filter { $0.pulse.phase.active }.count, "quiet": duty.quiet,
                    "listening": duty.running,
                ] as [String: Any]
        }
    }
    func jobAction(_ request: PhoneInstruction) -> Bool {
        guard permissions.contains(.duty), available(.duty), !app.deskGuard.active else { return false }
        switch request.value {
        case "quiet": work.duty.quiet = true
        case "resume": work.duty.quiet = false
        case "locate":
            guard let token = request.option, let key = tokens.first(where: { $0.value == token })?.key else {
                return false
            }
            return work.duty.focus(key)
        default: return false
        }
        return true
    }
    func adaptiveAction(_ request: PhoneInstruction) -> Bool {
        guard permissions.contains(.adaptive), available(.adaptive),
            let value = request.value, let action = RemoteDeck.Action(rawValue: value),
            deck.accepts(value, from: request.option, bundle: visibleBundle)
        else { return false }
        if work.player.target != nil && (deck == .movie || deck == .music) { return false }
        if action == .bookmark && !app.modules.allows(.pocket) { return false }
        #if DEBUG
            if testing {
                inputs.append(request)
                return true
            }
        #endif
        guard let target = NSWorkspace.shared.frontmostApplication, target.bundleIdentifier == visibleBundle,
            let focus = TargetInput.focused(target), !TargetInput.protected(focus),
            let role = TargetInput.attribute(focus, kAXRoleAttribute) as? String,
            ![kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, kAXMenuRole].contains(role)
        else { return false }
        let cmd = CGEventFlags.maskCommand
        func tap(_ key: Int, _ flags: CGEventFlags = []) -> Bool {
            TargetInput.press(key, flags: flags, to: target)
        }
        switch action {
        case .earlier, .later: return PlayerSkip.tenSeconds(target, forward: action == .later)
        case .slower, .faster:
            return tap(action == .slower ? kVK_ANSI_LeftBracket : kVK_ANSI_RightBracket, [cmd, .maskAlternate])
        case .normal: return tap(kVK_ANSI_Backslash, cmd)
        case .next, .previous:
            let next = action == .next
            if deck == .music { return tap(next ? kVK_RightArrow : kVK_LeftArrow, cmd) }
            if visibleBundle == "com.apple.iBooksX" { return tap(next ? kVK_RightArrow : kVK_LeftArrow) }
            return tap(next ? kVK_PageDown : kVK_PageUp)
        case .smaller, .bigger: return tap(action == .smaller ? kVK_ANSI_Minus : kVK_ANSI_Equal, cmd)
        case .back, .forward: return tap(action == .back ? kVK_ANSI_LeftBracket : kVK_ANSI_RightBracket, cmd)
        case .prevTab, .nextTab:
            return tap(kVK_Tab, action == .prevTab ? [.maskControl, .maskShift] : [.maskControl])
        case .bookmark:
            guard CGPreflightScreenCaptureAccess(), !work.pins.busy,
                let win = TargetInput.element(
                    AXUIElementCreateApplication(target.processIdentifier), kAXFocusedWindowAttribute),
                let top = TargetInput.attribute(win, kAXPositionAttribute), CFGetTypeID(top) == AXValueGetTypeID(),
                let size = TargetInput.attribute(win, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID()
            else { return false }
            var p = CGPoint.zero
            var s = CGSize.zero
            guard AXValueGetValue(top as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s)
            else { return false }
            work.pins.mark(
                at: CGPoint(
                    x: p.x + s.width / 2, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y - s.height / 2),
                expected: target.processIdentifier)
            return true
        }
    }
}

private struct AdaptiveSettings: View {
    @ObservedObject var phone: PhoneBridge
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("随应用换键", "iphone.gen3.radiowaves.left.and.right", "先连接手机，在配对面板授权。手机上点「固定」可以保留当前布局。")
            VStack(alignment: .leading, spacing: 10) {
                ForEach(RemoteDeck.allCases.filter { $0 != .general }) { deck in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(deck.title).fontWeight(.semibold)
                            Text(deck.hint).font(.caption).foregroundStyle(Color.lpMuted).fixedSize(
                                horizontal: false, vertical: true)
                        }
                        Spacer()
                        Toggle(
                            deck.title,
                            isOn: Binding(
                                get: { !phone.hiddenDecks.contains(deck.rawValue) },
                                set: { on in
                                    if on {
                                        phone.hiddenDecks.remove(deck.rawValue)
                                    } else {
                                        phone.hiddenDecks.insert(deck.rawValue)
                                    }
                                })
                        ).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                    if deck != .code { Divider() }
                }
            }.sheetCard()
            Text("仅在已配对手机请求时判断应用类别，不发送文档标题。专用键使用应用默认快捷键，QuickTime 和 VLC 跳转可能需要自动化授权。任务信息单独授权。").font(.caption)
                .foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                Text(phone.active ? "手机已连接" : "手机未连接").foregroundStyle(Color.lpGreen)
                Spacer()
                Button("管理手机遥控…") { phone.show() }
            }
        }.padding(18)
    }
}
