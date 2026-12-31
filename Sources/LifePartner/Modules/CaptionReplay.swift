import AppKit
import BuddyCore
import SwiftUI

@MainActor final class CaptionReplay: ObservableObject {
    unowned let app: AppDelegate
    var work: Workbench { app.workbench }
    @Published private(set) var tape = CaptionTape()
    @Published var status = ""
    private var skip: Task<Void, Never>?
    init(_ app: AppDelegate) { self.app = app }
    func connect() {
        app.modules.register(
            .replay,
            state: { [weak self] in
                guard let self, !tape.rows.isEmpty else { return nil }
                return "\(tape.rows.count) 句"
            }, change: { [weak self] on in if !on { self?.stop() } })
    }
    func stop() {
        skip?.cancel()
        skip = nil
        tape = CaptionTape()
        status = ""
        work.memory.changed(.caption)
    }
    func accept(
        _ source: String, _ meaning: String, stream: String, toChinese: Bool, window: UInt32? = nil,
        pid: pid_t? = nil
    ) -> UUID? {
        guard app.modules.allows(.replay), !app.deskGuard.active else { return nil }
        return tape.append(source, meaning, stream: stream, chineseTarget: toChinese, window: window, player: pid)
    }
    func translated(_ text: String, for token: UUID?) {
        guard app.modules.allows(.replay), let token else { return }
        tape.complete(token, text)
    }
    func show() {
        guard app.modules.allows(.replay), !app.deskGuard.active else { return }
        work.windows.present(
            "replay", "Life Partner · 刚才那句", 575, 578, peek: true,
            onClose: { [weak self] in self?.skip?.cancel() },
            content: {
                ReplayView(replay: self, modules: self.app.modules, library: self.app.language.library)
            })
    }
    func star(_ line: TapeLine) {
        guard app.modules.allows(.language), !line.english.isEmpty, !line.chinese.isEmpty else { return }
        let library = app.language.library
        library.load()
        if let existing = library.deck.find(line.english) {
            library.change { $0.toggleStar(existing.id) }
        } else {
            library.change { try $0.save(term: line.english, meaning: line.chinese) }
        }
    }
    func canSkip(_ line: TapeLine) -> Bool {
        guard line.window != nil, let pid = line.player, let app = NSRunningApplication(processIdentifier: pid)
        else { return false }
        return RemoteDeck.showing(app.bundleIdentifier) == .movie && !app.isTerminated
    }
    func rewind(_ line: TapeLine) {
        guard work.root != nil, canSkip(line), let pid = line.player, let window = line.window,
            let target = NSRunningApplication(processIdentifier: pid),
            !app.deskGuard.active, app.modules.allows(.replay)
        else { return }
        skip?.cancel()
        skip = Task { [weak self] in
            guard let self else { return }
            if target != NSWorkspace.shared.frontmostApplication { target.activate() }
            try? await Task.sleep(for: .milliseconds(230))
            guard !Task.isCancelled, !app.deskGuard.active,
                let list = CGWindowListCopyWindowInfo(
                    [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
                let top = list.first(where: {
                    ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && $0[kCGWindowLayer as String] as? Int == 0
                }),
                top[kCGWindowNumber as String] as? CGWindowID == window,
                target == NSWorkspace.shared.frontmostApplication
            else {
                status = "请先把原来的播放画面放到前台。"
                return
            }
            if target.bundleIdentifier == "com.colliderli.iina" {
                guard let focus = TargetInput.focused(target), !TargetInput.protected(focus),
                    let role = TargetInput.attribute(focus, kAXRoleAttribute) as? String,
                    ![kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
                else {
                    status = "请检查辅助功能权限及播放器焦点。"
                    return
                }
            }
            status = PlayerSkip.tenSeconds(target, forward: false) ? "已向播放器发送后退指令。" : "未能后退，请检查播放器授权与按键设置。"
        }
    }
}

private struct ReplayView: View {
    @ObservedObject var replay: CaptionReplay
    @ObservedObject var modules: ModuleManager
    @ObservedObject var library: WordLibrary
    @ShotState private var query = ""
    @ShotState private var term = ""
    @ShotState private var clearing = false
    private var matches: [TapeLine] {
        replay.tape.rows.filter { query.isEmpty || $0.pair.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle("刚才那句", "text.bubble", "最近 \(replay.tape.rows.count) / 30 句 · 仅本次运行。点英文单词查词。")
                Spacer()
                Button("清空") { clearing = true }.disabled(replay.tape.rows.isEmpty)
            }
            HStack {
                TextField("查找原文或译文", text: $query)
                Button("复制列表") {
                    copyText(matches.reversed().map(\.pair).joined(separator: "\n\n"), to: replay.work.board)
                }.disabled(matches.isEmpty)
            }
            if matches.isEmpty {
                ContentUnavailableView {
                    Label(query.isEmpty ? "等待字幕" : "没有匹配的句子", systemImage: "captions.bubble")
                } description: {
                    Text("开始双语字幕后，这里会出现最近识别的句子。")
                } actions: {
                    Button("框选字幕区域") { replay.app.toolbox.run("subtitle") }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) { ForEach(matches) { row($0) } }
                }
            }
            Text(replay.status.isEmpty ? "只保存文字，不录音。支持的播放器可从当前进度后退约 10 秒。" : replay.status).font(.caption)
                .foregroundStyle(Color.lpMuted)
        }.padding(17)
            .popover(
                isPresented: Binding(
                    get: { !term.isEmpty && modules.allows(.language) }, set: { if !$0 { term = "" } })
            ) {
                CaptionWord(library: library, value: term).id(term)
            }.alert("清空本次字幕？", isPresented: $clearing) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) { replay.stop() }
            } message: {
                Text("单词本里已保存的内容会保留。")
            }
            .onAppear { if modules.allows(.language) { library.load() } }
    }
    private func row(_ line: TapeLine) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Text(line.time, style: .time).monospacedDigit().font(.caption).foregroundStyle(Color.lpMuted)
                if replay.canSkip(line) { Button("后退 10 秒") { replay.rewind(line) } }
                Spacer()
                if modules.allows(.language), !line.english.isEmpty {
                    SpeakButton(player: library.player, english: line.english)
                    if !line.chinese.isEmpty {
                        let saved = library.deck.find(line.english)?.favorite == true
                        Button {
                            replay.star(line)
                        } label: {
                            Image(systemName: saved ? "star.fill" : "star").foregroundStyle(Color.lpGreen)
                        }.buttonStyle(.borderless).help(saved ? "取消收藏" : "收藏整句到单词本")
                    }
                }
                KeepButton(modules: modules, source: .caption, value: line.pair)
                Button("复制") { copyText(line.pair, to: replay.work.board) }.controlSize(.small)
            }
            if !line.english.isEmpty {
                Text(modules.allows(.language) ? CaptionView.linked(line.english) : AttributedString(line.english))
                    .font(.system(size: 15, weight: .medium)).tint(Color.lpGreen)
                    .environment(
                        \.openURL,
                        OpenURLAction { url in
                            guard modules.allows(.language), url.scheme == "caption-word",
                                let t = url.pathComponents.last, t != "/"
                            else { return .discarded }
                            term = t
                            return .handled
                        })
            }
            if !line.chinese.isEmpty { Text(line.chinese).foregroundStyle(Color.lpMuted).textSelection(.enabled) }
        }.frame(maxWidth: .infinity, alignment: .leading).sheetCard()
    }
}
