import Foundation

public enum WatchRule: Equatable, Sendable {
    case change(Double)
    case appears(String)
    case disappears(String)
}

/// Each task owns one detector. A missed OCR read shouldn't immediately count as disappearance.
public struct WatchDetector: Sendable {
    public let rule: WatchRule
    private var baseline = [UInt8]()
    private var seen = false
    private var missing = 0
    public var confirmingDisappearance: Bool { missing == 1 }
    public init(_ rule: WatchRule) { self.rule = rule }

    public mutating func changed(_ pixels: [UInt8]) -> Bool {
        guard case .change(let threshold) = rule, !pixels.isEmpty else { return false }
        guard baseline.count == pixels.count else {
            baseline = pixels
            return false
        }
        // Interleaved RGBA, downsampled before comparing. Ignore small rendering noise.
        var differences = 0
        for i in stride(from: 0, to: pixels.count - 3, by: 4) {
            if (0..<3).contains(where: { abs(Int(baseline[i + $0]) - Int(pixels[i + $0])) >= 30 }) {
                differences += 1
            }
        }
        return Double(differences) >= Double(pixels.count / 4) * threshold
    }

    public mutating func recognized(_ value: String) -> Bool {
        func normalize(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).filter { !$0.isWhitespace }
        }
        let target: String
        switch rule {
        case .change: return false
        case .appears(let text), .disappears(let text): target = normalize(text)
        }
        guard !target.isEmpty else { return false }
        let matches = normalize(value).contains(target)
        if case .appears = rule { return matches }
        if matches {
            seen = true
            missing = 0
        } else if seen {
            missing += 1
        }
        return missing >= 2
    }
}
