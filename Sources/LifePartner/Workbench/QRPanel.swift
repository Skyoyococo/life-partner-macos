import CoreImage
import SwiftUI
import UniformTypeIdentifiers

@MainActor enum ImageIOKit {
    static func qr(_ text: String, size: Int = 720) -> CGImage? {
        guard !text.isEmpty, text.utf8.count <= 2000, let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let result = filter.outputImage,
            let image = CIContext(options: [.cacheIntermediates: false]).createCGImage(result, from: result.extent)
        else { return nil }
        let scale = max(1, size / (image.width + 8))
        let side = (image.width + 8) * scale
        guard
            let c = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.setFillColor(NSColor.white.cgColor)
        c.fill(CGRect(x: 0, y: 0, width: side, height: side))
        c.interpolationQuality = .none
        c.draw(
            image, in: CGRect(x: 4 * scale, y: 4 * scale, width: image.width * scale, height: image.height * scale)
        )
        return c.makeImage()
    }
    static func png(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
    static func copy(_ image: CGImage, board: NSPasteboard = .general) {
        guard let data = png(image) else { return }
        board.clearContents()
        board.setData(data, forType: .png)
    }
    static func save(_ data: Data, name: String, type: UTType = .png) {
        let save = NSSavePanel()
        save.nameFieldStringValue = name
        save.allowedContentTypes = [type]
        NSApp.activate()
        guard save.runModal() == .OK, let url = save.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { NSApp.presentError(error) }
    }
}

struct QRPanel: View {
    @ShotState var input: String
    let board: NSPasteboard
    @ShotState private var image: CGImage?
    @ShotState private var copied = false
    var body: some View {
        VStack(spacing: 14) {
            DeskTitle("生成二维码", "qrcode", "输入文字或链接 · 扫码前请确认内容")
            TextEditor(text: $input).frame(minHeight: 42, maxHeight: 78).scrollContentBackground(.hidden)
                .sheetCard(10)
            Group {
                if let image {
                    Image(decorative: image, scale: 2).interpolation(.none).resizable().scaledToFit()
                } else {
                    Text(input.isEmpty ? "在上方输入内容" : "内容过长，请缩短后再试").foregroundStyle(Color.lpMuted)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).sheetCard(6)
            HStack {
                Button("粘贴") { input = board.string(forType: .string) ?? "" }
                Spacer()
                Button("保存 PNG") {
                    if let image, let data = ImageIOKit.png(image) {
                        ImageIOKit.save(data, name: "Life Partner 二维码.png")
                    }
                }.disabled(image == nil)
                Button(copied ? "已复制" : "复制二维码") {
                    if let image {
                        ImageIOKit.copy(image, board: board)
                        copied = true
                    }
                }.buttonStyle(.borderedProminent).disabled(image == nil)
            }
        }.padding(16).task(id: input) {
            image = nil
            copied = false
            try? await Task.sleep(for: .milliseconds(160))
            if !Task.isCancelled { image = ImageIOKit.qr(input) }
        }
    }
}
