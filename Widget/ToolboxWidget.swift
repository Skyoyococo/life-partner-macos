import SwiftUI
import WidgetKit

struct ToolboxEntry: TimelineEntry {
    let date: Date
    let snapshot: ToolboxSnapshot?
}

struct ToolboxProvider: TimelineProvider {
    static let sample = ToolboxSnapshot(items: [
        .init(id: "clipboard", title: "剪贴板", symbol: "list.clipboard", shortcut: "⌘B"),
        .init(id: "summon", title: "召唤桌宠", symbol: "pawprint.fill", shortcut: "⌃⌥P"),
        .init(id: "guard", title: "离席守护", symbol: "shield.lefthalf.filled", shortcut: "⌃⌥L"),
        .init(id: "translate", title: "划词翻译", symbol: "character.bubble", shortcut: "⌃⌥D"),
        .init(id: "pasteNext", title: "粘贴下一条", symbol: "text.insert", shortcut: "⌃⌥V"),
        .init(id: "area", title: "区域截图", symbol: "crop", shortcut: "⌃⌥S"),
        .init(id: "window", title: "窗口截图", symbol: "macwindow", shortcut: "未设置"),
        .init(id: "full", title: "全屏截图", symbol: "display", shortcut: "未设置"),
        .init(id: "delay", title: "延时截图", symbol: "timer", shortcut: "未设置"),
        .init(id: "paste", title: "剪贴板贴图", symbol: "doc.on.clipboard", shortcut: "未设置"),
        .init(id: "open", title: "打开图片", symbol: "photo", shortcut: "未设置"),
    ])
    static func read() -> ToolboxSnapshot? {
        readWidgetData(ToolboxSnapshot.filename, as: ToolboxSnapshot.self)
    }
    func placeholder(in context: Context) -> ToolboxEntry {
        ToolboxEntry(date: Date(), snapshot: Self.sample)
    }
    func getSnapshot(in context: Context, completion: @escaping (ToolboxEntry) -> Void) {
        completion(ToolboxEntry(date: Date(), snapshot: Self.read() ?? (context.isPreview ? Self.sample : nil)))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ToolboxEntry>) -> Void) {
        let entry = ToolboxEntry(date: Date(), snapshot: Self.read())
        // The app requests reloads when the catalog or shortcuts change.
        completion(Timeline(entries: [entry], policy: .never))
    }
}

struct ToolboxWidgetView: View {
    let snapshot: ToolboxSnapshot?
    let small: Bool
    @Environment(\.colorScheme) private var scheme

    func row(_ index: Int, _ item: ToolboxSnapshot.Item) -> some View {
        let colors: [Color] = [.blue, .purple, .green, .orange, .red, .teal]
        let accent = colors[index % colors.count]
        let side: CGFloat = small ? 16 : 27
        return HStack(spacing: small ? 4 : 5) {
            Image(systemName: item.symbol)
                .font(.system(size: small ? 10 : 13, weight: .semibold))
                .frame(width: side, height: side)
                .foregroundStyle(accent)
                .background(accent.opacity(small ? 0 : 0.14), in: RoundedRectangle(cornerRadius: 8))
            Text(item.title).font(.system(size: small ? 11 : 12, weight: .medium))
            Spacer(minLength: 1)
            Text(item.shortcut)
                .font(.system(size: small ? 10 : 11, weight: .medium))
                .foregroundStyle(item.shortcut == "未设置" ? Color.secondary : accent)
        }
        .padding(.horizontal, small ? 0 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            Color.primary.opacity(small ? 0 : (scheme == .dark ? 0.08 : 0.04)),
            in: RoundedRectangle(cornerRadius: 11)
        )
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        VStack(spacing: small ? 3 : 5) {
            HStack(spacing: 5) {
                Image(systemName: "wrench.and.screwdriver.fill").foregroundStyle(.teal).font(.system(size: 12))
                Text("工具箱").font(.system(size: small ? 13 : 14, weight: .bold))
                Spacer()
                if !small { Text("全部工具").font(.system(size: 11)).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(
                    .secondary)
            }.padding(.horizontal, 3)
            if let items = snapshot?.items, !items.isEmpty {
                let columns = small ? 1 : 2
                let count = min(6, items.count)
                ForEach(0..<((count + columns - 1) / columns), id: \.self) { i in
                    HStack(spacing: 6) {
                        ForEach(0..<columns, id: \.self) { j in
                            let index = i * columns + j
                            if index < count {
                                row(index, items[index])
                            } else {
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
            } else {
                Spacer()
                Text("点此打开工具箱").font(.caption)
                Spacer()
            }
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .padding(.horizontal, 10).padding(.vertical, small ? 10 : 9)
        .widgetURL(URL(string: "lifepartner://tools"))
    }
}

#if !WIDGET_CHECK
    struct ToolboxWidget: Widget {
        var body: some WidgetConfiguration {
            StaticConfiguration(kind: ToolboxSnapshot.widgetKind, provider: ToolboxProvider()) { entry in
                ToolboxContent(entry: entry)
            }
            .configurationDisplayName("工具箱")
            .description("速查工具和快捷键，点按打开工具箱。")
            .supportedFamilies([.systemSmall, .systemMedium])
            .contentMarginsDisabled()
        }
    }
    struct ToolboxContent: View {
        let entry: ToolboxEntry
        @Environment(\.widgetFamily) private var family
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            ToolboxWidgetView(snapshot: entry.snapshot, small: family == .systemSmall)
                .containerBackground(for: .widget) { Color(white: scheme == .dark ? 0.13 : 0.98) }
        }
    }
#endif
