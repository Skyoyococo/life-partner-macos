import AppKit
import BuddyCore
import SwiftUI

@MainActor final class WaitState: ObservableObject {
    let estimate: Double?
    let sourceName: String
    let key: String
    @Published var mode: Pastime
    @Published var running = false
    @Published var result: String?
    @Published var image: CGImage?
    @Published var seconds = 60
    @Published var drops = 0
    @Published var target = Int.random(in: 0..<12)
    @Published var playing = false
    private(set) var elapsed: TimeInterval = 0
    private var started: Date?
    init(_ session: LiveSession, settings: WatchSettings, activity: Activity) {
        key = "wait." + session.id.uuidString
        sourceName = session.source.name
        mode = settings.pastime
        estimate = activity.log.estimate(settings.family)
    }
    func setRunning(_ active: Bool) {
        if let started { elapsed += max(0, -started.timeIntervalSinceNow) }
        started = active ? Date() : nil
        running = active
        if !active { playing = false }
    }
    func duration(_ now: Date) -> String {
        let t = elapsed + max(0, started.map { now.timeIntervalSince($0) } ?? 0)
        return (running ? "已等 " : "已暂停 · ") + LogMetric.waiting.display(t)
            + (estimate.map { " · 同类通常 " + LogMetric.waiting.display($0) } ?? " · 同类记录不足 3 次")
    }
    func move() { target = (target + Int.random(in: 1...11)) % 12 }
    func tap(_ i: Int) {
        guard running, playing, i == target, seconds > 0 else { return }
        drops += 1
        move()
    }
    func tick() {
        guard running, playing, mode == .game, seconds > 0 else { return }
        seconds -= 1
        move()
        if seconds == 0 { playing = false }
    }
}

extension Workbench {
    func prepareWaiting(_ session: LiveSession) {
        guard let settings = session.settings else { return }
        let id = session.id
        let state = WaitState(session, settings: settings, activity: activity)
        session.showWaiting = { [weak self] in
            guard let self else { return }
            if state.mode == .quiet { state.mode = .words }
            windows.present(
                state.key, "等一会儿", 432, 425, peek: true, onClose: { state.playing = false },
                content: {
                    WaitingRoom(
                        w: state, library: app.language.library, bag: bag, modules: app.modules,
                        close: { [weak self] in self?.windows.close(state.key) })
                })
        }
        session.state = { [weak self] active in
            self?.activity.updateWait(id, running: active)
            state.setRunning(active)
        }
        session.merged = { [weak self] in self?.grouped?.includes(.watch(id)) == true }
        session.onEnd = { [weak self] matched, image in
            guard let self else { return }
            grouped?.signal(.watch(id), ok: matched)
            activity.endWait(id, completed: matched ? settings.family : nil)
            if !matched || rest.sleeping { windows.close(state.key) }
            if matched {
                taskCompleted()
                state.result = settings.message
                state.image = image
                if let flow = settings.flowID { onWatchMatch(flow) }
            }
        }
        if settings.pastime != .quiet { session.showWaiting() }
    }
}

struct WaitingRoom: View {
    @ObservedObject var w: WaitState
    let library: WordLibrary
    @ObservedObject var bag: Backpack
    @ObservedObject var modules: ModuleManager
    let close: () -> Void
    @ShotState var cards = [WordCard]()
    @ShotState var index = 0
    @ShotState var revealed = false
    var body: some View {
        VStack(spacing: 14) {
            if let result = w.result {
                DeskTitle("有结果啦", "checkmark.seal.fill", w.sourceName)
                Spacer()
                if let image = w.image {
                    Image(decorative: image, scale: 2).resizable().scaledToFit().clipShape(
                        RoundedRectangle(cornerRadius: 10))
                }
                Text(result).bold().font(.title3).multilineTextAlignment(.center).lineLimit(3)
                Text("代你等了 " + LogMetric.waiting.display(w.elapsed)).foregroundStyle(Color.lpMuted)
                Spacer()
                Button("知道啦", action: close).buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    DeskTitle("等一会儿 · " + w.sourceName, "hourglass", w.duration(context.date))
                }
                Picker("等候", selection: $w.mode) {
                    ForEach(Pastime.allCases.filter { $0 != .quiet }) { m in Text(m.rawValue).tag(m) }
                }.labelsHidden().pickerStyle(.segmented)
                Group {
                    switch w.mode {
                    case .game: if modules.allows(.games) { game } else { disabled("games") }
                    case .words: if modules.allows(.language) { words } else { disabled("words") }
                    case .reading: if modules.allows(.pocket) { reading } else { disabled("bag") }
                    case .quiet: EmptyView()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).sheetCard()
                HStack {
                    Text("任务完成后自动停下").font(.caption).foregroundStyle(Color.lpMuted)
                    Spacer()
                    if modules.allows(.games) {
                        Button("小青的休息室") {
                            w.playing = false
                            modules.app.workbench.arcade.show()
                        }
                    }
                    Button("安静等待", action: close)
                }
            }
        }.padding(16).onChange(of: modules.policy) { _, new in
            if !new.allows(.games) { w.playing = false }
            if !new.allows(.language) { cards = [] } else if cards.isEmpty { prepareCards() }
        }.onAppear { prepareCards() }.onChange(of: w.mode) { w.playing = false }
    }
    private func disabled(_ id: String) -> some View {
        Button("模块已停用 · 前往管理") { modules.show(id) }
    }
    private func prepareCards() {
        guard modules.allows(.language) else { return }
        library.load()
        let deck = library.deck
        let due = deck.due(at: Date())
        cards = Array((due + deck.cards.filter { $0.due > Date() }).prefix(3))
    }
    func grade(_ card: WordCard, _ grade: WordCard.Grade) {
        if library.change({ try $0.grade(card.id, grade) }) {
            index += 1
            revealed = false
        }
    }
    @ViewBuilder var words: some View {
        if cards.isEmpty {
            ContentUnavailableView(
                "单词本还空着", systemImage: "character.book.closed", description: Text("通过划词翻译积累一些单词再来吧。"))
        } else if index >= cards.count {
            Label("这轮复习完成啦", systemImage: "checkmark.seal.fill").font(.title3.bold()).foregroundStyle(
                Color.lpGreen)
        } else {
            let card = cards[index]
            VStack(spacing: 12) {
                HStack {
                    Text("第 \(index+1) / \(cards.count) 个 · 到期优先").font(.caption).foregroundStyle(Color.lpMuted)
                    Spacer()
                    SpeakButton(player: library.player, english: card.term)
                }
                Spacer()
                Text(card.term).font(.title2.bold()).lineLimit(3).minimumScaleFactor(0.68)
                if revealed { Text(card.meaning).lineLimit(3).foregroundStyle(Color.lpMuted) }
                Spacer()
                if revealed {
                    HStack {
                        Button("忘了") { grade(card, .forgot) }
                        Button("模糊") { grade(card, .unsure) }
                        Button("记住了") { grade(card, .remembered) }.buttonStyle(.borderedProminent)
                    }
                } else {
                    Button("看看答案") { revealed = true }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
        }
    }
    var reading: some View {
        Group {
            if bag.toRead.isEmpty {
                ContentUnavailableView(
                    "还没有稍后阅读", systemImage: "books.vertical", description: Text("把链接拖给桌宠，在背包里勾选稍后阅读。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(bag.toRead, id: \.self) { s in
                            if let u = Backpack.web(s) {
                                HStack {
                                    Link(destination: u) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(u.host ?? "网页").font(.headline)
                                            Text(s).foregroundStyle(Color.lpMuted).lineLimit(2).font(.caption)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    Button {
                                        bag.toggleReading(u)
                                    } label: {
                                        Image(systemName: "checkmark.circle")
                                    }.help("标记为已读")
                                }.padding(.vertical, 6)
                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }
    var game: some View {
        VStack(spacing: 8) {
            HStack {
                Text("接水滴  ·  \(w.drops) 滴").font(.headline)
                Spacer()
                Text("\(w.seconds) 秒").monospacedDigit()
                Button(w.seconds == 0 ? "再来" : w.playing ? "暂停" : w.seconds == 60 ? "开始" : "继续") {
                    if w.seconds == 0 {
                        w.seconds = 60
                        w.drops = 0
                    }
                    w.playing.toggle()
                }.disabled(!w.running).buttonStyle(.borderedProminent)
            }
            Grid(horizontalSpacing: 7, verticalSpacing: 7) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        ForEach(0..<4, id: \.self) { col in
                            let i = row * 4 + col
                            let active = i == w.target && w.seconds > 0
                            Button {
                                w.tap(i)
                            } label: {
                                Image(systemName: active ? "drop.fill" : "circle.fill").font(
                                    .system(size: active ? 24 : 5)
                                )
                                .foregroundStyle(active ? Color.blue : Color.lpMuted.opacity(0.3))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(
                                    active ? Color.blue.opacity(0.12) : Color.lpPaper,
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(active ? "水滴" : "空格")
                        }
                    }
                }
            }
        }.task(id: w.playing) {
            while w.playing && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                w.tick()
            }
        }
    }
}
