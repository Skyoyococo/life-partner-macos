import AppKit
import BuddyCore
import Carbon.HIToolbox
import SwiftUI

@MainActor final class ArcadeHub {
    unowned let app: AppDelegate
    var work: Workbench { app.workbench }
    private(set) weak var run: ArcadeRun?
    init(_ app: AppDelegate) { self.app = app }
    func connect() {
        work.taskCompleted = { [weak self] in self?.interrupt("任务有新进展，游戏已暂停。") }
        app.modules.register(
            .games,
            state: { [weak self] in
                guard let run = self?.run else { return nil }
                return run.playing ? run.game.name : "已暂停"
            }, change: { [weak self] on in if !on { self?.stop() } })
    }
    func stop() {
        run?.stop()
        run = nil
    }
    func interrupt(_ reason: String, always: Bool = false) {
        if always || run?.autoPause == true { run?.pause(reason) }
    }
    func show() {
        guard app.modules.allows(.games), !app.deskGuard.active else { return }
        if let panel = work.windows["games"] {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let game = ArcadeRun(work)
        run = game
        let panel = work.windows.present(
            "games", "小青的休息室", 565, 592, onClose: { [weak self] in self?.stop() },
            content: {
                ArcadePanel(run: game)
            })
        panel.contentMinSize = NSSize(width: 490, height: 492)
        panel.onKeyDown = { [weak game] in game?.key($0) ?? false }
        panel.onBackground = { [weak game] in game?.pause("切回游戏后点「继续」") }
    }
}

/// The whole game session belongs to the panel. Only the snake and reflex round
/// schedule work. The other games are exclusively input-driven.
@MainActor final class ArcadeRun: ObservableObject {
    unowned let work: Workbench
    var defaults: UserDefaults? { work.defaults }
    @Published private(set) var game: ArcadeGame = .snake
    @Published private(set) var playing = false
    @Published private(set) var started = false
    @Published private(set) var ended = false
    @Published private(set) var status = ""
    // Redraw the small AppKit board on a step. Rediff the rest of the SwiftUI
    // panel only for a score change or a game-state transition.
    private(set) var snake = SproutSnake()
    var redrawSnake: (SproutSnake) -> Void = { _ in }
    @Published private(set) var garden = NumberGarden()
    @Published private(set) var flash = ReactionRound()
    @Published private(set) var pairs = PairGarden([])
    @Published private(set) var puzzle = DailyPuzzle()
    @Published private(set) var elapsed = 0.0
    @Published var guess = ""
    @Published var autoPause: Bool { didSet { defaults?.set(autoPause, forKey: "arcade.pause") } }
    @Published var hint = false
    private var ticking: Task<Void, Never>?
    private var startTime: Double?
    private var activeTime: Double = 0
    private var previous: NumberGarden?
    var canUndo: Bool { previous != nil }
    var hasTimer: Bool { ticking != nil }
    var score: Int {
        switch game {
        case .snake: snake.score
        case .merge: garden.score
        case .flash: flash.score
        case .pairs: pairs.score
        case .guess: puzzle.won ? 7 - puzzle.tries.count : 0
        }
    }
    var best: Int { max(score, defaults?.integer(forKey: "best." + game.id) ?? 0) }
    var duration: Double { activeTime + (startTime.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0) }
    var rule: String {
        switch game {
        case .snake: "方向键或轻扫。可以穿过边缘，别碰到自己的尾巴。"
        case .merge: "方向键合并同数。点 2 或 4 消耗一滴水清除，合成 128 以上可补充。"
        case .flash: "变绿才点，或按空格。命中加 10 分，抢跑扣 3 分。"
        case .pairs: "把英文和中文配成一对。优先使用单词本中待复习的短词。"
        case .guess: "输入 5 个英文字母。绿为位置正确，黄色表示换个位置。"
        }
    }
    init(_ work: Workbench) {
        self.work = work
        autoPause = work.defaults?.object(forKey: "arcade.pause") as? Bool ?? true
        choose(ArcadeGame(rawValue: work.defaults?.string(forKey: "arcade.game") ?? "") ?? .snake)
    }
    func stop() {
        pause("")
        ticking?.cancel()
        ticking = nil
        redrawSnake = { _ in }
    }
    func unloadWords() {
        if game == .pairs { choose(.pairs) } else { pairs = PairGarden([]) }
    }
    func choose(_ selection: ArcadeGame) {
        pause("")
        game = selection
        status = ""
        ended = false
        started = false
        hint = false
        elapsed = 0
        activeTime = 0
        startTime = nil
        previous = nil
        defaults?.set(game.id, forKey: "arcade.game")
        switch selection {
        case .snake:
            snake = SproutSnake()
            redrawSnake(snake)
        case .merge: garden = NumberGarden()
        case .flash: flash = ReactionRound()
        case .pairs:
            var words = [GardenWord]()
            if work.app.modules.allows(.language) {
                let lib = work.app.language.library
                lib.load()
                let cards = lib.deck.cards
                let now = Date()
                let due = cards.lazy.filter { $0.due <= now }.prefix(40).shuffled()
                let rest = cards.lazy.filter { $0.due > now }.prefix(40).shuffled()
                words = (due + rest).map { GardenWord($0.term, $0.meaning) }
            }
            pairs = PairGarden(words)
        case .guess:
            guess = ""
            let fresh = DailyPuzzle()
            let saved =
                defaults?.string(forKey: "arcade.today") == fresh.stamp
                ? defaults?.stringArray(forKey: "arcade.guesses") ?? [] : []
            puzzle = DailyPuzzle(saved: saved)
            ended = puzzle.finished
            if ended { status = answerText }
        }
    }
    func play() {
        guard !playing, work.app.modules.allows(.games), !work.app.deskGuard.active else { return }
        if game == .guess && DailyPuzzle().stamp != puzzle.stamp { choose(.guess) }
        if ended {
            if game == .guess { return }
            choose(game)
        }
        status = ""
        playing = true
        started = true
        if game == .flash { startTime = ProcessInfo.processInfo.systemUptime }
        if game == .snake || game == .flash { schedule() }
    }
    private func schedule() {
        ticking?.cancel()
        guard playing else {
            ticking = nil
            return
        }
        let interval = game == .snake ? snake.interval : min(100, max(15, Int((flash.next - elapsed) * 1000)))
        let delay = game == .flash && flash.green(elapsed) ? 100 : interval
        ticking = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self, playing, !Task.isCancelled else { return }
            if game == .snake {
                let before = snake.score
                snake.advance()
                redrawSnake(snake)
                if before != snake.score { objectWillChange.send() }
                if snake.ended {
                    finish("本局吃到 \(snake.score) 颗果子。")
                    return
                }
            } else {
                elapsed = duration
                if elapsed >= ReactionRound.duration {
                    finish("命中 \(flash.hits) 次，抢跑 \(flash.misses) 次。")
                    return
                }
            }
            schedule()
        }
    }
    private func saveScore() {
        if let defaults, score > defaults.integer(forKey: "best." + game.id) {
            defaults.set(score, forKey: "best." + game.id)
        }
    }
    func pause(_ reason: String = "已暂停") {
        guard playing else { return }
        if game == .flash {
            activeTime = duration
            elapsed = activeTime
            startTime = nil
        }
        ticking?.cancel()
        ticking = nil
        saveScore()
        playing = false
        status = reason
    }
    private func finish(_ message: String) {
        pause(message)
        ended = true
    }
    func move(_ direction: GameDirection) {
        guard playing else { return }
        if game == .snake { snake.turn(direction) }
        if game == .merge {
            let backup = garden
            if garden.slide(direction) {
                previous = backup
                checkGarden()
            }
        }
    }
    private func checkGarden() {
        if garden.won { finish("2048 长成啦！") } else if !garden.movesLeft { finish("花园满了，来开新的一局吧。") }
    }
    func trim(_ i: Int) {
        guard playing, game == .merge else { return }
        let backup = garden
        garden.prune(i)
        if garden.drops != backup.drops {
            previous = backup
            checkGarden()
        }
    }
    func undo() {
        guard playing, game == .merge, let backup = previous else { return }
        garden = backup
        previous = nil
    }
    func react() {
        guard game == .flash, playing else { return }
        elapsed = duration
        flash.tap(elapsed)
        schedule()
    }
    func pick(_ id: Int) {
        guard game == .pairs, playing else { return }
        pairs.pick(id)
        if pairs.complete { finish("六组全对！本局失误 \(pairs.misses) 次。") }
    }
    private var answerText: String {
        (puzzle.won ? "猜中了！" : "今日答案 ") + puzzle.answer + " · " + puzzle.puzzle.meaning
    }
    func letter(_ value: String) {
        guard game == .guess, playing else { return }
        if DailyPuzzle().stamp != puzzle.stamp {
            choose(.guess)
            return
        }
        switch value {
        case "↩":
            guard puzzle.submit(guess) else {
                status = "请输入 5 个英文字母，不能重复猜同一个词。"
                return
            }
            defaults?.set(puzzle.tries, forKey: "arcade.guesses")
            defaults?.set(puzzle.stamp, forKey: "arcade.today")
            guess = ""
            status = ""
            if puzzle.finished { finish(answerText) }
        case "⌫":
            if !guess.isEmpty { guess.removeLast() }
            status = ""
        default:
            if value.utf8.count == 1, let ch = value.utf8.first, (65...90).contains(ch), guess.count < 5 {
                guess += value
                status = ""
            }
        }
    }
    func key(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let code = Int(event.keyCode)
        if code == kVK_Space {
            if event.isARepeat { return true }
            if !playing { play() } else if game == .flash { react() } else { pause() }
            return true
        }
        if playing, game == .guess {
            if code == kVK_Return || code == kVK_ANSI_KeypadEnter {
                letter("↩")
                return true
            }
            if code == kVK_Delete {
                letter("⌫")
                return true
            }
            if let character = event.charactersIgnoringModifiers?.uppercased(), character.count == 1 {
                letter(character)
                return true
            }
        }
        guard [.snake, .merge].contains(game),
            let dir =
                ([
                    kVK_LeftArrow: GameDirection.left, kVK_RightArrow: .right, kVK_UpArrow: .up,
                    kVK_DownArrow: .down,
                ])[code]
        else { return false }
        if !event.isARepeat {
            if !playing && !ended { play() }
            move(dir)
        }
        return true
    }
}
