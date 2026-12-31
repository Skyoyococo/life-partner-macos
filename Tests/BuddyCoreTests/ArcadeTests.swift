import BuddyCore
import Foundation
import Testing

@Test func sproutDirectionAndFruit() {
    var snake = SproutSnake()
    snake.turn(.left)
    snake.advance()
    #expect(snake.heading == .right && snake.body[0] == 105)
    for _ in 1...3 { snake.advance() }
    #expect(snake.score == 1 && snake.body[0] == 108 && !snake.body.contains(snake.fruit))
    snake.turn(.down)
    snake.advance()
    snake.turn(.left)
    snake.advance()
    snake.turn(.up)
    snake.advance()
    #expect(snake.ended)
}
@Test func numberGardenMergesOnlyOnce() {
    let strip = NumberGarden.fold([2, 2, 2, 2, 4])
    #expect(strip.0 == [4, 4, 4, 0, 0] && strip.1 == 8)
    var game = NumberGarden(tiles: [64, 0, 64, 2, 0] + Array(repeating: 0, count: 15))
    let moved = game.slide(.right, add: false)
    #expect(moved && Array(game.tiles.prefix(5)) == [0, 0, 0, 128, 2])
    #expect(game.drops == 2 && game.score == 128)
    game.prune(3)
    game.prune(4)
    #expect(game.drops == 1 && game.tiles[3] == 128 && game.tiles[4] == 0)
    game.slide(.down, add: false)
    #expect(game.tiles[18] == 128)
    #expect(game.slide(.down, add: false) == false)
    var full = NumberGarden(tiles: (0..<20).map { $0 % 2 == 0 ? 16 : 8 })
    #expect(!full.movesLeft)
    full.slide(.left)
    #expect(full.score == 0)
}
@Test func reactionDeadlineAndPenalty() {
    var flash = ReactionRound()
    flash.tap(0.3)
    flash.tap(flash.next + 0.15)
    #expect(flash.hits == 1 && flash.misses == 1 && flash.score == 7)
    #expect((149...151).contains(flash.fastest))
    flash.tap(30)
    #expect(flash.hits == 1)
}
@Test func pairMatchUniqueMeaningAndSixPairs() {
    var pairs = PairGarden([GardenWord("five", "五"), GardenWord("Five", "五个"), GardenWord("5", "五")])
    #expect(pairs.tiles.count == 12)
    #expect(Set(pairs.tiles.map { $0.label.lowercased() }).count == 12)
    pairs.pick(0)
    pairs.pick(2)
    #expect(pairs.misses == 1 && pairs.matched.isEmpty)
    for i in 0..<12 { pairs.pick(i) }
    #expect(pairs.complete && pairs.score == 117)
}
@Test func calendarPuzzleAndRepeatedLetters() {
    #expect(GardenWord.seeds.allSatisfy { $0.term.utf8.count == 5 })
    #expect(
        DailyPuzzle.feedback("EERIE", against: "SLEEP") == [.elsewhere, .elsewhere, .missing, .missing, .missing])
    #expect(DailyPuzzle.feedback("SHEEP", against: "SLEEP") == [.correct, .missing, .correct, .correct, .correct])
    let day = Date()
    var puzzle = DailyPuzzle(now: day)
    #expect(puzzle.submit("12345") == false)
    let solution = puzzle.answer
    #expect(puzzle.submit(solution) == true)
    let restored = DailyPuzzle(now: day, saved: puzzle.tries)
    #expect(restored.finished && restored.won)
}
