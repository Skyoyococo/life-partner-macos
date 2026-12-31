import AppKit
import BuddyCore
@preconcurrency import ScreenCaptureKit
import SwiftUI

struct ScreenMeasure {
    let rect: CGRect
    let scale: Double
    init(_ rect: CGRect, scale: Double) {
        self.rect = rect
        self.scale = scale
    }
    var pt: String { "\(Int(rect.width)) × \(Int(rect.height)) pt" }
    var px: String { "\(Int((rect.width*scale).rounded())) × \(Int((rect.height*scale).rounded())) px" }
    var short: String { pt + "   /   " + px }
    var origin: String { "X \(Int(rect.minX))   Y \(Int(rect.minY))" }
    var css: String { "width: \(Int(rect.width))px; height: \(Int(rect.height))px;" }
}

extension Workbench {
    func ruler(_ id: CGDirectDisplayID, rect: CGRect) {
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
        let m = ScreenMeasure(rect, scale: Double(screen?.backingScaleFactor ?? 1))
        windows.present("measure", "屏幕尺子", 384, 288, replace: true) {
            MetricsPanel(
                title: "屏幕尺子", symbol: "ruler", detail: "该屏幕左上角为原点 · \(m.scale.formatted())× 渲染",
                rows: [("逻辑尺寸", m.pt), ("像素尺寸", m.px), ("起点", m.origin), ("CSS", m.css)], board: board
            ) {
                self.windows.close("measure")
                self.capture.beginLive(.ruler)
            }
        }
    }
    func pickColor() {
        guard !app.deskGuard.active else { return }
        NSColorSampler().show { [weak self] color in
            guard let rgb = color?.usingColorSpace(.sRGB) else { return }
            let c = PixelColor(
                Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()),
                Int((rgb.blueComponent * 255).rounded()))
            Task { @MainActor [weak self] in
                guard let self, !app.deskGuard.active else { return }
                showColor(c)
            }
        }
    }
    func showColor(_ c: PixelColor) {
        windows.present("sample", "屏幕取色", 393, 263, replace: true) {
            MetricsPanel(
                title: "屏幕取色", symbol: "eyedropper.halffull", detail: "sRGB · 点击右侧复制",
                rows: [("HEX", c.hex), ("RGB", c.rgb), ("RGBA", c.rgba)], board: board, swatch: c
            ) {
                self.windows.close("sample")
                self.pickColor()
            }
        }
    }
    func lens() {
        if let existing = capture.live.extras.first(where: { $0 is MagnifyingGlass }) {
            existing.stop()
            return
        }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            explain("需要录屏权限", "请在系统设置的「隐私与安全 → 录屏与系统录音」中允许 Life Partner，然后重试。")
            return
        }
        MagnifyingGlass(self).open()
    }
}

struct MetricsPanel: View {
    let title: String
    let symbol: String
    let detail: String
    let rows: [(String, String)]
    let board: NSPasteboard
    var swatch: PixelColor?
    let again: () -> Void
    @ShotState private var copied = ""
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                DeskTitle(title, symbol, detail)
                if let color = swatch {
                    RoundedRectangle(cornerRadius: 10).fill(
                        Color(cgColor: ImageOps.color(color.r << 16 | color.g << 8 | color.b))
                    ).frame(width: 57, height: 39).overlay(
                        RoundedRectangle(cornerRadius: 10).stroke(.black.opacity(0.12)))
                }
            }
            VStack(spacing: 9) {
                ForEach(rows.indices, id: \.self) { i in
                    let row = rows[i]
                    HStack {
                        Text(row.0).font(.callout).foregroundStyle(Color.lpMuted)
                        Spacer()
                        Text(row.1).font(.system(size: 12, weight: .medium, design: .monospaced)).textSelection(
                            .enabled
                        ).lineLimit(1).minimumScaleFactor(0.67)
                        Button {
                            copyText(row.1, to: board)
                            copied = row.0
                        } label: {
                            Image(systemName: copied == row.0 ? "checkmark" : "doc.on.doc").frame(width: 14)
                        }
                    }
                }
            }.sheetCard()
            HStack {
                Spacer()
                Button(swatch == nil ? "重新测量" : "重新取色", action: again).buttonStyle(.borderedProminent)
            }
        }.padding(16)
    }
}

@MainActor final class MagnifyingGlass: ScreenJob, ObservableObject {
    let label = "屏幕放大镜"
    @Published var zoom = 4
    @Published var image: CGImage?
    @Published var pixel: PixelColor?
    @Published var hint = "准备放大…"
    @Published var frozen = false
    @Published private(set) var paused = true
    private var job: Task<Void, Never>?
    unowned let work: Workbench
    var panel: DeskPanel? { work.windows["lens"] }
    init(_ work: Workbench) { self.work = work }
    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(CommandItem(paused ? "恢复放大" : "暂停放大") { [weak self] in self?.toggle() })
        menu.addItem(CommandItem("关闭放大镜") { [weak self] in self?.stop() })
        return menu
    }
    func open() {
        let win = work.windows.present(
            "lens", label, 338, 300, peek: true,
            onClose: { [weak self] in
                guard let self else { return }
                pause()
                work.capture.live.removeJob(self)
            }
        ) { LensPanel(lens: self) }
        if let area = win.screen?.visibleFrame {
            win.setFrameOrigin(CGPoint(x: area.maxX - win.frame.width - 16, y: area.maxY - win.frame.height - 20))
        }
        work.capture.live.addJob(self)
        resume()
    }
    func toggle() { if paused { resume() } else { pause() } }
    func pause() {
        paused = true
        job?.cancel()
        job = nil
    }
    func stop() { work.windows.close("lens") }
    func resume() {
        guard paused, !work.app.deskGuard.active else { return }
        paused = false
        job = Task { [weak self] in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                let own = content.applications.filter { $0.processID == getpid() }
                var filters = [CGDirectDisplayID: SCContentFilter]()
                for display in content.displays {
                    filters[display.displayID] = SCContentFilter(
                        display: display, excludingApplications: own, exceptingWindows: [])
                }
                while !Task.isCancelled {
                    guard let self, let panel else { return }
                    let mouse = NSEvent.mouseLocation
                    if panel.frame.contains(mouse) {
                        if !frozen { frozen = true }
                        try await Task.sleep(for: .milliseconds(165))
                        continue
                    }
                    if frozen { frozen = false }
                    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
                        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                            .uint32Value, let filter = filters[id]
                    else { throw CocoaError(.fileNoSuchFile) }
                    let box = Self.area(mouse, frame: screen.frame, zoom: zoom)
                    let src = RegionSource(filter: filter, area: box, window: nil)
                    let cg = try await src.snapshot(fullResolution: true)
                    try Task.checkCancellation()
                    let px = CGPoint(
                        x: (mouse.x - screen.frame.minX - box.minX) / box.width,
                        y: (screen.frame.maxY - mouse.y - box.minY) / box.height)
                    setImage(cg, point: px)
                    try await Task.sleep(for: .milliseconds(93))
                }
            } catch {
                if !Task.isCancelled {
                    self?.pause()
                    self?.hint = "请检查显示器或录屏权限"
                }
            }
        }
    }
    @Published var position = CGPoint(x: 0.5, y: 0.5)
    static func area(_ mouse: CGPoint, frame: CGRect, zoom: Int) -> CGRect {
        let w = min(frame.width, round(300.0 / CGFloat(zoom)))
        let h = min(frame.height, round(180.0 / CGFloat(zoom)))
        return CGRect(
            x: max(0, min(frame.width - w, floor(mouse.x - frame.minX - w / 2))),
            y: max(0, min(frame.height - h, floor(frame.maxY - mouse.y - h / 2))), width: w, height: h)
    }
    func setImage(_ cg: CGImage, point: CGPoint) {
        let x = max(0, min(cg.width - 1, Int(Double(cg.width) * point.x)))
        let y = max(0, min(cg.height - 1, Int(Double(cg.height) * point.y)))
        if let dot = cg.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)), let c = ImageOps.context(1, 1),
            let pixels = c.data
        {
            c.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let p = pixels.assumingMemoryBound(to: UInt8.self)
            pixel = PixelColor(Int(p[0]), Int(p[1]), Int(p[2]))
        }
        image = cg
        position = point
        hint = "鼠标移入可冻结"
    }
}
private struct LensPanel: View {
    @ObservedObject var lens: MagnifyingGlass
    var body: some View {
        VStack(spacing: 11) {
            HStack {
                Text(lens.paused ? "已暂停" : lens.frozen ? "已冻结" : lens.hint).font(.caption).foregroundStyle(
                    Color.lpMuted)
                Spacer()
                Picker("缩放", selection: $lens.zoom) {
                    ForEach([2, 4, 6, 8, 12], id: \.self) { z in Text("\(z)×") }
                }.labelsHidden().frame(width: 84)
                Button(lens.paused ? "继续" : "暂停") { lens.toggle() }
            }
            if let image = lens.image {
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        Image(decorative: image, scale: 1).resizable().interpolation(.none)
                        Circle().stroke(.white, lineWidth: 3).overlay(Circle().stroke(.black, lineWidth: 1)).frame(
                            width: 13, height: 13
                        )
                        .position(x: g.size.width * lens.position.x, y: g.size.height * lens.position.y)
                    }
                }.aspectRatio(CGFloat(image.width) / CGFloat(image.height), contentMode: .fit).clipShape(
                    RoundedRectangle(cornerRadius: 9))
            } else {
                Spacer()
            }
            HStack {
                if let c = lens.pixel {
                    Circle().fill(Color(cgColor: ImageOps.color(c.r << 16 | c.g << 8 | c.b))).frame(
                        width: 16, height: 16)
                    Text(c.hex).monospaced()
                    Spacer()
                    Button("复制颜色") { copyText(c.hex, to: lens.work.board) }
                    Button("贴图") {
                        if let image = lens.image {
                            lens.work.capture.edit(NSBitmapImageRep(cgImage: image), pinned: true)
                        }
                    }
                }
            }
        }.padding(12)
    }
}
