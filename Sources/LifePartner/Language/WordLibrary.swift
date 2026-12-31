import AppKit
import BuddyCore
import SwiftUI

@MainActor final class WordLibrary: ObservableObject {
    let player = Pronunciation()
    let file: URL?
    private var loaded = false
    @Published private(set) var deck = WordDeck()
    var open: () -> Void = {}
    var usage: (LogMetric, Int) -> Void = { _, _ in }

    init(file: URL?) { self.file = file }

    func unload() {
        player.stop()
        if file != nil {
            loaded = false
            deck = WordDeck()
        }
    }
    func load() {
        guard !loaded else { return }
        do {
            if let file { deck = try WordDeck.load(file) }
            loaded = true
        } catch { NSApp.presentError(error) }
    }

    @discardableResult func change(_ body: (inout WordDeck) throws -> Void) -> Bool {
        load()
        guard loaded else { return false }
        do {
            var updated = deck
            try body(&updated)
            if let file { try updated.write(file) }
            let old = Dictionary(uniqueKeysWithValues: deck.cards.map { ($0.id, $0) })
            let stars = updated.cards.filter { $0.favorite && old[$0.id]?.favorite != true }.count
            let grades = updated.cards.reduce(0) { $0 + max(0, $1.reviews - (old[$1.id]?.reviews ?? 0)) }
            if stars > 0 { usage(.favorite, stars) }
            if grades > 0 { usage(.review, grades) }
            deck = updated
            return true
        } catch {
            NSApp.presentError(error)
            return false
        }
    }
}

struct SaveWordButton: View {
    @ObservedObject var library: WordLibrary
    let source: String
    let translation: String

    var body: some View {
        let saved = library.deck.find(source)?.favorite == true
        Button {
            if let card = library.deck.find(source) {
                library.change { $0.toggleStar(card.id) }
            } else {
                library.change { try $0.save(term: source, meaning: translation) }
            }
        } label: {
            Label(saved ? "已收藏" : "收藏", systemImage: saved ? "star.fill" : "star")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(nsColor: .accent))
                .frame(width: 85, height: 29)
                .background(Color(nsColor: NSColor(0xD8F3DF)), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).help(saved ? "取消星标，保留复习进度" : "已记入单词本，点此加星")
            .onAppear {
                library.load()
                if library.deck.find(source) == nil {
                    library.change { try $0.record(source, meaning: translation) }
                }
            }
    }
}

struct WordBookView: View {
    @ObservedObject var library: WordLibrary
    @ShotState private var query = ""
    @ShotState private var favorites = false
    @ShotState private var editing = false
    @ShotState private var editID: UUID?
    @ShotState private var term = ""
    @ShotState private var meaning = ""
    @ShotState private var removing = false
    @ShotState private var review: [UUID]?
    @ShotState private var index = 0
    @ShotState private var revealed = false
    @ShotState private var now = Date()
    private let green = Color(nsColor: .accent)
    private let muted = Color(nsColor: .muted)

    var body: some View {
        let due = library.deck.due(at: now).filter { !favorites || $0.favorite }
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "books.vertical.fill").font(.title2).foregroundStyle(green)
                Text("单词本").font(.system(size: 21, weight: .bold))
                Text("\(library.deck.cards.count) 张").foregroundStyle(muted)
                Spacer()
                if editing || review != nil {
                    Button("返回列表") {
                        editing = false
                        review = nil
                        now = Date()
                    }
                } else {
                    Button {
                        edit(nil)
                    } label: {
                        Label("添加", systemImage: "plus")
                    }
                    Button("复习到期词 · \(due.count)") { start(due) }
                        .buttonStyle(.borderedProminent).disabled(due.isEmpty)
                }
            }
            if editing { editForm } else if let review { cards(review) } else { list }
        }
        .padding(.horizontal, 23).padding(.top, 12).padding(.bottom, 21)
        .foregroundStyle(Color(nsColor: .ink)).tint(green).background(Color(nsColor: .paper))
        .environment(\.colorScheme, .light)
        .onAppear {
            library.load()
            now = Date()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            now = Date()
        }
        .task(id: library.deck.cards.lazy.map(\.due).filter { $0 > now }.min()) {
            guard let next = library.deck.cards.lazy.map(\.due).filter({ $0 > now }).min() else { return }
            try? await Task.sleep(for: .seconds(max(0.1, next.timeIntervalSinceNow)))
            if !Task.isCancelled { now = Date() }
        }
        .onChange(of: library.deck) { now = Date() }
    }

    private var list: some View {
        let filtered = library.deck.cards.filter {
            (!favorites || $0.favorite)
                && (query.isEmpty || $0.term.localizedCaseInsensitiveContains(query)
                    || $0.meaning.localizedCaseInsensitiveContains(query))
        }
        return VStack(spacing: 12) {
            HStack {
                Picker("范围", selection: $favorites) {
                    Text("全部").tag(false)
                    Text("已收藏").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 145)
                Image(systemName: "magnifyingglass").foregroundStyle(muted)
                TextField("搜索原文或释义", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain)
                }
            }.padding(10).background(.white, in: RoundedRectangle(cornerRadius: 11))
            if filtered.isEmpty {
                Spacer()
                Image(systemName: "bookmark").font(.system(size: 32)).foregroundStyle(green)
                Text(query.isEmpty ? "还没有词条" : "没有匹配的词").font(.headline)
                Text(query.isEmpty ? "中英翻译成功后自动记入，点星标可单独复习。" : "试试搜索另一种语言。")
                    .foregroundStyle(muted)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(filtered) { word in
                            HStack(spacing: 0) {
                                Button {
                                    library.change { $0.toggleStar(word.id) }
                                } label: {
                                    Image(systemName: word.favorite ? "star.fill" : "star")
                                        .foregroundStyle(word.favorite ? Color.orange : muted)
                                        .frame(width: 32, height: 42)
                                }.buttonStyle(.plain).help(word.favorite ? "取消收藏" : "收藏")
                                SpeakButton(
                                    player: library.player, english: Pronunciation.english(word.term, word.meaning)
                                )
                                Button {
                                    edit(word)
                                } label: {
                                    HStack(spacing: 14) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(word.term).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                            Text(word.meaning).foregroundStyle(muted).lineLimit(1)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        Text(dueLabel(word)).font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(word.due <= now ? green : muted)
                                        Image(systemName: "chevron.right").foregroundStyle(muted).font(.caption)
                                    }.padding(13).background(.white, in: RoundedRectangle(cornerRadius: 12))
                                }.buttonStyle(.plain)
                            }.padding(.leading, 9).background(.white, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                HStack {
                    Text("点词条可修改释义或删除").foregroundStyle(muted)
                    Spacer()
                    Button("复习这 \(filtered.count) 张") { start(filtered) }
                }
            }
        }
    }
    private func dueLabel(_ card: WordCard) -> String {
        if card.due <= now { return card.reviews == 0 ? "新词" : "待复习" }
        return (Calendar.current.isDate(card.due, inSameDayAs: now) ? Dates.time(card.due) : Dates.label(card.due))
            + " 复习"
    }
    private func edit(_ word: WordCard?) {
        term = word?.term ?? ""
        meaning = word?.meaning ?? ""
        editID = word?.id
        removing = false
        editing = true
    }
    private var editForm: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("原文").font(.headline)
            TextEditor(text: $term).padding(8).background(.white, in: RoundedRectangle(cornerRadius: 10))
            Text("释义").font(.headline)
            TextEditor(text: $meaning).padding(8).background(.white, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                if let editID {
                    Button(removing ? "确认删除" : "删除词条", role: .destructive) {
                        if !removing {
                            removing = true
                        } else if library.change({ $0.remove(editID) }) {
                            editing = false
                        }
                    }
                    if removing { Button("取消") { removing = false } }
                }
                Spacer()
                Button("保存") {
                    if library.change({ try $0.save(term: term, meaning: meaning, replacing: editID) }) {
                        editing = false
                        query = ""
                    }
                }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func start(_ words: [WordCard]) {
        index = 0
        revealed = false
        review = words.map(\.id)
    }

    @ViewBuilder private func cards(_ queue: [UUID]) -> some View {
        if index < queue.count, let word = library.deck.cards.first(where: { $0.id == queue[index] }) {
            ProgressView(value: Double(index), total: Double(queue.count))
            VStack(spacing: 14) {
                Text("第 \(index + 1) 张 / 共 \(queue.count) 张").foregroundStyle(muted)
                ScrollView {
                    Text(word.term).font(.system(size: 24, weight: .bold)).frame(maxWidth: .infinity)
                        .textSelection(.enabled)
                        .padding(.top, 26)
                    if revealed {
                        Divider().padding(.vertical, 16)
                        Text(word.meaning).font(.title3).foregroundStyle(green).textSelection(.enabled)
                    }
                }.multilineTextAlignment(.center)
                SpeakButton(player: library.player, english: Pronunciation.english(word.term, word.meaning)).id(
                    word.id)
                if revealed {
                    HStack(spacing: 14) {
                        forGrade("忘了", "10 分钟后", .forgot, word)
                        forGrade("模糊", "明天", .unsure, word)
                        forGrade("记住了", Dates.label(word.scheduled(.remembered, at: Date())), .remembered, word)
                    }
                } else {
                    Button("显示释义") { revealed = true }.controlSize(.large).buttonStyle(.borderedProminent)
                        .keyboardShortcut(.space, modifiers: [])
                }
            }.padding(20).background(.white, in: RoundedRectangle(cornerRadius: 18))
        } else {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 38)).foregroundStyle(green)
            Text("这轮复习完成了").font(.title2.bold())
            Text("复习了 \(index) 张，下一次时间已经排好。").foregroundStyle(muted)
            Spacer()
        }
    }
    private func forGrade(_ name: String, _ time: String, _ grade: WordCard.Grade, _ word: WordCard) -> some View {
        Button {
            if library.change({ try $0.grade(word.id, grade) }) {
                revealed = false
                index += 1
            }
        } label: {
            VStack(spacing: 4) {
                Text(name).fontWeight(.semibold)
                Text(time).font(.caption)
            }.frame(width: 110, height: 51)
                .background(
                    Color(nsColor: NSColor(grade == .forgot ? 0xFFE4D3 : grade == .unsure ? 0xFFF1BE : 0xD8F3DF)),
                    in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }
}
