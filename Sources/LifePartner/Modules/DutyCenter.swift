import AppKit
import BuddyCore
import Darwin
import SwiftUI

typealias DutyPipe = PartnerPipe<DutyPulse>
@MainActor final class PartnerPipe<Event: PartnerFrame> {
    private var source: DispatchSourceRead?
    private var path: URL?
    // Darwin does not support flock on a FIFO. Lock a private sibling instead.
    private var lockFD: Int32 = -1
    private var inode: ino_t?
    private var frames = PartnerFrames<Event>()
    var active: Bool { source != nil }
    func start(_ file: URL, receive: @escaping @MainActor (Event) -> Void) throws {
        stop()
        let lock = open(file.path + ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard lock >= 0 else { throw POSIXError(.EACCES) }
        defer { if lockFD != lock { close(lock) } }
        var details = stat()
        guard fstat(lock, &details) == 0, details.st_mode & S_IFMT == S_IFREG,
            details.st_uid == getuid(), details.st_mode & 0o077 == 0,
            flock(lock, LOCK_EX | LOCK_NB) == 0
        else { throw POSIXError(.EBUSY) }
        if mkfifo(file.path, 0o600) != 0 && errno != EEXIST { throw POSIXError(.EACCES) }
        var attr = stat()
        guard lstat(file.path, &attr) == 0, attr.st_mode & S_IFMT == S_IFIFO,
            attr.st_uid == getuid(), attr.st_mode & 0o077 == 0
        else { throw POSIXError(.EPERM) }
        let fd = open(file.path, O_RDWR | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(.EBUSY) }
        var opened = stat()
        guard fstat(fd, &opened) == 0, opened.st_ino == attr.st_ino, opened.st_dev == attr.st_dev else {
            close(fd)
            throw POSIXError(.EBUSY)
        }
        lockFD = lock
        path = file
        inode = attr.st_ino
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source = s
        s.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.source?.handle == UInt(fd) else { return }
                var buf = [UInt8](repeating: 0, count: 8192)
                let n = Darwin.read(fd, &buf, buf.count)
                guard n > 0 else { return }
                for event in self.frames.feed(Data(buf.prefix(n))) { receive(event) }
            }
        }
        s.setCancelHandler { close(fd) }
        s.resume()
    }
    func stop() {
        var attr = stat()
        if let path, lstat(path.path, &attr) == 0, attr.st_ino == inode, attr.st_mode & S_IFMT == S_IFIFO {
            unlink(path.path)
        }
        path = nil
        inode = nil
        source?.cancel()
        source = nil
        frames = PartnerFrames<Event>()
        if lockFD >= 0 {
            close(lockFD)
            lockFD = -1
        }
    }
}

@MainActor final class DutyCenter: ObservableObject {
    unowned let app: AppDelegate
    private let defaults: UserDefaults?
    let power: TaskAwake
    private let inbox = DutyPipe()
    var running: Bool { inbox.active }
    private var pipe: URL? { app.workbench.root?.appendingPathComponent(DutyPulse.pipeName) }
    private var helper: URL {
        Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("PartnerSignal")
    }
    @Published private(set) var board = DutyBoard()
    @Published private(set) var message = ""
    @Published private(set) var listening: Bool
    @Published var quiet = false { didSet { refreshPet() } }
    @Published var completed: Bool { didSet { defaults?.set(completed, forKey: "duty.completed") } }
    @Published var failed: Bool { didSet { defaults?.set(failed, forKey: "duty.failed") } }
    @Published var jumpToCodex: Bool { didSet { defaults?.set(jumpToCodex, forKey: "duty.codexThread") } }
    @Published var target: String { didSet { defaults?.set(target, forKey: "duty.host") } }
    private var notified: String?
    var primary: DutyItem? {
        board.waiting.first ?? board.items.first(where: { $0.pulse.phase == .failed }) ?? board.items.first
    }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        power = TaskAwake(defaults)
        listening = defaults?.bool(forKey: "duty.on") ?? false
        completed = defaults?.bool(forKey: "duty.completed") ?? false
        failed = defaults?.object(forKey: "duty.failed") as? Bool ?? true
        jumpToCodex = defaults?.object(forKey: "duty.codexThread") as? Bool ?? true
        target = defaults?.string(forKey: "duty.host") ?? ""
    }
    func connect() {
        app.modules.register(
            .awake,
            state: { [weak self] in
                guard let self, power.jobs > 0 else { return nil }
                return power.status
            },
            change: { [weak self] on in
                guard let self else { return }
                power.configure(on, board: board)
            })
        app.modules.register(
            .duty,
            state: { [weak self] in
                guard let self, running else { return nil }
                return board.waiting.isEmpty ? "接收中" : "\(board.waiting.count) 项待处理"
            },
            change: { [weak self] enabled in
                guard let self else { return }
                if enabled && listening { setListening(true) }
                if !enabled { stop() }
            })
    }
    func setListening(_ enabled: Bool) {
        if enabled {
            guard let pipe, app.modules.allows(.duty) else {
                message = "演示环境不接入真实任务"
                return
            }
            do {
                try inbox.start(pipe) { [weak self] in self?.receive($0) }
                message = "已开始接收本机事件，接入的工具发来状态后会在这里出现。"
            } catch {
                message = "无法建立本机事件通道。请检查是否已打开另一个 Life Partner。"
                listening = false
                return
            }
        } else {
            stop()
            message = "已停止值班，外部事件将被忽略。"
        }
        listening = enabled
        defaults?.set(enabled, forKey: "duty.on")
    }
    func stop() {
        inbox.stop()
        power.stop()
        board = DutyBoard()
        app.workbench?.grouped?.reconcileJobs()
        notified = nil
        app.pet?.assignment.dismiss()
        app.pet?.view?.job = nil
    }
    func refreshPet() {
        app.pet?.view?.job = quiet ? nil : primary?.pulse.phase
        app.workbench?.drawer.updateDuty(quiet ? nil : primary?.pulse.phase)
        if quiet { app.pet?.assignment.dismiss() }
    }
    func receive(_ pulse: DutyPulse) {
        guard app.modules.allows(.duty), pulse.valid else { return }
        let changed = board.receive(pulse)
        power.update(board, pulse: pulse)
        guard changed else { return }
        if notified == pulse.id {
            app.pet.assignment.dismiss()
            notified = nil
        }
        refreshPet()
        if pulse.phase == .complete || pulse.phase == .failed || pulse.phase == .waiting {
            app.workbench.taskCompleted()
        }
        if let group = app.workbench.grouped {
            let terminal = pulse.phase == .complete || pulse.phase == .failed || pulse.phase == .ended
            let merged = terminal && group.signal(.job(pulse.id), ok: pulse.phase == .complete)
            group.reconcileJobs()
            if merged { return }
        }
        guard !quiet, !app.deskGuard.active, !app.pet.temporarilyHidden else { return }
        guard
            pulse.phase == .waiting || (pulse.phase == .failed && failed)
                || (pulse.phase == .complete && completed)
        else { return }
        guard pulse.phase == .waiting || board.waiting.isEmpty else { return }
        let title = pulse.agent.title + " · " + pulse.phase.title
        if app.workbench.rest.deferMessage(title) { return }
        notified = pulse.id
        if app.pet.panel != nil && !app.pet.capturing { app.pet.summon(at: NSEvent.mouseLocation) }
        app.pet.view?.react(pulse.phase == .complete ? "receive" : "point")
        let detail =
            pulse.phase == .waiting
            ? "有 \(board.waiting.count) 项在等你，回去看看吧。" : pulse.phase == .failed ? "需要你检查一下这项任务。" : "刚才等的任务有新结果了。"
        app.pet.assignment.present(
            PartnerNotice(
                title, detail, action: "查看",
                open: { [weak self] in
                    guard let self, !app.deskGuard.active else { return }
                    app.pet.assignment.dismiss()
                    _ = focus(pulse.id)
                }, close: { [weak self] in self?.app.pet.assignment.dismiss() }), duration: 24)
    }
    func forget(_ id: String) {
        board.forget(id)
        app.workbench.grouped?.reconcileJobs()
        power.update(board)
        if notified == id {
            app.pet.assignment.dismiss()
            notified = nil
        }
        refreshPet()
    }
    @discardableResult func focus(_ id: String) -> Bool {
        guard app.modules.allows(.duty), !app.deskGuard.active, !app.pet.capturing, !app.pet.temporarilyHidden,
            let item = board.items.first(where: { $0.id == id })
        else { return false }
        let pulse = item.pulse
        if pulse.agent == .demo || defaults == nil {
            show()
            message = "这是模拟任务，未操作其他应用。"
            return true
        }
        if pulse.agent == .codex, jumpToCodex, let uuid = UUID(uuidString: pulse.session),
            let url = URL(string: "codex://threads/" + uuid.uuidString.lowercased()),
            let handler = NSWorkspace.shared.urlForApplication(toOpen: url),
            Bundle(url: handler)?.bundleIdentifier == "com.openai.codex",
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").contains(where: {
                !$0.isTerminated
            })
        {
            NSWorkspace.shared.open(
                [url], withApplicationAt: handler, configuration: NSWorkspace.OpenConfiguration(),
                completionHandler: nil)
            return true
        }
        let fallback =
            target.isEmpty ? (pulse.agent == .codex ? "com.openai.codex" : "com.apple.Terminal") : target
        if let host = NSRunningApplication.runningApplications(withBundleIdentifier: fallback).first(where: {
            !$0.isTerminated
        }) {
            host.unhide()
            return host.activate(options: [])
        }
        show()
        message = "对应客户端尚未运行，请在下方选择一个已打开的目标应用。"
        return false
    }
    func show() {
        guard app.modules.allows(.duty), !app.deskGuard.active else { return }
        app.workbench.windows.present("duty", "Life Partner · 小青值班", 614, 478) { DutyPanel(duty: self) }
    }
    func demo(_ phase: DutyPhase) { receive(DutyPulse(agent: .demo, session: "sample", phase: phase)) }
    func configure(_ agent: DutyAgent, install: Bool, copy: Bool = false) {
        guard let pipe, defaults != nil, FileManager.default.isExecutableFile(atPath: helper.path) else {
            message = "请使用完整安装包里的 Life Partner。"
            return
        }
        do {
            let status = try PartnerConfiguration.update(
                agent: agent, install: install, copy: copy, board: app.workbench.board, statusLine: false
            ) { before in
                try DutyHooks.merge(
                    existing: before, agent: agent, helper: helper.path, pipe: pipe.path, install: install)
            }
            if let status {
                message = status
                return
            }
            if install && !running { setListening(true) }
            message = install ? "已合并。请在客户端检查新钩子并重开会话。Codex CLI 用 /hooks 复核。" : "已移除本工具钩子，请在客户端开启新会话。"
        } catch { message = "未能完成配置。" + error.localizedDescription }
    }
    func copyBuild() {
        copyText(DutyHooks.buildExample(helper: helper.path), to: app.workbench.board)
        message = "已复制 Swift 编译示例。可以替换构建命令和项目代号。"
    }
}

@MainActor final class PartnerNotice: CanvasView {
    let title: String, detail: String
    init(
        _ title: String, _ detail: String, action: String, open: @escaping () -> Void, close: @escaping () -> Void
    ) {
        self.title = title
        self.detail = detail
        super.init(frame: NSRect(x: 0, y: 0, width: 337, height: 93))
        let button = ActionButton(action, action: open)
        button.frame = NSRect(x: 241, y: 25, width: 81, height: 39)
        button.paint = { r, hover in
            box(r, 12, hover ? .accent : .ink)
            text(action, r, 13, .semibold, .white, .center)
        }
        addSubview(button)
        let dismiss = iconButton("xmark", "忽略提醒")
        dismiss.actionBlock = close
        dismiss.frame = NSRect(x: 308, y: 1, width: 26, height: 24)
        addSubview(dismiss)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        box(bounds, 17, .paper)
        text(title, NSRect(x: 16, y: 15, width: 218, height: 28), 16, .bold, .ink, .left, fit: true)
        text(detail, NSRect(x: 16, y: 45, width: 218, height: 30), 12, .regular, .muted, .left, fit: true)
    }
}
