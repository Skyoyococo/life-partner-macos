import Foundation

/// One plain text note makes the problem and fix available to the existing
/// search, pin, removal and clear paths. A screenshot is a separate opt-in.
public struct Solution: Identifiable, Equatable, Sendable {
    public static let separator = "\n\n【解决办法】\n"
    public let id: UUID
    public var problem: String
    public var fix: String
    public var title: String
    public var tags: String
    public var pinned: Bool
    public init(
        _ problem: String, fix: String, tags: String = "", title: String = "", pinned: Bool = false,
        id: UUID = UUID()
    ) {
        self.problem = problem
        self.fix = fix
        self.tags = tags
        self.title = title
        self.pinned = pinned
        self.id = id
    }
    public init?(_ note: MemoryNote) {
        guard note.origin == .solution, let r = note.body.range(of: Self.separator) else { return nil }
        self.init(
            String(note.body[..<r.lowerBound]), fix: String(note.body[r.upperBound...]), tags: note.tags,
            title: note.title, pinned: note.pinned, id: note.id)
    }
    public var note: MemoryNote? {
        let problem = problem.trimmingCharacters(in: .whitespacesAndNewlines)
        let fix = fix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !problem.isEmpty, !fix.isEmpty, !problem.contains(Self.separator) else { return nil }
        let item = MemoryNote(
            title, body: problem + Self.separator + fix, tags: tags, origin: .solution, pinned: pinned, id: id)
        return item.valid ? item : nil
    }
}
public struct SolutionMatch: Sendable, Identifiable {
    public var id: UUID { item.id }
    public let item: MemoryNote
    public let score: Int
    public init(_ item: MemoryNote, score: Int) {
        self.item = item
        self.score = score
    }
}

struct ErrorTerms {
    let keys: Set<String>
    let tokens: [String]
    private let phrase: String
    private static let common: Set<String> = [
        "a", "the", "an", "to", "at", "of", "or", "on", "not", "in", "for", "is", "with", "it", "and", "from",
        "by", "this", "that", "error", "错误", "失败", "的", "了",
    ]
    init(_ input: String) {
        let basic = MemoryQuery.tokens(String(input.prefix(1600)))
        phrase = String(basic.prefix(240))
        let words = basic.split(separator: " ").prefix(230).map(String.init)
        var unique = Set<String>()
        var search = [String]()
        var lastHan: String?
        for token in words {
            let han = token.count == 1 && token.unicodeScalars.first.map { $0.value >= 0x3400 } == true
            let key = String(token.prefix(64))
            if !Self.common.contains(key), key.count >= 2 || han, unique.insert(key).inserted {
                search.append(key)
            }
            if han, let lastHan { unique.insert(lastHan + key) }
            lastHan = han ? key : nil
        }
        tokens = Array(search.prefix(32))
        keys = unique
    }
    func score(_ candidate: String) -> Int {
        guard !phrase.isEmpty else { return 0 }
        let other = ErrorTerms(candidate)
        if other.phrase == phrase { return 100 }
        if other.phrase.contains(phrase) && phrase.count >= 2 { return 99 }
        func cost(_ key: String) -> Int {
            if key.contains(where: \.isNumber) { return 5 }
            return key.count >= 2 ? 3 : 1
        }
        let shared = keys.intersection(other.keys)
        let covered = shared.reduce(0) { $0 + cost($1) }
        guard covered > 0, covered >= 2 || keys.count == 1 else { return 0 }
        let a = keys.reduce(0) { $0 + cost($1) }
        let b = other.keys.reduce(0) { $0 + cost($1) }
        return min(98, (70 * covered / max(1, a)) + (30 * covered / max(1, min(a, b))))
    }
}
