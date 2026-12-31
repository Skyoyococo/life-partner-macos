import AppKit
import BuddyCore
import SwiftUI

/// Only running panels or explicit background jobs own instances. The catalog and
/// hotkey handlers retain no views, images, microphones or networking objects.
@MainActor protocol CompanionSession: AnyObject {
    func show()
    func stop()
    func suspend()
    var activity: String? { get }
}
extension CompanionSession {
    func suspend() {}
    var activity: String? { nil }
}
@MainActor protocol PictureReceiver: CompanionSession {
    func accept(_ image: CGImage, source: RegionSource?)
}

@MainActor final class Companions: NSObject {
    unowned let work: Workbench
    private var visibleReminder: PartnerModule?
    private var pendingWait: String?
    private var sessions: [PartnerModule: any CompanionSession] = [:]
    var app: AppDelegate { work.app }
    init(_ work: Workbench) { self.work = work }
    subscript(_ m: PartnerModule) -> (any CompanionSession)? { sessions[m] }
    var groups: [ToolGroup] {
        let specs: [(PartnerModule, ToolScope, String)] = [
            (.requests, .screen, "pencil.and.list.clipboard"),
            (.tutorial, .screen, "list.number"),
            (.timePrice, .office, "tag"),
            (.cameraScan, .office, "viewfinder"),
            (.groupWait, .office, "checklist"),
            (.episode, .office, "moon.zzz"),
            (.musicFocus, .office, "music.note.tv"),
            (.moveButton, .office, "rectangle.portrait.and.arrow.right"),
            (.solutions, .office, "text.magnifyingglass"),
            (.contextAlerts, .office, "bell.and.waves.left.and.right"),
            (.carryOver, .office, "suitcase"),
            (.growth, .pet, "leaf.circle"),
            (.visits, .pet, "person.2"),
            (.shareSetup, .routines, "square.and.arrow.up"),
        ]
        let titles: [ToolScope: String] = [.screen: "截图创作", .office: "小青帮手", .pet: "陪伴与互动", .routines: "配置交换"]
        return ToolScope.allCases.compactMap { scope in
            let list = specs.filter { $0.1 == scope }
            guard !list.isEmpty else { return nil }
            return ToolGroup(
                scope: scope, title: titles[scope] ?? scope.rawValue,
                items: list.map { m, _, icon in
                    work.tool(m.rawValue, m.title, icon, m.detail) { $0.plus.open(m) }
                })
        }
    }
    private func make(_ m: PartnerModule) -> (any CompanionSession)? {
        switch m {
        case .requests: BriefStudio(work, tutorial: false)
        case .tutorial: BriefStudio(work, tutorial: true)
        case .timePrice: TimePrice(work)
        case .cameraScan: CameraScan(work)
        case .groupWait: GroupWait(work)
        case .solutions: Solutions(work)
        case .contextAlerts: ContextAlerts(work)
        case .carryOver: CarryOver(work)
        case .growth: Growth(work)
        case .visits: PetVisits(work)
        case .shareSetup: SetupExchange(work)
        case .episode: EpisodeStop(work)
        case .musicFocus: MusicFocus(work)
        case .moveButton: ButtonShelf(work)
        default: nil
        }
    }
    @discardableResult func resolve(_ m: PartnerModule) -> (any CompanionSession)? {
        guard app.modules.allows(m) else { return nil }
        if sessions[m] == nil { sessions[m] = make(m) }
        return sessions[m]
    }
    func open(_ m: PartnerModule) {
        guard !app.deskGuard.active, !app.pet.capturing else { return }
        guard let session = resolve(m) else {
            app.modules.show(m.rawValue)
            return
        }
        session.show()
    }
    func release(_ m: PartnerModule, _ instance: any CompanionSession) {
        if sessions[m] === instance && instance.activity == nil { sessions[m] = nil }
    }
    func connect() {
        if let root = work.root { _ = try? CarryArchive(root: root).inspect() }
        for m in PartnerModule.additions {
            app.modules.register(m, state: { [weak self] in self?[m]?.activity }) { [weak self] on in
                guard let self else { return }
                if on {
                    resumeSaved(m)
                } else {
                    dismissNotice(from: m)
                    if m == .groupWait { pendingWait = nil }
                    sessions.removeValue(forKey: m)?.stop()
                }
            }
        }
        work.capture.companions = self
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.screensDidSleepNotification,
        ] {
            center.addObserver(self, selector: #selector(suspend), name: name, object: nil)
        }
        for name in [
            NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.screensDidWakeNotification,
        ] {
            center.addObserver(self, selector: #selector(resumeContext), name: name, object: nil)
        }
    }
    private func resumeSaved(_ m: PartnerModule) {
        if m == .growth { (resolve(m) as? Growth)?.start() }
        if m == .carryOver, let root = work.root, (try? CarryArchive(root: root).inspect()) != nil { resolve(m) }
        if m == .contextAlerts, work.defaults?.data(forKey: ContextAlerts.key) != nil {
            (resolve(m) as? ContextAlerts)?.configure()
        }
        if m == .timePrice, work.defaults?.data(forKey: TimePrice.key) != nil {
            (resolve(m) as? TimePrice)?.schedule()
        }
    }
    @objc func resumeContext() {
        guard !app.deskGuard.active, !work.rest.sleeping else { return }
        (sessions[.contextAlerts] as? ContextAlerts)?.configure()
        (sessions[.growth] as? Growth)?.refresh()
        deliverWaitIfReady()
    }
    private var blocked: Bool { app.deskGuard.active || app.pet.capturing || app.pet.temporarilyHidden }
    func deliverWaitIfReady() {
        guard let text = pendingWait, !blocked else { return }
        pendingWait = nil
        notify(text, from: .groupWait)
    }
    func notify(_ text: String, from module: PartnerModule) {
        guard app.modules.allows(module) else { return }
        if module == .groupWait {
            // Just the last aggregate outcome, never the monitored pixels or a task title.
            pendingWait = blocked ? String(text.prefix(140)) : nil
            if blocked { return }
        }
        guard !app.deskGuard.active, !app.pet.capturing, !work.rest.deferMessage(text) else { return }
        if app.pet.settings.enabled && (module == .groupWait || module == .episode) {
            app.pet.summon(at: NSEvent.mouseLocation)
        }
        visibleReminder = module
        let notice = WatchNotice(
            text, image: nil, source: module.title, close: { [weak self] in self?.dismissMessage() })
        app.pet.companion.present(notice, duration: module == .contextAlerts ? 26 : 12)
    }
    func dismissNotice(from module: PartnerModule) {
        if visibleReminder == module { dismissMessage() }
    }
    private func dismissMessage() {
        app.pet?.companion.dismiss()
        visibleReminder = nil
    }
    func willCapture() {
        for key in [PartnerModule.cameraScan, .requests, .tutorial] { sessions[key]?.suspend() }
    }
    @objc func suspend() {
        dismissMessage()
        for session in Array(sessions.values) { session.suspend() }
    }
    func shutdown() {
        pendingWait = nil
        dismissMessage()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for session in Array(sessions.values) { session.stop() }
        sessions.removeAll()
    }
    func menu(_ menu: NSMenu, editor: ShotPanel, source: RegionSource?) {
        let tools: [PartnerModule] = [.requests, .tutorial, .timePrice, .solutions]
        let available = tools.filter { app.modules.allows($0) }
        if !available.isEmpty { menu.addItem(.separator()) }
        for m in available {
            menu.addItem(
                CommandItem(m.title) { [weak self, weak editor] in
                    guard let self, let editor, let image = editor.companionImage(),
                        let receiver = resolve(m) as? PictureReceiver
                    else { return }
                    receiver.accept(
                        image, source: editor.canvas.marks.contains(where: { $0.tool == .mask }) ? nil : source)
                })
        }
    }
}

extension Workbench {
    var growth: Growth? { plus[.growth] as? Growth }
    var buttons: ButtonShelf? { plus[.moveButton] as? ButtonShelf }
    var grouped: GroupWait? { plus[.groupWait] as? GroupWait }
    func expenseDraft(_ cents: Int) {
        guard app.modules.allows(.quickLog) else {
            app.modules.show("quickLog")
            return
        }
        quickLog.show("现在花了" + Money.format(cents) + "元")
    }
}

extension ImageOps {
    static func compact(_ image: CGImage, edge: Int = 1800) -> CGImage? {
        let size = max(image.width, image.height)
        if size <= edge { return image }
        return fit(image, width: max(1, image.width * edge / size), height: max(1, image.height * edge / size))
    }

    @MainActor static func chooseImage() -> CGImage? {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.image]
        guard open.runModal() == .OK, let url = open.url else { return nil }
        guard let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 32 * 1_048_576,
            let data = try? Data(contentsOf: url, options: .mappedIfSafe), let image = decoded(data)
        else {
            explain("无法读取图片", "请选择 32 MiB 以内、不超过 2400 万像素的图片。")
            return nil
        }
        return image
    }
}
