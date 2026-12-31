import AVFoundation
import AppKit
import BuddyCore
import SwiftUI

@MainActor final class CameraScan: ObservableObject, PictureReceiver {
    unowned let work: Workbench
    @Published var frame: CGImage?
    @Published var message = ""
    @Published var output = ""
    @Published var codes = [String]()
    @Published var reading = FieldReading("")
    @Published var running = false
    @Published var recognizing = false
    private var token = UUID()
    private var camera: HandCamera?
    private var timer: Task<Void, Never>?
    private var task: Task<Void, Never>?
    init(_ work: Workbench) { self.work = work }
    var activity: String? { running ? "取景中" : recognizing ? "识别中" : nil }
    func show() {
        let p = work.windows.present(
            "cameraScan", "手机举屏识别", 570, 480,
            onClose: { [weak self] in
                guard let self else { return }
                stop()
                work.plus.release(.cameraScan, self)
            }
        ) { CameraScanView(model: self) }
        p.onBackground = { [weak self] in if self?.running == true { self?.suspend() } }
    }
    func suspend() {
        if running || recognizing {
            stop()
            message = "已停止，重新开始需手动操作。"
        }
    }
    func stop() {
        token = UUID()
        timer?.cancel()
        timer = nil
        task?.cancel()
        task = nil
        camera?.stop()
        camera = nil
        running = false
        recognizing = false
        frame = nil
        output = ""
        codes = []
        reading = FieldReading("")
    }
    func start() {
        guard !running, work.app.modules.allows(.cameraScan), !work.app.deskGuard.active,
            !work.app.pet.capturing
        else { return }
        guard work.app.handRemote.mode == nil else {
            message = "请先停止手势遥控。"
            return
        }
        stop()
        let id = token
        message = "正在请求使用 Mac 内置摄像头…"
        running = true
        task = Task { [weak self] in
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, token == id else { return }
            guard granted, work.app.handRemote.mode == nil, work.windows["cameraScan"]?.isVisible == true else {
                stop()
                message = granted ? "请结束其他取景后再试。" : "未获得摄像头权限，仍可从文件识别。"
                return
            }
            let device = HandCamera(preview: { [weak self] frame in
                guard self?.token == id else { return }
                self?.frame = frame
            }) { [weak self] state in
                guard let self, token == id else { return }
                if case .failed(let reason) = state {
                    stop()
                    message = reason
                }
            }
            camera = device
            message = "对准手机文字，画面清楚后点「拍下并识别」。45 秒后自动停止。"
            device.start()
            timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(45))
                guard !Task.isCancelled, self?.token == id else { return }
                self?.suspend()
            }
        }
    }
    func accept(_ image: CGImage, source: RegionSource?) {
        guard work.app.modules.allows(.cameraScan) else { return }
        show()
        stop()
        guard let small = ImageOps.compact(image, edge: 1800) else {
            message = "图像不可用。"
            return
        }
        let id = token
        message = "正在本机读取二维码和文字…"
        recognizing = true
        task = Task { [weak self] in
            let codes = try? await ShotScanner.shared.read(.qr, image: small).lines
            guard !Task.isCancelled else { return }
            let scan = try? await ShotScanner.shared.read(.text, image: small).text
            guard let self, token == id, !Task.isCancelled else { return }
            self.codes = Array((codes ?? []).prefix(6))
            output = String((scan ?? "").prefix(12000))
            reading = FieldReading(output)
            recognizing = false
            task = nil
            message = output.isEmpty && self.codes.isEmpty ? "未读到内容，试试提高亮度，避开反光或放大文字。" : "请核对结果。二维码只显示内容，不自动访问。"
        }
    }
}
private struct CameraScanView: View {
    @ObservedObject var model: CameraScan
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskTitle("手机举屏识别", "viewfinder", "无需连接手机。只识别你拍下的一帧，不保存原图。")
            HStack {
                if model.running {
                    Button("停止取景") { model.suspend() }
                    Button("拍下并识别") { if let frame = model.frame { model.accept(frame, source: nil) } }.disabled(
                        model.frame == nil
                    ).buttonStyle(.borderedProminent)
                } else {
                    Button("开始取景") { model.start() }.buttonStyle(.borderedProminent)
                    Button("选一张图…") { if let image = ImageOps.chooseImage() { model.accept(image, source: nil) } }
                    if model.recognizing { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("清空") {
                        model.stop()
                        model.message = ""
                    }
                }
            }
            if model.running {
                if let frame = model.frame {
                    Image(decorative: frame, scale: 1).resizable().scaledToFit().clipShape(
                        RoundedRectangle(cornerRadius: 15))
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(model.codes, id: \.self) { code in row("二维码", code) }
                        ForEach(model.reading.tracking, id: \.self) { code in row("疑似单号", code) }
                        ForEach(model.reading.prices, id: \.self) { price in
                            HStack {
                                Text("可能的金额　¥" + Money.format(price)).monospacedDigit()
                                Spacer()
                                Button("记账草稿") { model.work.expenseDraft(price) }
                            }.sheetCard(8)
                        }
                        if !model.output.isEmpty {
                            Text(model.output).textSelection(.enabled).frame(
                                maxWidth: .infinity, alignment: .leading
                            ).sheetCard()
                        } else if model.codes.isEmpty {
                            ContentUnavailableView(
                                "等你举起手机", systemImage: "iphone.viewfinder",
                                description: Text("识别实付金额、快递单号、链接或中英文。"))
                        }
                    }.padding(.horizontal, 1)
                }
                HStack {
                    Button("复制文字") { copyText(model.output, to: model.work.board) }
                    Button("中英翻译") {
                        guard model.work.app.modules.allows(.language) else {
                            model.work.app.modules.show("translate")
                            return
                        }
                        model.work.app.language.show(model.output)
                    }
                }.disabled(model.output.isEmpty)
            }
            Spacer(minLength: 0)
            Text(model.message.isEmpty ? "可从选择图片开始试用，无需摄像头权限。" : model.message).font(.caption).foregroundStyle(
                Color.lpMuted)
        }.padding(17)
    }
    func row(_ label: String, _ value: String) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(label).font(.caption)
                Text(value).textSelection(.enabled).lineLimit(5)
            }
            Spacer()
            Button("复制") { copyText(value, to: model.work.board) }
        }.sheetCard(9)
    }
}
