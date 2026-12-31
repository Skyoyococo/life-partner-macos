import SwiftUI
import Translation

struct CaptionView: View {
    @ObservedObject var session: SubtitleSession
    @ShotState private var showOptions = false
    private var foreground: Color { session.options.night ? .white : .lpInk }
    private var accent: Color { session.options.night ? Color(nsColor: NSColor(0xA3EFCA)) : .lpGreen }
    private var subtitle: String { session.line }
    private var en: String { session.toChinese ? session.line : session.translated }
    private var library: WordLibrary { session.work.app.language.library }
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 11) {
                Circle().fill(session.paused ? .orange : accent).frame(width: 6, height: 6)
                Text(session.message).lineLimit(1).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 6)
                Button {
                    if session.paused { session.resume() } else { session.pause() }
                } label: {
                    Image(systemName: session.paused ? "play.fill" : "pause.fill")
                }.help("暂停或继续识别")
                Button {
                    copyText([session.line, session.translated].joined(separator: "\n"), to: session.work.board)
                } label: {
                    Image(systemName: "doc.on.doc")
                }.help("复制双语字幕").disabled(subtitle.isEmpty)
                CaptionHistoryButton(session: session, modules: session.work.app.modules)
                Button {
                    session.options.fixed.toggle()
                } label: {
                    Image(systemName: session.options.fixed ? "pin.fill" : "pin")
                }.help("切换置顶")
                Button {
                    session.through()
                } label: {
                    Image(systemName: "cursorarrow.rays")
                }.help("点击穿透 · 可从菜单栏眼睛恢复")
                Button {
                    showOptions.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }.help("字幕设置").popover(isPresented: $showOptions) { settings }
            }.padding(.leading, 64).foregroundStyle(foreground.opacity(0.8)).buttonStyle(.plain)
            Spacer(minLength: 0)
            if subtitle.isEmpty {
                Text("请让字幕出现在选区内").foregroundStyle(foreground.opacity(0.72))
            } else {
                caption(subtitle, english: session.toChinese, primary: true)
                if !session.translated.isEmpty {
                    caption(session.translated, english: !session.toChinese, primary: false)
                } else if #available(macOS 15, *) {
                    let key = session.cacheKey
                    CaptionTranslation(value: subtitle, toChinese: session.toChinese, ink: accent) { value in
                        session.received(value, for: key)
                    }.id(key)
                } else {
                    Text("自动翻译需要 macOS 15 或更高版本").foregroundStyle(accent)
                }
            }
            Spacer(minLength: 1)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 15).padding(.top, 9).padding(
            .bottom, 11
        )
        .background(
            session.options.night ? Color(nsColor: NSColor(0x172824)) : Color.lpPaper,
            in: RoundedRectangle(cornerRadius: 12)
        )
        .ignoresSafeArea()
        .popover(isPresented: Binding(get: { !session.word.isEmpty }, set: { if !$0 { session.word = "" } })) {
            CaptionWord(library: library, value: session.word).id(session.word)
        }
    }
    private func caption(_ value: String, english: Bool, primary: Bool) -> some View {
        let ink = primary ? foreground : accent
        return Text(english ? Self.linked(value) : AttributedString(value))
            .font(.system(size: session.options.font + (primary ? 0 : 1), weight: primary ? .medium : .semibold))
            .foregroundStyle(ink).tint(ink).multilineTextAlignment(.center)
            .lineLimit(3).minimumScaleFactor(0.65)
            .environment(
                \.openURL,
                OpenURLAction { url in
                    guard url.scheme == "caption-word", let term = url.pathComponents.last, term != "/" else {
                        return .discarded
                    }
                    guard session.work.app.modules.allows(.language) else { return .discarded }
                    session.word = term
                    return .handled
                })
    }
    static func linked(_ text: String) -> AttributedString {
        var s = AttributedString()
        var start = text.startIndex
        for match in text.matches(of: /[A-Za-z]+(?:['’-][A-Za-z]+)*/) {
            let r = match.range
            s += AttributedString(text[start..<r.lowerBound])
            var part = AttributedString(text[r])
            part.link = URL(string: "caption-word://lookup/")?.appendingPathComponent(String(text[r]))
            s += part
            start = r.upperBound
        }
        s += AttributedString(text[start...])
        return s
    }
    private var settings: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("字幕显示").font(.headline)
            Picker("翻译方向", selection: $session.options.direction) {
                Text("自动").tag(0)
                Text("英 → 中").tag(1)
                Text("中 → 英").tag(2)
            }.pickerStyle(.segmented).onChange(of: session.options.direction) {
                session.use(session.line, force: true)
            }
            Slider(value: $session.options.font, in: 13...34, step: 1) {
                Text("字号   \(Int(session.options.font))")
            }
            Slider(value: $session.options.opacity, in: 0.3...1, step: 0.05) { Text("透明度") }
            Picker("刷新", selection: $session.options.interval) {
                Text("0.4 秒").tag(0.4)
                Text("0.8 秒").tag(0.8)
                Text("1.5 秒").tag(1.5)
                Text("3 秒").tag(3.0)
            }
            Toggle("深色背景", isOn: $session.options.night)
            Text("只读框选区域，无需音频。点英文单词可查词，整句字幕不会写入单词本。").font(.caption).foregroundStyle(Color.lpMuted).fixedSize(
                horizontal: false, vertical: true)
        }.frame(width: 260).padding(15).foregroundStyle(Color.lpInk).background(Color.lpPaper)
    }
}

private struct CaptionHistoryButton: View {
    let session: SubtitleSession
    @ObservedObject var modules: ModuleManager
    var body: some View {
        if modules.allows(.replay) {
            Button {
                session.work.replay.show()
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }.help("刚才那句 · 最近 30 句")
        }
    }
}
struct CaptionWord: View {
    @ObservedObject var library: WordLibrary
    let value: String
    @ShotState var meaning = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(value).font(.headline)
                Spacer()
                SpeakButton(player: library.player, english: value)
            }
            if !meaning.isEmpty {
                Text(meaning).textSelection(.enabled)
                SaveWordButton(library: library, source: value, translation: meaning)
            } else if #available(macOS 15, *) {
                CaptionTranslation(value: value, toChinese: true, ink: .lpGreen) { result in
                    meaning = result
                    library.usage(.translation, 1)
                }
            } else {
                Button("打开划词翻译") { library.open() }
            }
        }.frame(width: 236).padding(15).foregroundStyle(Color.lpInk).background(Color.lpPaper)
    }
}

@available(macOS 15, *)
private struct CaptionTranslation: View {
    let value: String
    let toChinese: Bool
    let ink: Color
    let result: @MainActor (String) -> Void
    @ShotState private var config: TranslationSession.Configuration?
    @ShotState private var state = "正在本机翻译…"
    @ShotState private var retry: String?
    private var from: Locale.Language { Locale.Language(identifier: toChinese ? "en" : "zh-Hans") }
    private var to: Locale.Language { Locale.Language(identifier: toChinese ? "zh-Hans" : "en") }
    func start() {
        retry = nil
        state = "正在本机翻译…"
        if config == nil { config = .init(source: from, target: to) } else { config?.invalidate() }
    }
    var body: some View {
        HStack {
            Text(state)
            if let retry { Button(retry) { start() } }
        }.foregroundStyle(ink).font(.callout)
            .task {
                let status = await LanguageAvailability().status(from: from, to: to)
                guard !Task.isCancelled else { return }
                switch status {
                case .installed: start()
                case .supported:
                    state = "需要中英语言包"
                    retry = "下载并翻译"
                default: state = "系统暂不支持此语言对"
                }
            }.translationTask(config) { @Sendable [value] session in
                do {
                    let s = try await session.translate(value).targetText
                    if s.isEmpty { throw TranslationError.nothingToTranslate }
                    await MainActor.run { if !Task.isCancelled { result(s) } }
                } catch {
                    await MainActor.run {
                        if !Task.isCancelled {
                            state = "翻译未完成"
                            retry = "重试"
                        }
                    }
                }
            }
    }
}
