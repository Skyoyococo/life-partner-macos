import BuddyCore
import SwiftUI

/// Read one section of the same guide shipped with both builds, only on demand.
/// No web view, network access, image loading or background index.
struct UsageTip: View {
    @Environment(\.dismiss) private var dismiss
    let module: PartnerModule
    let instructions: AttributedString

    init(_ module: PartnerModule) {
        self.module = module
        let text = Self.section(module) ?? module.detail
        instructions =
            (try? AttributedString(
                markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )) ?? AttributedString(text)
    }

    static func section(_ module: PartnerModule) -> String? {
        var url = Bundle.main.url(forResource: "Tools-4.1", withExtension: "md")
        #if DEBUG
            if url == nil {
                url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("Docs/Tools-4.1.md")
            }
        #endif
        guard let url, let guide = try? String(contentsOf: url, encoding: .utf8),
            let header = guide.range(of: "\n## " + module.title + "\n")
        else { return nil }
        var result = [String]()
        for line in guide[header.upperBound...].components(separatedBy: "\n") {
            if line.hasPrefix("## ") || line.hasPrefix("回到[") { break }
            if line.hasPrefix("<") || line.hasPrefix("![") { continue }
            if line.hasPrefix("|") {
                let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.count == 2 && cells[0] != "---" && cells[0] != "装扮" {
                    result.append("**" + cells[0] + "**　" + cells[1])
                }
                continue
            }
            if line.isEmpty && result.last == "" { continue }
            result.append(
                line.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression))
        }
        return result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "book").foregroundStyle(Color.lpGreen)
                Text(module.title).font(.title2.bold())
                Spacer()
                Button("知道了") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Divider()
            ScrollView {
                Text(instructions).lineSpacing(5).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 10)
            }.frame(maxHeight: 340).fixedSize(horizontal: false, vertical: true)
        }.frame(width: 450).padding(20)
    }
}
