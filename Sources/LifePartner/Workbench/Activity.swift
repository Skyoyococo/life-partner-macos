import AppKit
import BuddyCore
import SwiftUI

@MainActor final class Activity: NSObject, ObservableObject {
    private(set) var log: ActivityLog
    let file: URL?
    private var company: Date?
    private var waits: [UUID: Date] = [:]
    private var elapsed: [UUID: TimeInterval] = [:]
    private var timer: Timer?
    private var writable = true
    private var pendingWrite: Task<Void, Never>?
    private var lastWrite = -Double.infinity
    let defaults: UserDefaults?
    var autoShow: () -> Void = {}
    private(set) var enabled = true
    private var suspendedEvents = Set<Notification.Name>()
    private var unavailable: Bool { !suspendedEvents.isEmpty }
    @Published var error: String?
    @Published var hidden: Set<String> { didSet { defaults?.set(Array(hidden), forKey: "receipt.hidden") } }
    @Published var scheduled: Int { didSet { defaults?.set(scheduled, forKey: "receipt.time") } }

    init(root: URL?, defaults: UserDefaults?, enabled: Bool = true) {
        self.enabled = enabled
        file = root?.appendingPathComponent("Activity.json")
        self.defaults = defaults
        hidden = Set(defaults?.stringArray(forKey: "receipt.hidden") ?? [])
        scheduled = defaults?.object(forKey: "receipt.time") as? Int ?? -1
        log = ActivityLog()
        super.init()
        if enabled { readLog() }
    }
    private func readLog() {
        writable = true
        if let file, FileManager.default.fileExists(atPath: file.path) {
            do {
                log = try JSONDecoder().decode(ActivityLog.self, from: Data(contentsOf: file))
                error = nil
            } catch {
                writable = false
                self.error = "无法读取工具统计，已保留原文件。"
            }
        }
    }
    var petEnabled = false { didSet { if petEnabled != oldValue { updateCompany() } } }
    func start() {
        if !enabled {
            // Keep unsaved counters if the previous final write failed.
            if error == nil || !writable { readLog() }
            enabled = true
            company = petEnabled ? Date() : nil
        }
        guard file != nil, timer == nil else { return }
        let clock = Timer(timeInterval: 60, target: self, selector: #selector(check), userInfo: nil, repeats: true)
        clock.tolerance = 5
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(suspend(_:)), name: name, object: nil)
        }
        for name in [
            NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(resume(_:)), name: name, object: nil)
        }
    }
    // Sleeping, switching users and switching off a display can overlap.
    @objc private func suspend(_ event: Notification) {
        if suspendedEvents.insert(event.name).inserted { updateCompany() }
    }
    @objc private func resume(_ event: Notification) {
        let matching = [
            NSWorkspace.didWakeNotification: NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidWakeNotification: NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidBecomeActiveNotification: NSWorkspace.sessionDidResignActiveNotification,
        ]
        if let reason = matching[event.name], suspendedEvents.remove(reason) != nil { updateCompany() }
    }
    private func updateCompany() {
        guard enabled else { return }
        checkpoint()
        company = enabled && petEnabled && !unavailable ? Date() : nil
        flush()
    }
    private func checkpoint(_ now: Date = Date()) {
        if let start = company {
            log.duration(.company, from: start, to: now)
            company = now
        }
        for (id, start) in waits {
            log.duration(.waiting, from: start, to: now)
            elapsed[id, default: 0] += max(0, now.timeIntervalSince(start))
            waits[id] = now
        }
    }
    @objc func check() {
        guard enabled else { return }
        let now = Date()
        checkpoint(now)
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if !unavailable, scheduled >= 0, minute >= scheduled, minute - scheduled < 5,
            defaults?.string(forKey: "receipt.shown") != ActivityLog.dayKey(now)
        {
            defaults?.set(ActivityLog.dayKey(now), forKey: "receipt.shown")
            autoShow()
        }
        if minute % 5 == 0, company != nil || !waits.isEmpty { flush() }
    }
    func updateWait(_ id: UUID, running: Bool) {
        guard enabled else { return }
        let now = Date()
        checkpoint(now)
        waits[id] = running ? now : nil
    }
    func endWait(_ id: UUID, completed family: String?) {
        guard enabled else { return }
        updateWait(id, running: false)
        let seconds = elapsed.removeValue(forKey: id) ?? 0
        if let family { log.completed(family, seconds: seconds) }
        flush()
    }
    func count(_ metric: LogMetric, by n: Int = 1) {
        guard enabled else { return }
        log.add(metric, Double(n))
        // Write the first event immediately. Group rapid follow-up events, such as translations.
        guard file != nil, writable, pendingWrite == nil else { return }
        let delay = 2 - (ProcessInfo.processInfo.systemUptime - lastWrite)
        if delay <= 0 {
            flush()
            return
        }
        pendingWrite = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.flush()
        }
    }
    func snapshot() -> ActivityLog {
        checkpoint()
        return log
    }
    func stop() {
        guard enabled else { return }
        enabled = false
        timer?.invalidate()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        checkpoint()
        company = nil
        waits.removeAll()
        elapsed.removeAll()
        suspendedEvents.removeAll()
        flush()
        if error == nil && file != nil { log = ActivityLog() }
    }
    private func flush() {
        pendingWrite?.cancel()
        pendingWrite = nil
        guard let file, writable else { return }
        lastWrite = ProcessInfo.processInfo.systemUptime
        do {
            try JSONEncoder().encode(log).write(to: file, options: .atomic)
            if error != nil { error = nil }
        } catch { if self.error == nil { self.error = "工具统计保存失败，请检查可用空间。" } }
    }
}
