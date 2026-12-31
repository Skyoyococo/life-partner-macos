import AppKit
import BuddyCore
import SwiftUI
import Translation

struct CaptionSettings: Codable, Equatable {
    var font = 19.0
    var opacity = 0.94
    var night = true
    var fixed = true
    var direction = 0
    var interval = 0.8
}

@MainActor final class SubtitleSession: ObservableObject, ScreenJob {
    let id = "caption." + UUID().uuidString
    let source: RegionSource
    unowned let work: Workbench
    private var job: Task<Void, Never>?
    private var tapeID: UUID?
    private var cache = [String: String]()
    @Published var options: CaptionSettings { didSet { apply() } }
    @Published private(set) var paused = true
    @Published private(set) var line = ""
    @Published var translated = ""
    @Published var message = "等待字幕…"
    @Published var word = ""
    var label: String { "双语字幕 · " + source.name }
    var panel: DeskPanel? { work.windows[id] }
    var passing: Bool { panel?.ignoresMouseEvents == true }
    var toChinese: Bool { options.direction == 0 ? ShotTranslation.prefersChinese(line) : options.direction == 1 }
    init(work: Workbench, source: RegionSource) {
        self.work = work
        self.source = source
        options =
            work.defaults?.data(forKey: "caption.options").flatMap {
                try? JSONDecoder().decode(CaptionSettings.self, from: $0)
            } ?? CaptionSettings()
    }
    func open() {
        let panel = work.windows.present(
            id, label, 654, 182, peek: true,
            onClose: { [weak self] in
                guard let self else { return }
                pause()
                work.capture.live.removeJob(self)
            }, content: { CaptionView(session: self) })
        panel.titleVisibility = .hidden
        panel.styleMask.insert(.fullSizeContentView)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.contentMinSize = NSSize(width: 370, height: 128)
        if let area = panel.screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: area.minY + 38))
        }
        work.capture.live.addJob(self)
        apply()
        resume()
    }
    private func apply() {
        work.defaults?.set(try? JSONEncoder().encode(options), forKey: "caption.options")
        panel?.level = options.fixed ? .floating : .normal
        panel?.alphaValue = max(0.3, min(1, options.opacity))
        panel?.appearance = NSAppearance(named: options.night ? .darkAqua : .aqua)
    }
    func resume() {
        guard paused, !work.app.deskGuard.active else { return }
        paused = false
        message = "正在识别 · " + source.name
        let ocr = CaptionOCR()
        job = Task { [weak self, source] in
            defer { Task { await ocr.close() } }
            do {
                var prev = [UInt8]()
                var fresh = Date.distantPast
                while !Task.isCancelled {
                    let frame = try await source.snapshot()
                    try Task.checkCancellation()
                    let sample = LiveSession.sample(frame)
                    guard !sample.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                    if prev != sample {
                        prev = sample
                        let text = try await ocr.text(frame)
                        try Task.checkCancellation()
                        if !text.isEmpty || -fresh.timeIntervalSinceNow >= 1.1 {
                            self?.use(text)
                            if !text.isEmpty { fresh = Date() }
                        } else {
                            prev = []
                        }
                    }
                    guard let delay = self?.options.interval else { return }
                    try await Task.sleep(for: .seconds(delay))
                }
            } catch {
                if !Task.isCancelled {
                    self?.pause()
                    self?.message = "画面中断 · 请核对来源或重新框选"
                }
            }
        }
    }
    func use(_ value: String, force: Bool = false) {
        if line == value && !force {
            if value.isEmpty { message = "未识别到字幕 · 请尽量只框选字幕行" } else { message = "点英文单词查词" }
            return
        }
        line = value
        translated = cache[cacheKey] ?? ""
        tapeID = work.replay.accept(
            line, translated, stream: id, toChinese: toChinese, window: source.windowID, pid: source.ownerPID)
        message = value.isEmpty ? "等待字幕…" : "点英文单词查词"
    }
    var cacheKey: String { (toChinese ? "zh:" : "en:") + line }
    func received(_ value: String, for key: String) {
        guard key == cacheKey, !value.isEmpty else { return }
        if cache.count >= 32 { cache.removeAll(keepingCapacity: true) }
        cache[key] = value
        translated = value
        work.replay.translated(value, for: tapeID)
        work.activity.count(.translation)
    }
    func pause() {
        paused = true
        job?.cancel()
        job = nil
        message = "已暂停"
    }
    func stop() {
        pause()
        if panel != nil { work.windows.close(id) } else { work.capture.live.removeJob(self) }
    }
    func through() {
        panel?.ignoresMouseEvents = true
        if let panel { panel.resignKey() }
    }
    func restoreInteraction() { panel?.ignoresMouseEvents = false }
    func menu() -> NSMenu {
        let menu = NSMenu()
        if work.app.modules.allows(.replay) {
            menu.addItem(CommandItem("刚才那句") { [weak self] in self?.work.replay.show() })
        }
        menu.addItem(
            CommandItem(paused ? "继续识别" : "暂停识别") { [weak self] in
                if self?.paused == true { self?.resume() } else { self?.pause() }
            })
        menu.addItem(
            CommandItem("显示字幕并恢复操作") { [weak self] in
                self?.restoreInteraction()
                self?.panel?.orderFrontRegardless()
            })
        menu.addItem(
            CommandItem("点击穿透", checked: passing) { [weak self] in
                if self?.passing == true { self?.restoreInteraction() } else { self?.through() }
            })
        menu.addItem(CommandItem("关闭字幕") { [weak self] in self?.stop() })
        return menu
    }
}

extension Workbench {
    @discardableResult func openExtra(_ tool: RegionTool, source: RegionSource) -> Bool {
        guard !app.deskGuard.active else { return false }
        switch tool {
        case .sharing: return phone.share(source)
        case .gif:
            GifRecorder(self, source: source).open()
            return true
        case .scroll:
            guard source.size.width >= 32, source.size.height >= 44 else {
                explain("选区太小", "请框选包含滚动内容的区域。")
                return false
            }
            ScrollSession(self, source: source).open()
            return true
        case .subtitle:
            guard source.size.width >= 28, source.size.height >= 8 else {
                explain("选区太小", "请将屏幕上的字幕整行框进来。")
                return false
            }
            if let previous = capture.live.extras.first(where: { $0 is SubtitleSession }) { previous.stop() }
            SubtitleSession(work: self, source: source).open()
            return true
        default: return false
        }
    }
    func resting(_ asleep: Bool) {
        if asleep {
            arcade.interrupt("桌宠已休息", always: true)
            pins.stop()
            phone.region?.pause()
            if rest.options.pausePins {
                for case let lens as MagnifyingGlass in capture.live.extras where !lens.paused {
                    lens.pause()
                    rest.deferMessage("放大镜已暂停，可从眼睛菜单继续")
                }
                for case let s as SubtitleSession in capture.live.extras where !s.paused {
                    s.pause()
                    rest.deferMessage("双语字幕已暂停，可从眼睛菜单继续")
                }
            }
        }
    }
}
