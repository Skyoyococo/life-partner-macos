import AppKit
import BuddyCore
import SwiftUI

enum FinishedPicture {
    case png(Data)
    case jpeg(Data)
    var bytes: Data {
        switch self {
        case .png(let data), .jpeg(let data): data
        }
    }
    var suffix: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        }
    }
}

/// A file-URL drag is also accepted by upload controls that reject image or promise data.
/// Track only the files we wrote. Do not hold on to a single pixel after staging.
@MainActor final class AttachmentCache: NSObject {
    private struct Copy {
        let file: URL
        let date: Date
        let size: Int
    }
    private var copies = [Copy]()
    private var timer: Timer?
    private let folder: URL
    private let lifetime: TimeInterval = 15 * 60
    var count: Int { copies.count }
    var idle: Bool { copies.isEmpty && timer == nil }
    init(root: URL = FileManager.default.temporaryDirectory) {
        folder = root.appendingPathComponent("LifePartner-Attachments-" + UUID().uuidString, isDirectory: true)
        super.init()
    }
    func stage(_ picture: FinishedPicture, now: Date = Date()) throws -> URL {
        sweep(now: now)
        let bytes = picture.bytes
        guard !bytes.isEmpty, bytes.count <= 96 * 1024 * 1024 else { throw DevError("图片超过 96 MiB，请压缩或另存为。") }
        while copies.count >= 16 || copies.reduce(bytes.count, { $0 + $1.size }) > 128 * 1024 * 1024 {
            guard let first = copies.first, now.timeIntervalSince(first.date) >= 60 else {
                throw DevError("刚拖出了很多图片，请稍后再试或直接另存为。")
            }
            remove(first.file)
        }
        let file = folder.appendingPathComponent(
            "Life Partner " + UUID().uuidString.prefix(8) + "." + picture.suffix)
        if copies.isEmpty {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
        }
        do {
            try bytes.write(to: file, options: .withoutOverwriting)
        } catch {
            if copies.isEmpty { _ = rmdir(folder.path) }
            throw error
        }
        copies.append(Copy(file: file, date: now, size: bytes.count))
        rearm()
        return file
    }
    func owns(_ url: URL) -> Bool {
        copies.contains { $0.file.standardizedFileURL == url.standardizedFileURL }
    }
    func remove(_ url: URL) {
        guard let index = copies.firstIndex(where: { $0.file == url }) else { return }
        copies.remove(at: index)
        _ = unlink(url.path)
        if copies.isEmpty { _ = rmdir(folder.path) }
        rearm()
    }
    private func rearm() {
        timer?.invalidate()
        timer = nil
        guard let first = copies.first else { return }
        let t = Timer(
            fireAt: first.date.addingTimeInterval(lifetime), interval: 0, target: self,
            selector: #selector(expired), userInfo: nil, repeats: false)
        t.tolerance = 4
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }
    @objc private func expired() {
        sweep(now: Date())
        rearm()
    }
    func sweep(now: Date) {
        while let item = copies.first, now.timeIntervalSince(item.date) >= lifetime { remove(item.file) }
    }
    func clear() { for file in copies.map(\.file) { remove(file) } }
}

struct StudioAttachment: NSViewRepresentable {
    @ObservedObject var model: StudioModel
    func makeNSView(context: Context) -> CarryView { CarryView() }
    func updateNSView(_ view: CarryView, context: Context) {
        view.toolTip = "拖到 Finder、聊天窗口或上传区 · 导出处理后的文件"
        view.setAccessibilityLabel("拖出成品文件")
        view.paintIcon = "square.and.arrow.up"
        view.cache = model.work.capture.attachments
        view.picture = { [weak model] in try model?.attachment() }
        view.preview = { [weak model] rect in
            guard let image = model?.image else { return }
            NSImage(cgImage: image, size: .zero).draw(in: rect)
        }
        view.needsDisplay = true
    }
}

struct StudioDragControl: View {
    @ObservedObject var modules: ModuleManager
    let model: StudioModel
    var body: some View {
        if modules.allows(.attachment), model.ready {
            HStack(spacing: 4) {
                StudioAttachment(model: model).frame(width: 38, height: 30)
                Text("拖出").font(.caption).foregroundStyle(Color.lpGreen)
            }
        }
    }
}
