import SwiftUI
import Translation

struct ShotTranslation: View {
    let library: WordLibrary
    let source: String
    @ShotState private var toChinese: Bool
    @ShotState private var present = false

    init(source: String, library: WordLibrary) {
        self.library = library
        self.source = source
        _toChinese = State(initialValue: Self.prefersChinese(source))
    }

    static func prefersChinese(_ source: String) -> Bool {
        let han = source.unicodeScalars.lazy.filter { (0x3400...0x9FFF).contains($0.value) }.count
        let latin = source.lazy.filter { $0.isASCII && $0.isLetter }.count
        return han == 0 || latin > han * 4
    }

    var body: some View {
        HStack {
            Text("原文").fontWeight(.semibold)
            if toChinese { SpeakButton(player: library.player, english: source) }
            Spacer()
            if #available(macOS 15, *) {
                Button {
                    toChinese.toggle()
                } label: {
                    Label(
                        toChinese ? "英语 → 简体中文" : "简体中文 → 英语",
                        systemImage: "arrow.left.arrow.right")
                }.buttonStyle(.plain).foregroundStyle(Color(nsColor: .accent)).help("切换翻译方向")
            }
        }
        ShotText(value: source).frame(height: 100)
        if #available(macOS 15, *) {
            // Replacing the subtree cancels both the language check and any old session.
            LocalTranslation(library: library, source: source, toChinese: toChinese).id(toChinese)
        } else if #available(macOS 14.4, *) {
            Spacer()
            Button("使用 macOS 系统翻译") { present = true }
                .translationPresentation(isPresented: $present, text: source)
            Spacer()
            ShotCopy(label: "复制原文", value: source)
        } else {
            Text("系统翻译需要 macOS 14.4 或更高版本。").frame(maxHeight: .infinity)
            ShotCopy(label: "复制原文", value: source)
        }
    }
}

@available(macOS 15, *)
private struct LocalTranslation: View {
    let library: WordLibrary
    let source: String
    let toChinese: Bool
    private var from: Locale.Language { Locale.Language(identifier: toChinese ? "en" : "zh-Hans") }
    private var to: Locale.Language { Locale.Language(identifier: toChinese ? "zh-Hans" : "en") }
    @ShotState private var configuration: TranslationSession.Configuration?
    @ShotState private var output = ""
    @ShotState private var message = "正在检查语言包…"
    @ShotState private var button: String?

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Text("译文").fontWeight(.semibold)
                if !toChinese && !output.isEmpty { SpeakButton(player: library.player, english: output) }
                Spacer()
                Text("本机翻译").foregroundStyle(Color(nsColor: .muted))
            }
            if output.isEmpty {
                VStack(spacing: 10) {
                    if button == nil { ProgressView().controlSize(.small) }
                    Text(message).multilineTextAlignment(.center)
                    if let button {
                        Button(button) { start() }
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white, in: RoundedRectangle(cornerRadius: 9))
            } else {
                ShotText(value: output)
            }
            HStack {
                ShotCopy(label: "复制原文", value: source)
                Spacer()
                if !output.isEmpty {
                    SaveWordButton(library: library, source: source, translation: output)
                    Spacer()
                    ShotCopy(label: "复制译文", value: output)
                }
            }
        }
        .task {
            let status = await LanguageAvailability().status(from: from, to: to)
            guard !Task.isCancelled else { return }
            switch status {
            case .installed: start()
            case .supported:
                message = "首次使用需要下载中英语言包，之后可离线翻译。"
                button = "下载并翻译"
            default:
                message = "系统暂不支持此语言组合。"
                button = "重试"
            }
        }
        .translationTask(configuration) { @Sendable [source] session in
            do {
                let translated = try await session.translate(source).targetText
                if translated.isEmpty { throw TranslationError.nothingToTranslate }
                await MainActor.run {
                    if !Task.isCancelled {
                        output = translated
                        library.usage(.translation, 1)
                    }
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    message = "翻译未完成，请检查语言包或重新框选文字。"
                    button = "重试"
                }
            }
        }
    }

    private func start() {
        button = nil
        message = "正在准备语言包并翻译…"
        if configuration == nil {
            configuration = TranslationSession.Configuration(source: from, target: to)
        } else {
            configuration?.invalidate()
        }
    }
}
