import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ShotAction: String {
    case text = "取字"
    case qr = "二维码"
    case translate = "翻译"
    case redact = "自动打码"
}

struct ShotReading: Codable, Sendable {
    var lines: [String] = []
    var masks: [CGRect] = []
    // Vision's normalized bounds in the requested image, origin at bottom-left.
    var lineBoxes: [CGRect] = []
    var text: String { lines.joined(separator: "\n") }

    var continuousText: String {
        lines.reduce(into: "") { result, line in
            if let a = result.last, let b = line.first, a.isASCII, b.isASCII, !a.isWhitespace,
                !b.isPunctuation, a != "-"
            {
                result += " "
            }
            result += line
        }
    }
}

/// Serialize expensive requests across editors. No images or recognition results are cached here.
actor ShotScanner {
    static let shared = ShotScanner()
    private static let contact = try! NSRegularExpression(
        pattern: #"(?<!\d)(?:\+?86)?1[3-9]\d{9}(?!\d)|[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#)

    static func containsContact(_ line: String) -> Bool {
        let compact = line.folding(options: .widthInsensitive, locale: nil)
            .filter { !$0.isWhitespace && !"-–—()".contains($0) }
        return contact.firstMatch(in: compact, range: NSRange(compact.startIndex..., in: compact)) != nil
    }

    /// Vision retains models after a request. Run the same executable without launching AppKit,
    /// pass just the requested pixels through a pipe, and let the helper exit after one request.
    func read(_ action: ShotAction, image: CGImage, region: CGRect? = nil) async throws -> ShotReading {
        try Task.checkCancellation()
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let area = (region ?? bounds).integral.intersection(bounds)
        // Vision and ShotCanvas use a bottom-left origin. Only CGImage cropping is top-down.
        guard !area.isEmpty,
            let crop = image.cropping(
                to: CGRect(
                    x: area.minX, y: bounds.height - area.maxY, width: area.width, height: area.height))
        else { throw CocoaError(.fileReadCorruptFile) }
        let worker = Process()
        worker.executableURL = Bundle.main.executableURL
        worker.arguments = ["--read-shot", action.rawValue]
        let input = Pipe()
        let output = Pipe()
        worker.standardInput = input
        worker.standardOutput = output
        try worker.run()
        return try await withTaskCancellationHandler {
            try autoreleasepool {
                defer { try? input.fileHandleForWriting.close() }
                try Task.checkCancellation()
                let data = NSMutableData()
                guard
                    let writer = CGImageDestinationCreateWithData(data, UTType.tiff.identifier as CFString, 1, nil)
                else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(writer, crop, nil)
                guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
                let pipe = input.fileHandleForWriting
                _ = fcntl(pipe.fileDescriptor, F_SETNOSIGPIPE, 1)
                try pipe.write(contentsOf: Data(referencing: data))
            }
            let data = try output.fileHandleForReading.readToEnd()
            worker.waitUntilExit()
            try Task.checkCancellation()
            guard worker.terminationStatus == 0, let data else { throw CocoaError(.fileReadUnknown) }
            var reading = try JSONDecoder().decode(ShotReading.self, from: data)
            reading.masks = reading.masks.map { $0.offsetBy(dx: area.minX, dy: area.minY) }
            return reading
        } onCancel: {
            if worker.isRunning { worker.terminate() }
        }
    }

    static func runWorker(_ action: ShotAction) throws {
        guard let data = try FileHandle.standardInput.readToEnd(),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw CocoaError(.fileReadCorruptFile) }
        let reading = try recognize(action, image: image)
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(reading))
    }

    static func recognize(_ action: ShotAction, image: CGImage) throws -> ShotReading {
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        if action == .qr {
            let qr = VNDetectBarcodesRequest()
            qr.symbologies = [.qr]
            try handler.perform([qr])
            var seen = Set<String>()
            let codes = (qr.results ?? []).compactMap(\.payloadStringValue)
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            return ShotReading(lines: codes)
        }

        let ocr = VNRecognizeTextRequest()
        ocr.recognitionLevel = .accurate
        ocr.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant"]
        ocr.usesLanguageCorrection = false
        let faces = VNDetectFaceRectanglesRequest()
        try handler.perform(action == .redact ? [ocr, faces] : [ocr])
        var result = ShotReading()
        func cover(_ normalized: CGRect, padding: CGFloat) {
            let rect = CGRect(
                x: area.minX + normalized.minX * area.width,
                y: area.minY + normalized.minY * area.height,
                width: normalized.width * area.width, height: normalized.height * area.height)
            let margin = max(3, rect.height * padding)
            let mask = rect.insetBy(dx: -margin, dy: -margin).integral.intersection(area)
            if !mask.isEmpty { result.masks.append(mask) }
        }
        for fragment in ocr.results ?? [] {
            guard let line = fragment.topCandidates(1).first?.string, !line.isEmpty else { continue }
            if action != .redact {
                result.lines.append(line)
                result.lineBoxes.append(fragment.boundingBox)
            } else if Self.containsContact(line) {
                // Cover the entire observation. OCR character offsets need not match the pixels.
                cover(fragment.boundingBox, padding: 0.17)
            }
        }
        if action == .redact {
            for face in faces.results ?? [] { cover(face.boundingBox, padding: 0.24) }
        }
        return result
    }
}
