import CoreGraphics
import Foundation

/// A small row fingerprint preserves vertical coordinates, even on Retina screens.
/// There must be both enough detailed rows and a unique match. Repeated list items
/// or pure backgrounds fall back to the user's choice of overlap.
struct PageSignature: Sendable {
    let height: Int
    private let bytes: [UInt8]
    private static let width = 48
    init?(_ image: CGImage) {
        let w = Self.width
        let h = image.height
        guard image.width >= 24, h >= 30, h <= 6000,
            let c = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue), let p = c.data
        else { return nil }
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        height = h
        bytes = Array(UnsafeBufferPointer(start: p.assumingMemoryBound(to: UInt8.self), count: w * h))
    }
    func addedRows(after old: PageSignature) throws -> Int? {
        guard height == old.height else { return nil }
        if bytes == old.bytes { return 0 }
        let w = Self.width
        let band = max(3, height / 54)
        var anchors = [Int]()
        for top in stride(from: 0, to: height - 1, by: band) {
            var best = 0
            var y = top
            for row in top..<min(top + band, height) {
                var activity = 0
                let i = row * w
                for j in stride(from: i + 2, to: i + w - 2, by: 2) {
                    activity += abs(Int(bytes[j]) - Int(bytes[j + 1]))
                }
                if activity > best {
                    y = row
                    best = activity
                }
            }
            if best > 45 { anchors.append(y) }
        }
        guard anchors.count >= 3 else { return nil }
        var scores = [(offset: Int, error: Double)]()
        for d in 0...Int(Double(height) * 0.85) {
            if d % 80 == 0 { try Task.checkCancellation() }
            var count = 0
            var total = 0
            for y in anchors {
                if y + d >= height { break }
                let x = y * w
                let prev = x + d * w
                var sum = 0
                for col in stride(from: 2, to: w - 2, by: 2) {
                    sum += abs(Int(bytes[x + col]) - Int(old.bytes[prev + col]))
                    if sum > 440 { break }
                }
                total += min(440, sum)
                count += 1
                if count == 4 && total >= 1670 { break }
            }
            guard count >= 3 else { continue }
            let score = Double(total) / Double(count * 22)
            if score < 7.0 { scores.append((d, score)) }
        }
        guard let best = scores.min(by: { $0.error < $1.error }),
            !scores.contains(where: { abs($0.offset - best.offset) > 3 && $0.error <= best.error * 1.3 + 0.72 })
        else { return nil }
        return best.offset
    }
}

struct LongImage: Sendable {
    struct Piece: Sendable {
        let image: CGImage
        let signature: PageSignature
    }
    private(set) var pieces = [Piece]()
    var rows: Int { pieces.reduce(0) { $0 + $1.image.height } }
    var width: Int { pieces.first?.image.width ?? 0 }
    var remaining: Int { width == 0 ? 30000 : max(0, min(30000, 20_000_000 / width) - rows) }
    mutating func append(_ image: CGImage, signature: PageSignature, rows added: Int) throws {
        guard added > 0, added <= image.height, added <= remaining,
            pieces.isEmpty || width == image.width, pieces.count < 40,
            let strip = image.cropping(
                to: CGRect(x: 0, y: image.height - added, width: image.width, height: added)),
            let copy = ImageOps.fit(strip, width: image.width, height: added)
        else { throw CocoaError(.fileReadTooLarge) }
        pieces.append(Piece(image: copy, signature: signature))
    }
    mutating func undo() { if !pieces.isEmpty { pieces.removeLast() } }
    func render(last: Int? = nil) throws -> CGImage {
        let height = last.map { min(rows, $0) } ?? rows
        guard let c = ImageOps.context(width, height) else { throw CocoaError(.fileWriteUnknown) }
        var y = 0
        for piece in pieces.reversed() {
            try Task.checkCancellation()
            let image = piece.image
            c.draw(image, in: CGRect(x: 0, y: y, width: width, height: image.height))
            y += image.height
            if y >= height { break }
        }
        guard let image = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }
}
