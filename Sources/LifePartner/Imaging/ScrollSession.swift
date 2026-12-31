import AppKit
import BuddyCore
import SwiftUI

@MainActor final class ScrollSession: ObservableObject, ScreenJob {
    unowned let work: Workbench
    let source: RegionSource
    let key = "scroll." + UUID().uuidString
    var label: String { "长截图 · " + source.name }
    @Published private(set) var paused = true
    @Published var message = "正在截取第一段…"
    @Published var preview: CGImage?
    @Published var candidate: CGImage?
    @Published var added = 1.0
    @Published var busy = false
    private(set) var panorama = LongImage()
    private var job: Task<Void, Never>?
    private var signature: PageSignature?
    private var sample = [UInt8]()
    private var previous = [UInt8]()
    var panel: DeskPanel? { work.windows[key] }
    init(_ work: Workbench, source: RegionSource) {
        self.work = work
        self.source = source
    }
    func open() {
        let panel = work.windows.present(
            key, label, 365, 410, peek: true,
            onClose: { [weak self] in
                guard let self else { return }
                pause()
                work.capture.live.removeJob(self)
            }
        ) { ScrollPanel(model: self) }
        if let area = panel.screen?.visibleFrame {
            panel.setFrameOrigin(
                CGPoint(x: area.maxX - panel.frame.width - 16, y: area.maxY - panel.frame.height - 22))
        }
        work.capture.live.addJob(self)
        resume()
    }
    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(CommandItem("显示长截图控制台") { [weak self] in self?.panel?.orderFrontRegardless() })
        menu.addItem(
            CommandItem(paused ? "继续" : "暂停") { [weak self] in
                if self?.paused == true { self?.resume() } else { self?.pause() }
            })
        menu.addItem(CommandItem("完成长截图") { [weak self] in self?.finish() })
        menu.addItem(CommandItem("取消并丢弃分段") { [weak self] in self?.stop() })
        return menu
    }
    func pause() {
        paused = true
        job?.cancel()
        job = nil
        busy = false
    }
    func stop() {
        pause()
        work.windows.close(key)
    }
    func resume(force: Bool = false) {
        guard !work.app.deskGuard.active, !busy else { return }
        pause()
        candidate = nil
        signature = nil
        sample = []
        paused = false
        if !panorama.pieces.isEmpty { message = force ? "读取当前画面…" : "向下滚动后停一秒，保留一部分重叠。" }
        job = Task { [weak self, source] in
            do {
                while !Task.isCancelled {
                    let frame = try await source.snapshot()
                    try Task.checkCancellation()
                    try await self?.process(frame, force: force)
                    if force || self?.paused != false { return }
                    try await Task.sleep(for: .milliseconds(460))
                }
            } catch {
                if !Task.isCancelled {
                    self?.pause()
                    self?.message = "无法继续，请检查来源。已接好的部分仍可保存。"
                }
            }
        }
    }
    func process(_ frame: CGImage, force: Bool = false) async throws {
        let current = LiveSession.sample(frame)
        if !force && !panorama.pieces.isEmpty {
            defer { sample = current }
            guard current != previous, current == sample else { return }
        }
        busy = true
        defer { busy = false }
        let last = panorama.pieces.last?.signature
        let task = Task.detached(priority: .userInitiated) { () -> (CGImage, PageSignature, Int?) in
            guard let page = ImageOps.limited(frame, longest: 2160), let sig = PageSignature(page) else {
                throw CocoaError(.fileReadTooLarge)
            }
            return (page, sig, try last.map { try sig.addedRows(after: $0) } ?? page.height)
        }
        let (page, sig, delta) = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        try Task.checkCancellation()
        if !panorama.pieces.isEmpty && page.width != panorama.width {
            pause()
            message = "来源尺寸变了，请先保存已截的部分。"
            return
        }
        previous = current
        if !force && delta == 0 { return }
        candidate = page
        signature = sig
        added = Double(max(1, min(page.height, delta ?? page.height / 2)))
        if delta != nil && (!force || panorama.pieces.isEmpty) {
            accept()
        } else {
            pause()
            message = "调整新画面的保留高度，确认拼接处没有重复。"
        }
    }
    func accept() {
        guard let candidate, let signature else { return }
        do {
            try panorama.append(candidate, signature: signature, rows: Int(added))
            self.candidate = nil
            self.signature = nil
            preview = try panorama.render(last: candidate.height)
            message = "已接好 \(panorama.pieces.count) 段 · \(panorama.width) × \(panorama.rows) px"
            if panorama.remaining < 30 || panorama.pieces.count >= 40 {
                pause()
                message = "已到长度上限，请先完成这一张。"
            } else if paused {
                resume()
            }
        } catch {
            pause()
            message = "已到长度上限，可保存已接好的部分。"
        }
    }
    func undo() {
        pause()
        candidate = nil
        signature = nil
        panorama.undo()
        previous = []
        preview = try? panorama.render(last: panorama.pieces.last?.signature.height ?? 1000)
        message = "已撤回 · 剩余 \(panorama.pieces.count) 段"
    }
    func finish() {
        pause()
        if panorama.pieces.isEmpty {
            message = "还没有分段，点继续开始。"
            return
        }
        do {
            let image = try panorama.render()
            stop()
            work.capture.captured()
            work.capture.edit(NSBitmapImageRep(cgImage: image))
        } catch { message = "长图合并失败，请撤回一段后重试。" }
    }
}

private struct ScrollPanel: View {
    @ObservedObject var model: ScrollSession
    var body: some View {
        VStack(spacing: 11) {
            DeskTitle(
                model.paused ? "长截图 · 暂停" : "滚动长截图", "rectangle.portrait.on.rectangle.portrait", model.message)
            Group {
                if let next = model.candidate, let previous = model.preview {
                    GeometryReader { g in
                        let w = g.size.width
                        let keep = Int(model.added)
                        let height = min(
                            Int(g.size.height * CGFloat(next.width) / max(1, w) / 2), min(previous.height, keep))
                        if height > 0,
                            let top = previous.cropping(
                                to: CGRect(
                                    x: 0, y: previous.height - height, width: previous.width, height: height)),
                            let bottom = next.cropping(
                                to: CGRect(x: 0, y: next.height - keep, width: next.width, height: height))
                        {
                            VStack(spacing: 0) {
                                photo(top)
                                Color.orange.frame(height: 1)
                                photo(bottom)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                } else if let preview = model.preview {
                    photo(preview)
                } else {
                    Text("准备画面…").foregroundStyle(Color.lpMuted)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).sheetCard(7)
            if let image = model.candidate {
                Slider(value: $model.added, in: 1...Double(image.height)) { Text("保留 \(Int(model.added)) px") }
                HStack {
                    Button("减 1") { model.added = max(1, model.added - 1) }
                    Button("加 1") { model.added = min(Double(image.height), model.added + 1) }
                    Spacer()
                    Button("跳过") { model.resume() }
                    Button("接上") { model.accept() }.buttonStyle(.borderedProminent)
                }
            } else {
                Text("向下滚动后停一秒。每次留至少两成重叠，避开固定栏和动图。").font(.caption).foregroundStyle(Color.lpMuted).fixedSize(
                    horizontal: false, vertical: true)
                HStack {
                    Button(model.paused ? "继续" : "暂停") {
                        if model.paused { model.resume() } else { model.pause() }
                    }
                    Button("手动接") { model.resume(force: true) }.disabled(model.busy)
                    Button("撤回") { model.undo() }.disabled(model.preview == nil)
                    Spacer()
                    Button("完成") { model.finish() }.disabled(model.preview == nil).buttonStyle(.borderedProminent)
                }
            }
        }.padding(15)
    }
    func photo(_ image: CGImage) -> some View { Image(decorative: image, scale: 1).resizable().scaledToFit() }
}
