import Foundation

public enum ReadingLine {
    /// Match a short OCR fragment to a longer line. Prefer the closest candidate only when unambiguous.
    public static func index(_ text: String, in lines: [String]) -> Int? {
        func normalized(_ s: String) -> String {
            s.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil).filter {
                $0.isLetter || $0.isNumber
            }
        }
        let needle = normalized(text)
        guard needle.count >= 3 else { return nil }
        let options = lines.enumerated().compactMap { i, line -> (Int, Int)? in
            let s = normalized(line)
            if s == needle { return (i, 3) }
            if s.contains(needle) { return (i, 2) }
            if s.count >= 6 && s.count * 4 >= needle.count * 3 && needle.contains(s) { return (i, 1) }
            return nil
        }
        guard let top = options.map(\.1).max() else { return nil }
        let matches = options.filter { $0.1 == top }
        return matches.count == 1 ? matches.first?.0 : nil
    }
}
