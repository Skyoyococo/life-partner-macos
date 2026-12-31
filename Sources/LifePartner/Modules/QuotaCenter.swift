import AppKit
import BuddyCore
import SwiftUI

/// Both data sources are opt-in. Opening this window never starts an external process.
@MainActor final class QuotaCenter: ObservableObject {
    unowned let app: AppDelegate
    private let defaults: UserDefaults?
    private let days: LocalShelf<QuotaDay>
    private let pipe = PartnerPipe<ClaudeLimits>()
    private let channel: URL?
    private var watch = QuotaWatch()
    private var timer: Timer?
    private var job: Task<Void, Never>?
    private var loaded = false
    private var canWrite = true
    static let intervals = [15, 30, 60, 120]
    static let thresholds = [5, 10, 15, 20, 30, 50]
    @Published private(set) var readings = [QuotaReading]()
    @Published private(set) var history = [QuotaDay]()
    @Published private(set) var failure = ""
    @Published private(set) var message = ""
    @Published private(set) var storageError = ""
    @Published private(set) var busy = false
    @Published private(set) var listening: Bool
    @Published private(set) var overridePath: String
    @Published private(set) var automatic: Bool
    @Published var minutes: Int {
        didSet {
            defaults?.set(minutes, forKey: "quota.minutes")
            if automatic && !busy { schedule() }
        }
    }
    @Published var threshold: Int {
        didSet {
            defaults?.set(threshold, forKey: "quota.threshold")
            watch = QuotaWatch()
            app.pet.quota.dismiss()
        }
    }
    @Published var notices: Bool {
        didSet {
            defaults?.set(notices, forKey: "quota.notices")
            watch = QuotaWatch()
            if !notices { app.pet.quota.dismiss() }
        }
    }
    @Published var logDays: Bool {
        didSet { defaults?.set(logDays, forKey: "quota.days") }
    }
    var idle: Bool { job == nil && !pipe.active && timer == nil }
    @Published private(set) var nextCheck: Date?
    var detected: URL? { CodexQuota.executable(override: overridePath) }
    private var enabled: Bool { app.modules.allows(.quota) }
    init(_ app: AppDelegate, root: URL?, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        days = LocalShelf(root, "quota-days-v1.json")
        channel = root?.appendingPathComponent(ClaudeLimits.pipeName)
        let requested = defaults?.integer(forKey: "quota.minutes") ?? 0
        minutes = Self.intervals.contains(requested) ? requested : 30
        let low = defaults?.integer(forKey: "quota.threshold") ?? 0
        threshold = Self.thresholds.contains(low) ? low : 15
        notices = defaults?.object(forKey: "quota.notices") as? Bool ?? true
        logDays = defaults?.object(forKey: "quota.days") as? Bool ?? true
        overridePath = defaults?.string(forKey: "quota.executable") ?? ""
        listening = defaults?.bool(forKey: "quota.claude") ?? false
        automatic = defaults?.bool(forKey: "quota.auto") ?? false
    }
    func connect() {
        app.modules.register(
            .quota,
            state: { [weak self] in
                guard let self, !idle else { return nil }
                if busy { return "查询中" }
                if pipe.active && timer != nil { return "两项已接入" }
                return pipe.active ? "本机接收中" : "定时查询"
            },
            change: { [weak self] on in
                guard let self else { return }
                guard on else {
                    stop()
                    return
                }
                if listening { setListening(true) }
                if automatic { fetch() }
            })
    }
    func show() {
        guard enabled, !app.deskGuard.active, !app.pet.capturing else { return }
        loadDays()
        app.pet.quota.dismiss()
        app.workbench.windows.present(
            "quota", "AI 额度管家", 595, 510,
            onClose: { [weak self] in
                guard let self else { return }
                if !automatic { cancelFetch() }
                message = ""
                unloadDays()
            }, content: { QuotaPanel(center: self) })
    }
    func stop() {
        cancelFetch()
        pipe.stop()
        readings = []
        watch = QuotaWatch()
        message = ""
        failure = ""
        unloadDays()
        app.pet?.quota.dismiss()
    }
    private func cancelFetch() {
        timer?.invalidate()
        timer = nil
        nextCheck = nil
        job?.cancel()
        job = nil
        busy = false
    }
    func setAutomatic(_ on: Bool) {
        guard enabled else { return }
        automatic = on
        defaults?.set(on, forKey: "quota.auto")
        if on { fetch() } else { cancelFetch() }
    }
    private func schedule() {
        timer?.invalidate()
        timer = nil
        nextCheck = nil
        guard enabled, automatic, defaults != nil else { return }
        let fire = QuotaWatch.nextCheck(now: Date(), minutes: minutes, readings: readings)
        let t = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.enabled, self.automatic else { return }
                self.fetch()
            }
        }
        t.tolerance = 15
        timer = t
        nextCheck = fire
        RunLoop.main.add(t, forMode: .common)
    }
    func fetch() {
        guard enabled, job == nil else { return }
        guard defaults != nil else {
            failure = "演示环境不连接真实账户。"
            return
        }
        guard let exe = detected else {
            failure = CodexQuota.Issue.missing.localizedDescription
            schedule()
            return
        }
        timer?.invalidate()
        timer = nil
        nextCheck = nil
        busy = true
        failure = ""
        job = Task { [weak self] in
            let worker = Task.detached(priority: .utility) { try CodexQuota.read(executable: exe) }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, let self, enabled else { return }
            job = nil
            busy = false
            switch result {
            case .success(let samples): receive(samples)
            case .failure(let error): failure = error.localizedDescription
            }
            schedule()
        }
    }
    func choosePath(reset: Bool = false) {
        guard enabled, !busy else { return }
        var path = ""
        if !reset {
            let picker = NSOpenPanel()
            picker.message = "仅选择你信任的 codex 命令行程序。查询时将运行它的 app-server 子命令。"
            picker.showsHiddenFiles = true
            picker.treatsFilePackagesAsDirectories = true
            picker.prompt = "选择"
            guard picker.runModal() == .OK, let url = picker.url else { return }
            guard CodexQuota.executable(override: url.path) != nil else {
                message = "请选择名为 codex 的可执行文件。"
                return
            }
            path = url.path
        }
        overridePath = path
        defaults?.set(path, forKey: "quota.executable")
        failure = ""
        readings.removeAll { $0.service == .codex }
        message = path.isEmpty ? "已恢复自动查找。" : "已更新命令行路径。"
        if automatic { fetch() }
    }
    func setListening(_ on: Bool) {
        guard enabled else { return }
        if on {
            guard let channel, defaults != nil else {
                message = "演示环境不接收外部数据。"
                return
            }
            do {
                try FileManager.default.createDirectory(
                    at: channel.deletingLastPathComponent(), withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                try pipe.start(channel) { [weak self] in self?.receive(QuotaReading.claude($0)) }
                message = "正在等待 Claude Code 状态栏发送额度。"
            } catch {
                listening = false
                message = "无法建立本机通道，请检查是否同时打开了多个 Life Partner。"
                return
            }
        } else {
            pipe.stop()
            readings.removeAll { $0.service == .claude }
            app.pet.quota.dismiss()
            message = "已停止接收。可通过下方按钮移除已接入的状态栏。"
        }
        listening = on
        defaults?.set(on, forKey: "quota.claude")
    }
    func configure(install: Bool, copy: Bool = false) {
        let helper = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("PartnerSignal")
        guard enabled, defaults != nil, let channel, FileManager.default.isExecutableFile(atPath: helper.path)
        else {
            message = "请使用完整安装包中的 Life Partner。"
            return
        }
        do {
            let status = try PartnerConfiguration.update(
                agent: .claude, install: install, copy: copy, board: app.workbench.board, statusLine: true
            ) { before in
                try ClaudeLimits.merge(existing: before, helper: helper.path, pipe: channel.path, install: install)
            }
            if let status {
                message = status
                return
            }
            setListening(install)
            if install && listening { message = "已接入。请在 Claude Code 开启新会话，等待第一条回复。" }
            if !install { message = "已移除本工具的状态栏，重开会话生效。" }
        } catch { message = error.localizedDescription }
    }
    private func loadDays() {
        guard !loaded else { return }
        loaded = true
        do {
            var ids = Set<String>()
            let rows = try days.read().filter { ids.insert($0.id).inserted }
            history = QuotaDay.include([], in: rows, now: Date())
            canWrite = true
            storageError = ""
            if history.count < rows.count { try days.write(history) }
        } catch {
            canWrite = false
            storageError = "无法读取每日记录，已保留原文件。"
        }
    }
    private func unloadDays() {
        loaded = false
        history = []
        storageError = ""
    }
    func clearDays() {
        guard enabled, canWrite else { return }
        do {
            try days.write([])
            history = []
            storageError = ""
        } catch { storageError = "无法清空每日记录。" }
    }
    func receive(_ samples: [QuotaReading]) {
        guard enabled, let first = samples.first else { return }
        let now = Date()
        let old = readings.filter { $0.service == first.service }
        // Claude can emit a status line many times for the same turn.
        let repeated =
            old.count == samples.count
            && zip(old, samples).allSatisfy { a, b in
                a.id == b.id && a.minutes == b.minutes && a.used == b.used && a.reset == b.reset
                    && Calendar.current.isDate(a.sampled, inSameDayAs: b.sampled)
                    && b.sampled.timeIntervalSince(a.sampled) < 60
            }
        if repeated && first.service == .claude { return }
        readings = readings.filter { $0.service != first.service } + samples
        if logDays {
            loadDays()
            if canWrite {
                let updated = QuotaDay.include(samples, in: history, now: now)
                if updated != history {
                    do {
                        try days.write(updated)
                        history = updated
                        storageError = ""
                    } catch { storageError = "无法保存本次每日记录，请检查磁盘空间。" }
                }
            }
            if app.workbench.windows["quota"] == nil { unloadDays() }
        }
        guard notices else { return }
        var low: QuotaReading?
        var restored: QuotaReading?
        for sample in samples {
            switch watch.update(sample, threshold: threshold) {
            case .low: if sample.left < (low?.left ?? 101) { low = sample }
            case .restored: restored = sample
            case nil: break
            }
        }
        guard let row = low ?? restored, !app.deskGuard.active, !app.pet.capturing, !app.pet.temporarilyHidden,
            !app.workbench.routines.hasHidden
        else { return }
        let title = row.service.rawValue + (low == nil ? " 额度已回升" : " 额度偏低")
        if app.workbench.rest.deferMessage(title) { return }
        app.pet.view?.react(low == nil ? "receive" : "point")
        let detail = row.period + "额度还剩 " + row.left.formatted(.number.precision(.fractionLength(0...1))) + "%"
        app.pet.quota.present(
            PartnerNotice(
                title, detail, action: "查看", open: { [weak self] in self?.show() },
                close: { [weak self] in self?.app.pet.quota.dismiss() }), duration: 15)
    }
}
