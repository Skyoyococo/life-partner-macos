import AppKit
import BuddyCore
import SwiftUI

/// A carried screen task is a settings draft. It never contains screen
/// coordinates, a process ID, captured pixels or an automatic routine.
struct WatchDraft: Codable, Equatable {
    let mode: String
    let text: String
    let level: Double
    let seconds: Int
    let picture: Bool
    let wait: String
    init(_ settings: WatchSettings) {
        mode = settings.family
        switch settings.rule {
        case .change(let threshold):
            level = threshold
            text = ""
        case .appears(let t), .disappears(let t):
            level = 0
            text = String(t.prefix(240))
        }
        seconds = settings.seconds
        picture = settings.preview
        wait = settings.pastime.rawValue
    }
    var confirmed: WatchSettings? {
        guard [2, 5, 10, 15, 30, 60, 120, 300].contains(seconds), text.count <= 240,
            let pastime = Pastime(rawValue: wait)
        else { return nil }
        let rule: WatchRule
        switch mode {
        case "change" where [0.005, 0.03, 0.12].contains(level): rule = .change(level)
        case "appears" where !text.isEmpty: rule = .appears(text)
        case "disappears" where !text.isEmpty: rule = .disappears(text)
        default: return nil
        }
        return WatchSettings(rule: rule, seconds: seconds, preview: picture, pastime: pastime)
    }
}
struct AlarmDraft: Codable {
    let action: String
    let minutes: Int
}

@MainActor final class CarryOver: NSObject, CompanionSession, ObservableObject {
    typealias Part = CarryManifest.Part
    struct Choice: Identifiable {
        enum Origin {
            case backpack(UUID)
            case history(Int, Int)
            case editor(UUID)
            case watch(UUID)
            case task(String)
            case timer(Date)
        }
        let id = UUID()
        let kind: Part.Kind
        let label: String
        let origin: Origin
    }
    struct Draft: Identifiable {
        let id: UUID
        let title: String
        let watch: WatchSettings?
        let alarm: AlarmDraft?
    }
    unowned let work: Workbench
    let archive: CarryArchive
    private let scratch: URL?
    private var expiry: Timer?
    @Published var manifest: CarryManifest?
    @Published var restoring = false
    @Published var message = ""
    @Published var hours = 4
    @Published var choices = [Choice]()
    @Published var selected = Set<UUID>()
    @Published var drafts = [Draft]()
    @Published var revealed = false
    @Published var invalid = false
    private var imported = Set<UUID>()
    var activity: String? {
        if let manifest { return "\(manifest.parts.count) 项待取回" }
        return invalid ? "需检查临时行李" : nil
    }
    init(_ work: Workbench) {
        self.work = work
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(
            "LP-" + UUID().uuidString, isDirectory: true)
        scratch = work.root == nil ? tmp : nil
        archive = CarryArchive(root: work.root ?? tmp)
        super.init()
        reload()
    }
    func show() {
        reload()
        if work.windows["carryOver"] == nil {
            restoring = manifest != nil || invalid
            refresh()
        }
        work.windows.present(
            "carryOver", "临时行李箱", 576, 567,
            onClose: { [weak self] in
                guard let self else { return }
                imported.subtract(drafts.map(\.id))
                selected = []
                choices = []
                revealed = false
                drafts = []
                message = ""
                if activity == nil { stop() }
                work.plus.release(.carryOver, self)
            }
        ) { CarryPanel(model: self) }
    }
    func reload() {
        expiry?.invalidate()
        expiry = nil
        invalid = false
        do {
            manifest = try archive.inspect()
            if let until = manifest?.expires {
                let event = Timer(
                    fireAt: until, interval: 0, target: self, selector: #selector(expired), userInfo: nil,
                    repeats: false)
                RunLoop.main.add(event, forMode: .common)
                expiry = event
            }
        } catch {
            manifest = nil
            invalid = true
            message = error.localizedDescription
        }
    }
    @objc func expired() {
        reload()
        guard manifest == nil else { return }
        imported = []
        selected = []
        drafts = []
        if !invalid { message = "已清理到期的临时行李。" }
        if work.windows["carryOver"] == nil {
            if activity == nil { stop() }
            work.plus.release(.carryOver, self)
        }
    }
    func clear() {
        do {
            try archive.clear()
            imported = []
            drafts = []
            message = "已清空临时行李。"
            reload()
            restoring = false
            refresh()
        } catch { message = "清理未完成。" + error.localizedDescription }
    }
    func suspend() {
        imported.subtract(drafts.map(\.id))
        revealed = false
        selected = []
        choices = []
        drafts = []
    }
    func stop() {
        expiry?.invalidate()
        expiry = nil
        manifest = nil
        invalid = false
        choices = []
        selected = []
        drafts = []
        message = ""
        imported = []
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }
    func refresh() {
        selected = []
        revealed = false
        choices = []
        guard !restoring else { return }
        if work.app.modules.allows(.pocket) {
            for item in work.bag.items where !work.bag.isReading(item) {
                let kind: Part.Kind
                switch item.payload {
                case .file: kind = .file
                case .link: kind = .link
                case .image: kind = .image
                case .text: kind = .text
                }
                let title = kind == .text ? "背包文字 · \(item.memory) 字节" : kind == .link ? "网页链接" : item.title
                choices.append(Choice(kind: kind, label: String(title.prefix(80)), origin: .backpack(item.id)))
            }
        }
        let clip = work.app.clipboard!
        if clip.enabled && clip.moduleEnabled && !clip.suspended {
            for (i, value) in clip.items.enumerated() where ClipboardHistory.recordable(value) {
                choices.append(
                    Choice(
                        kind: .clip, label: "第 \(i+1) 条 · \(value.count) 字", origin: .history(i, value.hashValue)))
            }
        }
        if work.app.modules.allows(.screenshots) {
            for (i, shot) in work.capture.editors.enumerated() {
                let size = shot.canvas.image.size
                choices.append(
                    Choice(
                        kind: shot.canvas.pinned ? .pin : .shot,
                        label: "第 \(i+1) 张 · \(Int(size.width)) × \(Int(size.height))",
                        origin: .editor(shot.deskToken)))
            }
        }
        if work.app.modules.allows(.live) {
            for session in work.capture.live.sessions where session.settings != nil {
                choices.append(Choice(kind: .watch, label: session.label, origin: .watch(session.id)))
            }
        }
        for job in work.duty.board.items where job.pulse.phase.active || job.pulse.phase == .waiting {
            choices.append(
                Choice(kind: .pending, label: job.title + " · " + job.pulse.phase.title, origin: .task(job.id)))
        }
        if let end = work.countdown.deadline {
            choices.append(Choice(kind: .timer, label: work.countdown.summary, origin: .timer(end)))
        }
    }
    func title(_ item: Choice) -> String {
        if revealed {
            switch item.origin {
            case .history(let i, let fingerprint):
                let clip = work.app.clipboard!
                if clip.enabled && !clip.suspended && clip.items.indices.contains(i)
                    && clip.items[i].hashValue == fingerprint
                {
                    return String(clip.items[i].prefix(72))
                }
            case .backpack(let id):
                if let row = work.bag.items.first(where: { $0.id == id }) { return String(row.title.prefix(72)) }
            case .watch(let id):
                if let row = work.capture.live.sessions.first(where: { $0.id == id })?.settings {
                    return String(row.message.prefix(72))
                }
            default: break
            }
        }
        return item.label
    }
    private func payload(_ item: Choice) throws -> Data {
        let stale = NSError(
            domain: "LifePartner.Carry", code: 1, userInfo: [NSLocalizedDescriptionKey: "原内容已变化或权限已关闭，请刷新后重新选择。"])
        switch item.origin {
        case .backpack(let id):
            guard work.app.modules.allows(.pocket), let source = work.bag.items.first(where: { $0.id == id })
            else { throw stale }
            switch source.payload {
            case .file(let url): return Data(url.path.utf8)
            case .link(let url): return Data(url.absoluteString.utf8)
            case .text(let value): return Data(value.utf8)
            case .image(let data): return data
            }
        case .history(let i, let fp):
            let clip = work.app.clipboard!
            guard clip.enabled, clip.moduleEnabled, !clip.suspended, clip.items.indices.contains(i),
                clip.items[i].hashValue == fp
            else { throw stale }
            return Data(clip.items[i].utf8)
        case .editor(let id):
            guard work.app.modules.allows(.screenshots),
                let shot = work.capture.editors.first(where: { $0.deskToken == id })
            else { throw stale }
            return try shot.carryPNG()
        case .watch(let id):
            guard work.app.modules.allows(.live),
                let cfg = work.capture.live.sessions.first(where: { $0.id == id })?.settings
            else { throw stale }
            return try JSONEncoder().encode(WatchDraft(cfg))
        case .task(let id):
            guard
                work.duty.board.items.contains(where: {
                    $0.id == id && ($0.pulse.phase.active || $0.pulse.phase == .waiting)
                })
            else { throw stale }
            return Data(item.label.utf8)
        case .timer(let date):
            guard work.countdown.deadline == date else { throw stale }
            return try JSONEncoder().encode(
                AlarmDraft(
                    action: work.countdown.firedAction, minutes: max(1, Int(ceil(date.timeIntervalSinceNow / 60))))
            )
        }
    }
    func pack() {
        guard !work.app.deskGuard.active, !work.app.pet.capturing, work.app.modules.allows(.carryOver) else {
            return
        }
        let items = choices.filter { selected.contains($0.id) }
        do {
            _ = try archive.pack(items.map { ($0.kind, $0.label) }, hours: hours) { i in
                try autoreleasepool { try payload(items[i]) }
            }
            imported = []
            drafts = []
            reload()
            restoring = true
            refresh()
            message = scratch == nil ? "已暂存。重启后从菜单「···」取回。" : "预览演练成功，退出预览后不能跨次恢复。"
        } catch { message = error.localizedDescription }
    }
    func restore() {
        guard work.app.modules.allows(.carryOver), !work.app.deskGuard.active, !work.app.pet.capturing else {
            return
        }
        let parts = manifest?.parts.filter { selected.contains($0.id) && !imported.contains($0.id) } ?? []
        var count = 0
        var pixels = 8_000_000
        for part in parts.reversed() {
            let ok = autoreleasepool { () -> Bool in
                guard let data = try? archive.payload(part) else { return false }
                return putBack(part, data, &pixels)
            }
            if ok {
                count += 1
                selected.remove(part.id)
                imported.insert(part.id)
            }
        }
        message =
            "已取回 \(count) / \(parts.count) 项。"
            + (count < parts.count ? "部分来源不可用、容量不足或模块已关闭，未取回项仍保留。" : "到期前可手动清空原副本。")
    }
    func wasRestored(_ id: UUID) -> Bool { imported.contains(id) }
    private func putBack(_ part: Part, _ data: Data, _ remaining: inout Int) -> Bool {
        let value = part.kind.image ? "" : String(data: data, encoding: .utf8) ?? ""
        guard part.kind.image || (!value.isEmpty && !value.contains("\0")) else { return false }
        switch part.kind {
        case .clip: return work.app.clipboard.restoreTemporary(value)
        case .pin, .shot:
            guard work.app.modules.allows(.screenshots), work.capture.allowed(),
                let image = ImageOps.decoded(data, maximum: remaining)
            else { return false }
            remaining -= image.width * image.height
            work.capture.edit(NSBitmapImageRep(cgImage: image), pinned: part.kind == .pin)
            return true
        case .watch:
            guard work.app.modules.allows(.live), let cfg = try? JSONDecoder().decode(WatchDraft.self, from: data),
                let settings = cfg.confirmed
            else { return false }
            drafts.append(Draft(id: part.id, title: settings.message, watch: settings, alarm: nil))
        case .timer:
            guard work.app.modules.allows(.countdown),
                let cfg = try? JSONDecoder().decode(AlarmDraft.self, from: data), (1...720).contains(cfg.minutes),
                let label = work.countdown.name(cfg.action)
            else { return false }
            drafts.append(Draft(id: part.id, title: "\(cfg.minutes) 分钟 · " + label, watch: nil, alarm: cfg))
        case .pending:
            drafts.append(Draft(id: part.id, title: String(value.prefix(100)), watch: nil, alarm: nil))
        default:
            guard work.app.modules.allows(.pocket) else { return false }
            switch part.kind {
            case .text: return work.bag.store(.text(value))
            case .file:
                guard value.hasPrefix("/"), value.utf8.count <= 4096, FileManager.default.fileExists(atPath: value)
                else { return false }
                return work.bag.store(.file(URL(fileURLWithPath: value)))
            case .link:
                guard let url = Backpack.web(value), url.user == nil, url.password == nil else { return false }
                return work.bag.store(.link(url))
            case .image:
                guard ImageOps.decoded(data, maximum: 8_000_000) != nil else { return false }
                return work.bag.store(.image(data))
            default: return false
            }
        }
        return true
    }
    func use(_ draft: Draft) {
        guard !work.app.deskGuard.active, !work.app.pet.capturing else { return }
        if let settings = draft.watch {
            guard work.app.modules.allows(.live) else {
                work.app.modules.show("watch")
                return
            }
            work.capture.beginLive(.watch, preset: settings, hiding: work.windows["carryOver"])
        } else if let alarm = draft.alarm {
            guard !work.countdown.running, work.app.modules.allows(.countdown),
                work.countdown.name(alarm.action) != nil
            else {
                message = "已有倒计时，或原动作不可用。"
                return
            }
            work.countdown.show()
            work.countdown.choice = alarm.action
            work.countdown.minutes = alarm.minutes
        } else {
            drafts.removeAll { $0.id == draft.id }
        }
    }
}
