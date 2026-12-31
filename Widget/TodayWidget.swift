import SwiftUI
import WidgetKit

// The sandbox permits reading only the two published files, never the ledger.
func readWidgetData<T: Decodable>(_ name: String, as type: T.Type) -> T? {
    guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
    let file = URL(fileURLWithPath: String(cString: home)).appendingPathComponent(
        "Library/Application Support/WKbuddy"
    ).appendingPathComponent(name)
    guard let data = try? Data(contentsOf: file) else { return nil }
    return try? JSONDecoder().decode(type, from: data)
}

struct TodayEntry: TimelineEntry {
    let date: Date
    let summary: TodaySnapshot?
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        let date = Date()
        return TodayEntry(
            date: date, summary: TodaySnapshot(date: date, water: 5, pee: 3, poop: 1, smoking: 0, expense: 3280))
    }

    static func read(_ now: Date) -> TodaySnapshot? {
        readWidgetData(TodaySnapshot.filename, as: TodaySnapshot.self)?.forDate(now)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        let now = Date()
        completion(context.isPreview ? placeholder(in: context) : TodayEntry(date: now, summary: Self.read(now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date()
        let summary = Self.read(now)
        let midnight = Calendar.current.dateInterval(of: .day, for: now)!.end
        let timeline = [
            TodayEntry(date: now, summary: summary),
            TodayEntry(date: midnight, summary: summary?.forDate(midnight)),
        ]
        completion(Timeline(entries: timeline, policy: .after(midnight)))
    }
}

struct DailyView: View {
    let entry: TodayEntry
    let small: Bool
    @Environment(\.colorScheme) private var scheme
    static let quick = URL(string: "lifepartner://quick")!
    static let stats = URL(string: "lifepartner://stats")!
    var date: String {
        let d = Calendar.current.dateComponents([.weekday, .month, .day], from: entry.date)
        let weekday = ["日", "一", "二", "三", "四", "五", "六"][d.weekday! - 1]
        return "周\(weekday)  \(d.month!)/\(d.day!)"
    }
    var expense: String {
        guard let cents = entry.summary?.expense else { return "—" }
        return String(format: "¥%lld.%02d", Int64(cents / 100), cents % 100)
    }
    func art(_ name: String, _ side: CGFloat) -> some View {
        let url = Bundle.main.url(forResource: name, withExtension: "png")
        let image = url.flatMap { NSImage(contentsOf: $0) } ?? NSImage(size: NSSize(width: side, height: side))
        return Image(nsImage: image).resizable().scaledToFit().frame(width: side, height: side)
    }

    func tile(_ name: String, _ label: String, _ count: Int?, _ color: Color) -> some View {
        let number = count.map(String.init) ?? "–"
        return Group {
            if small {
                HStack(spacing: 2) {
                    art(name, 26)
                    Text(number).font(.system(size: 16, weight: .bold, design: .rounded))
                }
            } else {
                VStack(spacing: 1) {
                    art(name, 46)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(label).font(.system(size: 12, weight: .medium))
                        Text(number).font(.system(size: 17, weight: .bold, design: .rounded))
                    }
                }
            }
        }
        .padding(.horizontal, 3).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            color.opacity(scheme == .dark ? 0.27 : 0.45), in: RoundedRectangle(cornerRadius: small ? 10 : 14)
        )
        .accessibilityElement(children: .ignore).accessibilityLabel(label + " " + number)
        .privacySensitive()
    }

    var total: some View {
        HStack(spacing: 4) {
            art("expense", small ? 22 : 24)
            if small { Text("支出").font(.system(size: 11)).foregroundStyle(.secondary) }
            Text(expense).font(.system(size: 14, weight: .bold, design: .rounded)).privacySensitive()
        }
    }

    var body: some View {
        let s = entry.summary
        VStack(spacing: small ? 5 : 8) {
            HStack(spacing: 4) {
                art("qing", small ? 24 : 29)
                Text(date).font(.system(size: small ? 13 : 15, weight: .bold, design: .rounded))
                Spacer(minLength: 1)
                if !small {
                    #if WIDGET_CHECK
                        total
                    #else
                        Link(destination: Self.stats) { total }
                    #endif
                    Spacer(minLength: 2)
                }
                if small {
                    Image(systemName: "plus.circle.fill").font(.system(size: 17)).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 3) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                        Text("快记").font(.system(size: 12, weight: .semibold))
                    }.padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.green.opacity(0.18), in: Capsule())
                }
            }
            if s == nil {
                Spacer()
                Text("点此打开 Life Partner").font(.caption)
                Spacer()
            } else {
                Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                    GridRow {
                        tile("water", "喝水", s?.water, .cyan.opacity(0.55))
                        tile("pee", "尿尿", s?.pee, .yellow.opacity(0.64))
                        if !small {
                            tile("poop", "拉屎", s?.poop, .orange.opacity(0.54))
                            tile("smoking", "吸烟", s?.smoking, .purple.opacity(0.44))
                        }
                    }
                    if small {
                        GridRow {
                            tile("poop", "拉屎", s?.poop, .orange.opacity(0.54))
                            tile("smoking", "吸烟", s?.smoking, .purple.opacity(0.44))
                        }
                    }
                }
                if small { total }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.63)
        .padding(small ? 10 : 13)
        .widgetURL(Self.quick)
    }
}

#if WIDGET_CHECK
    @main struct CheckWidget {
        @MainActor static func main() throws {
            if CommandLine.arguments.count == 1 {
                guard TodayProvider.read(Date()) != nil, let tools = ToolboxProvider.read(), !tools.items.isEmpty
                else { exit(1) }
                print("Read today's summary and toolbox")
                return
            }
            let now = Date()
            let sample = TodaySnapshot(date: now, water: 5, pee: 3, poop: 1, smoking: 2, expense: 3280)
            func render<V: View>(_ view: V, _ small: Bool, _ name: String) throws {
                let renderer = ImageRenderer(
                    content: view.frame(width: small ? 158 : 338, height: 158)
                        .background(Color(white: 0.98)).cornerRadius(21))
                renderer.scale = 2
                let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
                try bitmap.representation(using: .png, properties: [:])!.write(
                    to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name))
            }
            for small in [true, false] {
                let entry = TodayEntry(date: now, summary: sample)
                let size = small ? "small.png" : "medium.png"
                try render(DailyView(entry: entry, small: small), small, size)
                try render(
                    ToolboxWidgetView(snapshot: ToolboxProvider.sample, small: small), small, "tools-" + size)
            }
        }
    }
#else
    @main struct LifeWidgets: WidgetBundle {
        var body: some Widget {
            TodayWidget()
            ToolboxWidget()
        }
    }

    struct TodayWidget: Widget {
        var body: some WidgetConfiguration {
            StaticConfiguration(kind: TodaySnapshot.widgetKind, provider: TodayProvider()) { entry in
                TodayContent(entry: entry)
            }
            .configurationDisplayName("今日记录")
            .description("查看今天的记录，点击打开快捷面板。")
            .supportedFamilies([.systemSmall, .systemMedium])
            .contentMarginsDisabled()
        }
    }

    struct TodayContent: View {
        let entry: TodayEntry
        @Environment(\.widgetFamily) private var family
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            DailyView(entry: entry, small: family == .systemSmall)
                .containerBackground(for: .widget) { Color(white: scheme == .dark ? 0.13 : 0.98) }
        }
    }
#endif
