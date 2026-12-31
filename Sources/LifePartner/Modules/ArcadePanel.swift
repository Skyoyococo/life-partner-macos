import BuddyCore
import SwiftUI

struct ArcadePanel: View {
    @ObservedObject var run: ArcadeRun
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                DeskTitle("小青的休息室", "gamecontroller.fill", "得分 \(run.score)     最佳 \(run.best)")
                Spacer()
                Toggle("任务有进展时暂停", isOn: $run.autoPause).toggleStyle(.checkbox)
            }
            Picker("游戏", selection: Binding(get: { run.game }, set: run.choose)) {
                ForEach(ArcadeGame.allCases) { g in Text(g.name).tag(g) }
            }.pickerStyle(.segmented).labelsHidden()
            ZStack {
                RoundedRectangle(cornerRadius: 19).fill(Color.white)
                Group {
                    switch run.game {
                    case .snake: SnakeGarden(run: run).contentShape(Rectangle()).gesture(swipe)
                    case .merge: MergeGarden(run: run).gesture(swipe)
                    case .flash: flash
                    case .pairs: pairs
                    case .guess: PuzzleView(run: run)
                    }
                }.padding(12).allowsHitTesting(run.playing)
                if !run.playing && !run.ended {
                    Button {
                        run.play()
                    } label: {
                        Label(run.started ? "继续" : "开始", systemImage: "play.fill")
                            .font(.system(size: 16, weight: .semibold)).padding(.horizontal, 25).padding(
                                .vertical, 13
                            )
                            .background(Color.lpGreen, in: Capsule()).foregroundStyle(.white)
                            .overlay(Capsule().stroke(.white, lineWidth: 2))
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Text(run.status.isEmpty ? run.rule : run.status).font(.callout).foregroundStyle(
                    run.status.isEmpty ? Color.lpMuted : Color.lpGreen
                ).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if run.game == .merge {
                    Button {
                        run.undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }.disabled(!run.playing || !run.canUndo).help("撤销一步")
                }
                if run.game != .guess {
                    Button {
                        run.choose(run.game)
                        run.play()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }.help("重新开始")
                } else {
                    Button(run.hint ? "收起提示" : "提示") { run.hint.toggle() }.disabled(run.ended)
                }
                Button(
                    run.playing
                        ? "暂停" : run.ended ? (run.game == .guess ? "已完成" : "再来一局") : run.started ? "继续" : "开始"
                ) {
                    if run.playing { run.pause() } else { run.play() }
                }.buttonStyle(.borderedProminent).disabled(
                    run.ended && run.game == .guess && run.puzzle.stamp == DailyPuzzle().stamp)
            }.frame(minHeight: 34)
        }.padding(16)
    }
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 16).onEnded { drag in
            let d = drag.translation
            run.move(abs(d.width) > abs(d.height) ? (d.width > 0 ? .right : .left) : (d.height > 0 ? .down : .up))
        }
    }
    private var flash: some View {
        let green = run.flash.green(run.elapsed) && run.playing
        return Button {
            run.react()
        } label: {
            VStack(spacing: 13) {
                HStack {
                    Text("成功 \(run.flash.hits)")
                    Spacer()
                    Text("抢跑 \(run.flash.misses)")
                }
                .monospacedDigit().fontWeight(.semibold)
                Spacer()
                Image(systemName: green ? "bolt.fill" : "leaf.fill").font(.system(size: 40))
                Text(green ? "现在点！" : run.ended ? "时间到" : "等绿灯")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text(String(format: "%.1f 秒", max(0, 30 - run.elapsed))).monospacedDigit().font(.title3)
                Spacer()
                HStack {
                    Text("最快 " + (run.flash.fastest > 0 ? "\(run.flash.fastest) ms" : "—"))
                    Spacer()
                    Text(run.flash.last.map { "上次 \($0) ms" } ?? (run.flash.misses > 0 ? "早了一点" : "按空格也可以"))
                }.monospacedDigit()
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    green ? Color.lpGreen : Color(nsColor: NSColor(0xFFF0D5)),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .foregroundStyle(green ? .white : Color(nsColor: NSColor(0x795638))).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var pairs: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<4, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { col in
                        let tile = run.pairs.tiles[row * 3 + col]
                        let done = run.pairs.matched.contains(tile.pair)
                        let active = run.pairs.selected == tile.id
                        let mistake = run.pairs.wrong == tile.id
                        Button {
                            run.pick(tile.id)
                        } label: {
                            Group {
                                if done {
                                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(
                                        Color.lpGreen)
                                } else {
                                    Text(tile.label).lineLimit(3).minimumScaleFactor(0.65).multilineTextAlignment(
                                        .center)
                                }
                            }.font(.system(size: 16, weight: .semibold)).padding(6)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .foregroundStyle(active ? Color.white : Color.lpInk)
                                .background(
                                    done
                                        ? Color.lpMint
                                        : active
                                            ? Color.lpGreen
                                            : mistake
                                                ? Color(nsColor: NSColor(0xFFDECF))
                                                : Color(nsColor: NSColor(tile.id % 2 == 0 ? 0xE6F2FF : 0xF1EDFF)),
                                    in: RoundedRectangle(cornerRadius: 13)
                                )
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(done)
                    }
                }
            }
        }
    }
}

/// A 16 × 12 board needs only a few paths. Draw directly into the window backing
/// store, without starting a SwiftUI Canvas/Metal rendering pipeline.
private struct SnakeGarden: NSViewRepresentable {
    let run: ArcadeRun
    func makeNSView(context: Context) -> SnakeBoard {
        let board = SnakeBoard()
        board.wantsLayer = true
        board.layerContentsRedrawPolicy = .onSetNeedsDisplay
        run.redrawSnake = { [weak board] snake in
            board?.snake = snake
            board?.needsDisplay = true
        }
        return board
    }
    func updateNSView(_ view: SnakeBoard, context: Context) {
        let snake = run.snake
        guard
            view.snake.body != snake.body || view.snake.fruit != snake.fruit || view.snake.heading != snake.heading
        else { return }
        view.snake = snake
        view.needsDisplay = true
    }
}
private final class SnakeBoard: CanvasView {
    var snake = SproutSnake()
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let size = bounds.size
        box(bounds, 14, NSColor(0xEDF8EC))
        let w = size.width / CGFloat(SproutSnake.width)
        let h = size.height / CGFloat(SproutSnake.height)
        let d = min(w, h)
        func point(_ idx: Int) -> CGPoint {
            CGPoint(
                x: (CGFloat(idx % SproutSnake.width) + 0.5) * w, y: (CGFloat(idx / SproutSnake.width) + 0.5) * h)
        }
        func circle(_ p: CGPoint, _ radius: CGFloat, _ color: NSColor) {
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
        }
        let dots = NSColor.accent.withAlphaComponent(0.18)
        for i in 0..<SproutSnake.size { circle(point(i), 1.4, dots) }
        if snake.fruit >= 0 {
            let p = point(snake.fruit)
            circle(p, 0.37 * d, NSColor(0xF87568))
            circle(p.applying(.init(translationX: -0.1 * d, y: -0.1 * d)), 0.08 * d, .white)
            ctx.setFillColor(NSColor.accent.cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x, y: p.y - d * 0.58, width: d * 0.33, height: d * 0.23))
        }
        let body = snake.body.reversed()
        let green = NSColor(0x4DB585)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(green.cgColor)
        ctx.setLineWidth(d * 0.8)
        for (i, index) in body.enumerated() {
            let p = point(index)
            if i > 0 {
                let previous = point(snake.body[snake.body.count - i])
                if abs(p.x - previous.x) < 1.3 * w && abs(p.y - previous.y) < 1.3 * h {
                    ctx.move(to: previous)
                    ctx.addLine(to: p)
                    ctx.strokePath()
                }
            }
            circle(p, d * 0.41, green)
        }
        for (i, index) in body.enumerated() where i % 2 == 0 { circle(point(index), d * 0.16, NSColor(0x9CDE96)) }
        let p = point(snake.body[0])
        let x = CGFloat(snake.heading.offset.0)
        let y = CGFloat(snake.heading.offset.1)
        func face(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
            CGPoint(x: p.x + (x * a - y * b) * d, y: p.y + (y * a + x * b) * d)
        }
        ctx.move(to: p)
        ctx.addLine(to: face(0.72, 0))
        for t: CGFloat in [-0.08, 0.08] {
            ctx.move(to: face(0.72, 0))
            ctx.addLine(to: face(0.80, t))
        }
        ctx.setStrokeColor(NSColor.systemPink.cgColor)
        ctx.setLineWidth(2)
        ctx.strokePath()
        circle(p, d * 0.53, NSColor(0x235842))
        circle(p, d * 0.46, NSColor(0x86DBA0))
        for t: CGFloat in [-0.24, 0.24] {
            circle(face(0.17, t), 0.11 * d, .white)
            circle(face(0.20, t), 0.07 * d, .ink)
        }
    }
}

private struct MergeGarden: View {
    @ObservedObject var run: ArcadeRun
    private func fill(_ n: Int) -> Color {
        let palette: [Int] = [
            0xF2F5EF, 0xDEF4E2, 0xC3EDD6, 0xA4DEBB, 0xFFE4A8, 0xFFCE97, 0xFFBAAF, 0xA8D5F8, 0xBBBCF3, 0x8D9EED,
            0x459068, 0x176849, 0x23362C,
        ]
        return Color(nsColor: NSColor(palette[min(palette.count - 1, n == 0 ? 0 : n.trailingZeroBitCount)]))
    }
    var body: some View {
        VStack(spacing: 9) {
            HStack {
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: i < run.garden.drops ? "drop.fill" : "drop").foregroundStyle(Color.blue)
                }
                Spacer()
                Text("最高数字  \(run.garden.tiles.max() ?? 0)").font(.callout.bold()).foregroundStyle(Color.lpMuted)
            }
            Grid(horizontalSpacing: 7, verticalSpacing: 7) {
                ForEach(0..<NumberGarden.height, id: \.self) { row in
                    GridRow {
                        ForEach(0..<NumberGarden.width, id: \.self) { col in
                            let index = row * NumberGarden.width + col
                            let n = run.garden.tiles[index]
                            Button {
                                run.trim(index)
                            } label: {
                                Text(n > 0 ? "\(n)" : "").font(.system(size: 26, weight: .bold, design: .rounded))
                                    .contentTransition(.numericText()).minimumScaleFactor(0.54).lineLimit(1)
                                    .foregroundStyle(n >= 512 ? Color.white : Color.lpInk)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(fill(n), in: RoundedRectangle(cornerRadius: 14))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.animation(.easeOut(duration: 0.12), value: run.garden.tiles)
        }
    }
}

private struct PuzzleView: View {
    @ObservedObject var run: ArcadeRun
    var body: some View {
        let tries = run.puzzle.tries
        VStack(spacing: 7) {
            Text(run.hint || run.ended ? "提示 · " + run.puzzle.puzzle.meaning : "每日一词  ·  \(tries.count) / 6")
                .fontWeight(.medium).foregroundStyle(Color.lpGreen)
            Grid(horizontalSpacing: 6, verticalSpacing: 5) {
                ForEach(0..<6, id: \.self) { row in
                    let done = row < tries.count
                    let word = done ? tries[row] : row == tries.count ? run.guess : ""
                    let letters = Array(word)
                    let marks = DailyPuzzle.feedback(word, against: run.puzzle.answer)
                    GridRow {
                        ForEach(0..<5, id: \.self) { column in
                            let mark: DailyPuzzle.Mark? = done && column < marks.count ? marks[column] : nil
                            Text(column < letters.count ? String(letters[column]) : " ")
                                .font(.system(size: 20, weight: .bold, design: .rounded)).minimumScaleFactor(0.7)
                                .frame(maxWidth: 51, maxHeight: 43)
                                .foregroundStyle(mark == .correct ? .white : Color.lpInk)
                                .background(
                                    mark == .correct
                                        ? Color.lpGreen
                                        : mark == .elsewhere
                                            ? Color(nsColor: NSColor(0xFFDB87))
                                            : mark == .missing ? Color(nsColor: NSColor(0xD9DFDC)) : Color.lpPaper,
                                    in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }
            }
            ForEach(["QWERTYUIOP", "ASDFGHJKL", "⌫ZXCVBNM↩"], id: \.self) { line in
                HStack(spacing: 5) {
                    ForEach(Array(line), id: \.self) { character in
                        Button {
                            run.letter(String(character))
                        } label: {
                            Text(String(character)).font(.system(size: 14, weight: .semibold, design: .rounded))
                                .frame(maxWidth: character == "↩" || character == "⌫" ? 58 : 40, maxHeight: 32)
                                .background(Color.lpMint, in: RoundedRectangle(cornerRadius: 8)).contentShape(
                                    Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.frame(maxHeight: 32)
            }
        }
    }
}
