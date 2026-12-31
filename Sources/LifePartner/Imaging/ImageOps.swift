import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageTool: String, CaseIterable, Identifiable {
    case compare = "图片对比"
    case compress = "图片压缩"
    case beautify = "截图美化"
    case table = "表格提取"
    var id: String {
        switch self {
        case .compare: "compare"
        case .compress: "compress"
        case .beautify: "beautify"
        case .table: "table"
        }
    }
    var icon: String {
        switch self {
        case .compare: "rectangle.split.2x1"
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .beautify: "photo.artframe"
        case .table: "tablecells"
        }
    }
    var help: String {
        switch self {
        case .compare: "拖动分隔线 · 高亮不同像素"
        case .compress: "按目标大小压缩 JPEG"
        case .beautify: "渐变背景、圆角阴影与设备边框"
        case .table: "本地识别 · 复制到 Excel 或导出 CSV"
        }
    }
}
struct Framing: Equatable {
    enum Theme: String, CaseIterable {
        case mint = "青柠"
        case sky = "晴空"
        case warm = "日落"
        case dusk = "蓝莓"
        case white = "白色"
        case clear = "透明"
        var stops: [Int] {
            switch self {
            case .mint: [0xE7F7C9, 0x9BE0CA, 0x63BBA0]
            case .sky: [0xD2F5FB, 0xA3C6FD, 0x9480DF]
            case .warm: [0xFDECAA, 0xFFB599, 0xF692AB]
            case .dusk: [0x152231, 0x384673, 0x8482CD]
            case .white: [0xFFFFFF, 0xFFFFFF]
            case .clear: []
            }
        }
    }
    enum Device: String, CaseIterable {
        case none = "无"
        case mac = "Mac"
        case phone = "手机"
    }
    var theme = Theme.mint
    var device = Device.mac
    var padding = 0.09
    var radius = 0.035
    var shadow = 0.28
}

enum ImageOps {
    static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static let pixels: UInt32 = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    static func context(_ width: Int, _ height: Int, limit: Int = 24_000_000) -> CGContext? {
        guard width > 0, height > 0, width <= 32000, height <= 32000, width <= limit / height else { return nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: rgb,
            bitmapInfo: pixels)
    }
    static func color(_ value: Int, alpha: CGFloat = 1) -> CGColor {
        CGColor(
            colorSpace: rgb,
            components: [
                CGFloat(value >> 16 & 255) / 255, CGFloat(value >> 8 & 255) / 255, CGFloat(value & 255) / 255,
                alpha,
            ])!
    }
    static func data(_ image: CGImage, jpeg: Double? = nil) -> Data? {
        let bytes = NSMutableData()
        let type: UTType = jpeg == nil ? .png : .jpeg
        guard let out = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties = jpeg.map { [kCGImageDestinationLossyCompressionQuality: $0] as CFDictionary }
        CGImageDestinationAddImage(out, image, properties)
        guard CGImageDestinationFinalize(out) else { return nil }
        return Data(referencing: bytes)
    }
    static func decoded(_ bytes: Data, maximum: Int = 24_000_000) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(bytes as CFData, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
            let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
            w > 0, h > 0, w <= 32000, h <= 32000, w <= maximum / h
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            src, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
    }
    static func fit(_ image: CGImage, width: Int, height: Int, white: Bool = false) -> CGImage? {
        guard let c = context(width, height) else { return nil }
        if white {
            c.setFillColor(color(0xFFFFFF))
            c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let scale = min(Double(width) / Double(image.width), Double(height) / Double(image.height))
        let w = round(Double(image.width) * scale)
        let h = round(Double(image.height) * scale)
        c.interpolationQuality = .high
        c.draw(
            image,
            in: CGRect(
                x: floor((Double(width) - w) / 2), y: floor((Double(height) - h) / 2), width: max(1, w),
                height: max(1, h)))
        return c.makeImage()
    }
    static func limited(_ image: CGImage, longest: Int) -> CGImage? {
        let ratio = min(1, Double(longest) / Double(max(image.width, image.height)))
        let w = max(1, Int(round(Double(image.width) * ratio)))
        let h = max(1, Int(round(Double(image.height) * ratio)))
        return fit(image, width: w, height: h)
    }
    static func compress(_ image: CGImage, limit: Int) throws -> Data {
        guard limit >= 1024 else { throw CocoaError(.fileWriteUnknown) }
        var scale = min(1.0, sqrt(16000000.0 / Double(image.width * image.height)))
        for _ in 0..<14 {
            try Task.checkCancellation()
            let w = max(1, Int(Double(image.width) * scale))
            let h = max(1, Int(Double(image.height) * scale))
            guard let base = fit(image, width: w, height: h, white: true) else {
                throw CocoaError(.fileReadTooLarge)
            }
            guard let first = data(base, jpeg: 0.42) else { throw CocoaError(.fileWriteUnknown) }
            if first.count > limit {
                scale *= min(0.85, sqrt(Double(limit) / Double(first.count)) * 0.94)
                continue
            }
            var best = first
            var low = 0.42
            var high = 0.99
            for _ in 0..<7 {
                try Task.checkCancellation()
                let value = (low + high) / 2
                guard let bytes = autoreleasepool(invoking: { data(base, jpeg: value) }) else { break }
                if bytes.count <= limit {
                    best = bytes
                    low = value
                } else {
                    high = value
                }
            }
            return best
        }
        throw CocoaError(.fileWriteUnknown)
    }
    static func difference(_ a: CGImage, _ b: CGImage, threshold: Int = 12) throws -> (CGImage, Double) {
        let w = a.width
        let h = a.height
        guard let first = context(w, h, limit: 12_500_000), let second = context(w, h, limit: 12_500_000),
            let origin = first.data, let other = second.data
        else { throw CocoaError(.fileReadTooLarge) }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        first.draw(a, in: rect)
        second.draw(b, in: rect)
        let x = origin.assumingMemoryBound(to: UInt8.self)
        let y = other.assumingMemoryBound(to: UInt8.self)
        var count = 0
        for row in 0..<h {
            if row % 100 == 0 { try Task.checkCancellation() }
            for p in stride(from: row * w * 4, to: (row + 1) * w * 4, by: 4) {
                if abs(Int(x[p]) - Int(y[p])) > threshold || abs(Int(x[p + 1]) - Int(y[p + 1])) > threshold
                    || abs(Int(x[p + 2]) - Int(y[p + 2])) > threshold
                    || abs(Int(x[p + 3]) - Int(y[p + 3])) > threshold
                {
                    x[p] = 250
                    x[p + 1] = 68
                    x[p + 2] = 91
                    count += 1
                } else {
                    let grey = UInt8((Int(x[p]) + Int(x[p + 1]) * 2 + Int(x[p + 2])) / 8 + 98)
                    x[p] = grey
                    x[p + 1] = grey
                    x[p + 2] = grey
                }
                x[p + 3] = 255
            }
        }
        guard let output = first.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return (output, Double(count) / Double(w * h))
    }

    static func framed(_ image: CGImage, _ options: Framing) throws -> CGImage {
        let w = Double(image.width)
        let h = Double(image.height)
        let size = min(w, h)
        let pad = round(size * options.padding)
        let radius = round(size * options.radius)
        let bar = options.device == .mac ? max(7, round(size * 0.07)) : 0
        let edge = options.device == .phone ? max(3, round(size * 0.034)) : 0
        let footer = options.device == .phone ? edge : 0
        let outer = CGRect(x: pad, y: pad, width: w + edge * 2, height: h + bar + 2 * edge + footer)
        let screen = CGRect(x: pad + edge, y: pad + edge + footer, width: w, height: h)
        guard let c = context(Int(outer.maxX + pad), Int(outer.maxY + pad), limit: 32_000_000) else {
            throw CocoaError(.fileReadTooLarge)
        }
        let stops = options.theme.stops.map { color($0) }
        if !stops.isEmpty, let gradient = CGGradient(colorsSpace: rgb, colors: stops as CFArray, locations: nil) {
            c.drawLinearGradient(
                gradient, start: CGPoint(x: 0, y: c.height), end: CGPoint(x: c.width, y: 0), options: [])
        }
        let r = min((radius + edge), min(outer.width, outer.height) / 2)
        let path = CGPath(roundedRect: outer, cornerWidth: r, cornerHeight: r, transform: nil)
        c.saveGState()
        if options.shadow > 0 {
            c.setShadow(
                offset: CGSize(width: 0, height: -min(size * 0.022, pad / 3)), blur: min(size * 0.07, pad),
                color: color(0x0A2130, alpha: options.shadow))
        }
        c.setFillColor(color(edge > 0 ? 0x151A1F : 0xF6F7FA))
        c.addPath(path)
        c.fillPath()
        c.restoreGState()
        c.addPath(path)
        c.clip()
        if bar > 0 {
            for (i, v) in [0xFF6058, 0xFFBD2E, 0x28C840].enumerated() {
                let d = bar * 0.35
                c.setFillColor(color(v))
                c.fillEllipse(
                    in: CGRect(
                        x: pad + bar * 0.6 + Double(i) * d * 1.66, y: screen.maxY + (bar - d) / 2, width: d,
                        height: d))
            }
        }
        if edge > 0 {
            let d = edge * 0.25
            c.setFillColor(color(0xF4F4F4))
            c.addPath(
                CGPath(
                    roundedRect: CGRect(x: outer.midX - w * 0.14, y: pad + edge, width: w * 0.28, height: d),
                    cornerWidth: d / 2, cornerHeight: d / 2, transform: nil))
            c.fillPath()
            c.addPath(CGPath(roundedRect: screen, cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.clip()
        }
        c.draw(image, in: screen)
        guard let output = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return output
    }
}
