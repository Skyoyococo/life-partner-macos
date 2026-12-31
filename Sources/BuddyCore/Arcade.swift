import Foundation

public enum ArcadeGame: String, CaseIterable, Sendable, Identifiable {
    case snake, merge, flash, pairs, guess
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .snake: "小青贪吃蛇"
        case .merge: "凑到 2048"
        case .flash: "30 秒反应"
        case .pairs: "单词消消乐"
        case .guess: "每日猜单词"
        }
    }
}
public enum GameDirection: CaseIterable, Sendable {
    case up, right, down, left
    public var offset: (Int, Int) {
        switch self {
        case .up: (0, -1)
        case .right: (1, 0)
        case .down: (0, 1)
        case .left: (-1, 0)
        }
    }
}

public struct SproutSnake: Sendable {
    public static let width = 16, height = 12
    public static let size = width * height
    public private(set) var body = [104, 103, 102, 101]
    public private(set) var fruit = 108
    public private(set) var heading = GameDirection.right
    private var pending: GameDirection?
    public private(set) var ended = false
    public var score: Int { body.count - 4 }
    public var interval: Int { max(100, 255 - score * 7) }
    public init() {}
    public mutating func turn(_ direction: GameDirection) {
        let (x, y) = direction.offset
        let (a, b) = heading.offset
        guard !ended, x + a != 0 || y + b != 0 else { return }
        pending = direction
    }
    public mutating func advance() {
        guard !ended else { return }
        heading = pending ?? heading
        pending = nil
        let (dx, dy) = heading.offset
        let x = (body[0] % Self.width + dx + Self.width) % Self.width
        let y = (body[0] / Self.width + dy + Self.height) % Self.height
        let next = y * Self.width + x
        let grew = next == fruit
        guard !body.dropLast(grew ? 0 : 1).contains(next) else {
            ended = true
            return
        }
        if !grew { body.removeLast() }
        body.insert(next, at: 0)
        if grew {
            let full = Set(body)
            if let place = (0..<Self.size).filter({ !full.contains($0) }).randomElement() {
                fruit = place
            } else {
                fruit = -1
                ended = true
            }
        }
    }
}

/// A five-column garden. Every 128-point merge earns a chance to clear a 2 or 4.
public struct NumberGarden: Sendable {
    public static let width = 5, height = 4
    public static let size = width * height
    public private(set) var tiles: [Int]
    public private(set) var score = 0
    public private(set) var drops = 1
    public var won: Bool { tiles.contains(2048) }
    public var canPrune: Bool { drops > 0 && tiles.contains(where: { $0 == 2 || $0 == 4 }) }
    public var movesLeft: Bool {
        if canPrune || tiles.contains(0) { return true }
        for i in tiles.indices {
            if i % Self.width > 0 && tiles[i - 1] == tiles[i] { return true }
            if i >= Self.width && tiles[i - Self.width] == tiles[i] { return true }
        }
        return false
    }
    public init(tiles: [Int]? = nil) {
        if let tiles, tiles.count == Self.size, tiles.allSatisfy({ (0...2048).contains($0) }) {
            self.tiles = tiles
        } else {
            self.tiles = Array(repeating: 0, count: Self.size)
            spawn()
            spawn()
        }
    }
    private mutating func spawn() {
        if let i = tiles.indices.filter({ tiles[$0] == 0 }).randomElement() {
            tiles[i] = Int.random(in: 0..<10) == 0 ? 4 : 2
        }
    }
    public mutating func prune(_ index: Int) {
        guard drops > 0, tiles.indices.contains(index), [2, 4].contains(tiles[index]) else { return }
        drops -= 1
        tiles[index] = 0
    }
    public static func fold(_ input: [Int]) -> ([Int], Int, Int) {
        let strip = input.filter { $0 > 0 }
        var i = 0
        var output = [Int]()
        var points = 0
        var drops = 0
        while i < strip.count {
            var value = strip[i]
            if i + 1 < strip.count, strip[i + 1] == value {
                value *= 2
                points += value
                i += 1
                if value >= 128 { drops += 1 }
            }
            output.append(value)
            i += 1
        }
        output += Array(repeating: 0, count: input.count - output.count)
        return (output, points, drops)
    }
    @discardableResult public mutating func slide(_ direction: GameDirection, add: Bool = true) -> Bool {
        guard !won else { return false }
        let horizontal = direction == .left || direction == .right
        let reversed = direction == .right || direction == .down
        let length = horizontal ? Self.width : Self.height
        let lines = horizontal ? Self.height : Self.width
        let original = tiles
        for line in 0..<lines {
            let coords = (0..<length).map { i in
                let j = reversed ? length - 1 - i : i
                return horizontal ? line * Self.width + j : j * Self.width + line
            }
            let (values, gain, water) = Self.fold(coords.map { tiles[$0] })
            for (i, j) in coords.enumerated() { tiles[j] = values[i] }
            score += gain
            drops = min(3, drops + water)
        }
        if original == tiles { return false }
        if add && !won { spawn() }
        return true
    }
}

public struct ReactionRound: Sendable {
    public static let duration = 30.0
    public private(set) var hits = 0
    public private(set) var misses = 0
    public private(set) var fastest = 0
    public private(set) var next = 1.1
    public private(set) var last: Int?
    public var score: Int { max(0, hits * 10 - misses * 3) }
    public init() {}
    public func green(_ elapsed: TimeInterval) -> Bool { elapsed >= next && elapsed < Self.duration }
    public mutating func tap(_ elapsed: TimeInterval) {
        guard elapsed >= 0, elapsed < Self.duration else { return }
        if green(elapsed) {
            let ms = max(1, Int((elapsed - next) * 1000))
            hits += 1
            fastest = fastest == 0 ? ms : min(fastest, ms)
            last = ms
        } else {
            misses += 1
            last = nil
        }
        next = elapsed + Double.random(in: 0.65...1.8)
    }
}

public struct GardenWord: Equatable, Sendable {
    public var term: String
    public var meaning: String
    public init(_ term: String, _ meaning: String) {
        self.term = term
        self.meaning = meaning
    }
    /// Short words also serve as an offline fallback for an empty wordbook.
    public static let seeds: [Self] = [
        .init("beach", "沙滩"), .init("lemon", "柠檬"), .init("sleep", "睡觉"), .init("light", "光线"),
        .init("watch", "手表"), .init("bread", "面包"), .init("green", "绿色"), .init("dream", "梦"),
        .init("cloud", "云朵"), .init("apple", "苹果"), .init("snack", "零食"), .init("smile", "微笑"),
        .init("plant", "植物"), .init("snake", "蛇"), .init("water", "水"), .init("quiet", "安静"),
        .init("music", "音乐"), .init("money", "钱"), .init("phone", "手机"), .init("paper", "纸"),
        .init("stone", "石头"), .init("happy", "开心"), .init("chair", "椅子"), .init("glass", "玻璃"),
        .init("queen", "女王"), .init("honey", "蜂蜜"), .init("grape", "葡萄"), .init("peach", "桃子"),
        .init("heart", "心脏"), .init("lunch", "午餐"), .init("river", "河流"), .init("train", "火车"),
        .init("clock", "时钟"), .init("mouse", "老鼠"), .init("table", "桌子"), .init("sugar", "糖"),
        .init("tiger", "老虎"), .init("piano", "钢琴"), .init("white", "白色"), .init("fresh", "新鲜"),
        .init("fruit", "水果"), .init("human", "人类"), .init("brain", "大脑"), .init("daily", "日常"),
        .init("house", "房子"), .init("laugh", "大笑"), .init("lucky", "幸运"), .init("sweet", "甜的"),
    ]
}
public struct PairGarden: Sendable {
    public struct Tile: Identifiable, Sendable {
        public let id: Int
        public let label: String
        public var pair: Int { id / 2 }
    }
    public let tiles: [Tile]
    public private(set) var selected: Int?
    public private(set) var matched = Set<Int>()
    public private(set) var misses = 0
    public private(set) var wrong: Int?
    public var complete: Bool { matched.count == 6 }
    public var score: Int { max(0, matched.count * 20 - misses * 3) }
    public init(_ words: [GardenWord]) {
        var seen = Set<String>()
        var pairs = [Tile]()
        for word in words + GardenWord.seeds.shuffled() {
            let a = word.term.trimmingCharacters(in: .whitespacesAndNewlines)
            let b = word.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !a.isEmpty, !b.isEmpty, a.count <= 18, b.count <= 24, a.lowercased() != b.lowercased(),
                !seen.contains(a.lowercased()), !seen.contains(b.lowercased())
            else { continue }
            seen.insert(a.lowercased())
            seen.insert(b.lowercased())
            pairs.append(Tile(id: pairs.count, label: a))
            pairs.append(Tile(id: pairs.count, label: b))
            if pairs.count == 12 { break }
        }
        tiles = pairs.shuffled()
    }
    public mutating func pick(_ tile: Int) {
        guard (0..<tiles.count).contains(tile), !matched.contains(tile / 2) else { return }
        wrong = nil
        if let previous = selected {
            selected = nil
            guard previous != tile else { return }
            if previous / 2 == tile / 2 {
                matched.insert(tile / 2)
            } else {
                misses += 1
                wrong = tile
            }
        } else {
            selected = tile
        }
    }
}

public struct DailyPuzzle: Sendable {
    public enum Mark: Int, Sendable { case missing, elsewhere, correct }
    public let stamp: String
    public let puzzle: GardenWord
    public private(set) var tries = [String]()
    public var answer: String { puzzle.term.uppercased() }
    public var won: Bool { tries.last == answer }
    public var finished: Bool { won || tries.count >= 6 }
    public init(now: Date = Date(), calendar: Calendar = .current, saved: [String] = []) {
        let day = calendar.startOfDay(for: now)
        let index =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: Date(timeIntervalSince1970: 0)), to: day
            ).day ?? 0
        stamp = String(index)
        let words = GardenWord.seeds
        puzzle = words[abs(index) % words.count]
        for value in saved.prefix(6) { _ = submit(value) }
    }
    @discardableResult public mutating func submit(_ word: String) -> Bool {
        let guess = word.uppercased()
        guard !finished, guess.utf8.count == 5, guess.utf8.allSatisfy({ (65...90).contains($0) }),
            !tries.contains(guess)
        else { return false }
        tries.append(guess)
        return true
    }
    /// Allocate exact positions first, then consume each remaining letter at most once.
    public static func feedback(_ guess: String, against target: String) -> [Mark] {
        let word = Array(guess)
        let answer = Array(target)
        guard word.count == answer.count else { return [] }
        var remaining = [Character: Int]()
        var result = Array(repeating: Mark.missing, count: word.count)
        for i in word.indices {
            if word[i] == answer[i] { result[i] = .correct } else { remaining[answer[i], default: 0] += 1 }
        }
        for i in word.indices where result[i] != .correct && remaining[word[i], default: 0] > 0 {
            result[i] = .elsewhere
            remaining[word[i], default: 0] -= 1
        }
        return result
    }
}
