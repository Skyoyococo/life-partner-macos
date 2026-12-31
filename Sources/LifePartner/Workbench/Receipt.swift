import BuddyCore
import SwiftUI

struct TicketRow: Identifiable {
    let id: String
    let label: String
    let value: String
    let symbol: String
    static let kinds = ["drop", "humidity", "toilet", "creditcard", "smoke"]
    static let metrics = ["character.bubble", "star", "books.vertical", "camera", "eye", "hourglass", "pawprint"]
    static let personal = Set(Kind.allCases.map { "kind.\($0.rawValue)" })
}
struct ReportData {
    let title: String
    let date: String
    let rows: [TicketRow]
    let greeting: String
    let since: String?
    init(period: ReportRange, anchor: Date, ledger: Ledger, log: ActivityLog, pay: PaySettings? = nil) throws {
        let cal = Calendar.current
        let range = period.interval(anchor)
        let start = range.start
        let end = min(cal.startOfDay(for: Date()), cal.startOfDay(for: range.end.addingTimeInterval(-1)))
        let length = (cal.dateComponents([.day], from: start, to: end).day ?? 0) + 1
        let days = try ledger.days(ending: end, count: length)
        date =
            period == .day
            ? ActivityLog.dayKey(start) + " · " + Dates.weekday(start)
            : ActivityLog.dayKey(start) + " 至 " + ActivityLog.dayKey(end)
        title = period == .day ? "打工小票" : period == .week ? "一周小结" : "月度小结"
        greeting =
            period == .day ? Dates.greeting(start) + "，辛苦啦" : period == .week ? "把这周的努力，好好收起来" : "这个月的每一天都算数"
        var values = Kind.allCases.map { kind -> TicketRow in
            let n = days.reduce(0) { $0 + $1[kind] }
            return TicketRow(
                id: "kind.\(kind.rawValue)", label: kind.name,
                value: kind == .expense ? "¥" + Money.format(n) : "\(n) " + kind.unit,
                symbol: TicketRow.kinds[kind.rawValue])
        }
        let dates = days.map(\.date)
        for (i, m) in LogMetric.allCases.enumerated() {
            let sum = log.total(m, days: dates)
            values.append(
                TicketRow(
                    id: m.rawValue, label: m.title, value: range.end <= log.since ? "—" : m.display(sum),
                    symbol: TicketRow.metrics[i]))
        }
        if let pay, pay.plan.invalid == nil {
            let summary = PaySummary(days, plan: pay.plan)
            values += [
                TicketRow(
                    id: "pay.time", label: "预估工时", value: PaySummary.duration(summary.minutes), symbol: "clock"),
                TicketRow(
                    id: "pay.gross", label: "预估收入", value: PaySummary.money(summary.gross), symbol: "banknote"),
                TicketRow(
                    id: "pay.left", label: pay.plan.subtractSmoke ? "预估结余（扣烟费）" : "预估结余",
                    value: PaySummary.money(summary.left), symbol: "wallet.pass"),
            ]
            if let goal = pay.goals.first(where: { $0.remaining > 0 }) {
                values.append(
                    TicketRow(
                        id: "pay.goal", label: "当前心愿 · " + String(goal.title.prefix(8)),
                        value: String(format: "%.1f%%", goal.fraction * 100), symbol: "gift"))
            }
        }
        rows = values
        since = start < cal.startOfDay(for: log.since) ? "工具数据始于 " + ActivityLog.dayKey(log.since) : nil
    }
}

struct Ticket: View {
    let data: ReportData
    let hidden: Set<String>
    private var perforation: some View {
        Rectangle().frame(height: 1).foregroundStyle(.clear).overlay {
            GeometryReader { g in
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: g.size.width, y: 0))
                }.stroke(Color.lpMuted.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }.padding(.vertical, 5)
    }
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "leaf.fill")
                Text("LIFE PARTNER").font(.system(size: 12, weight: .bold, design: .monospaced)).tracking(1.5)
            }.foregroundStyle(Color.lpGreen)
            Text(data.title).font(.system(size: 23, weight: .bold, design: .rounded))
            Text(data.date).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(
                Color.lpMuted)
            perforation
            ForEach(data.rows.filter { !hidden.contains($0.id) }) { row in
                HStack(spacing: 8) {
                    Image(systemName: row.symbol).font(.system(size: 12)).frame(width: 16).foregroundStyle(
                        Color.lpGreen)
                    Text(row.label)
                    Spacer()
                    Text(row.value).fontWeight(.semibold).monospacedDigit()
                }.font(.system(size: 13))
            }
            perforation
            Text(data.greeting).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.lpGreen)
            if let since = data.since,
                data.rows.contains(where: { !TicketRow.personal.contains($0.id) && !hidden.contains($0.id) })
            {
                Text(since).font(.caption).foregroundStyle(Color.lpMuted)
            }
            HStack(spacing: 2) {
                ForEach(0..<46, id: \.self) { i in
                    let widths: [CGFloat] = [2, 1, 4, 2, 3, 1, 2, 5, 1, 2, 2, 1, 4]
                    Rectangle().frame(width: widths[i % widths.count], height: 20)
                }
            }.padding(.top, 4)
        }.padding(.horizontal, 23).padding(.vertical, 17).frame(width: 307)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(Color.lpInk)
            .padding(12).background(Color.lpMint)
    }
    @MainActor func render() -> CGImage? {
        let renderer = ImageRenderer(content: self.environment(\.colorScheme, .light))
        renderer.scale = 3
        return renderer.cgImage
    }
}

struct ReceiptView: View {
    let ledger: Ledger
    @ObservedObject var activity: Activity
    @ObservedObject var earnings: Earnings
    @ObservedObject var modules: ModuleManager
    @ShotState private var includePay = false
    let board: NSPasteboard
    @ShotState private var anchor = Date()
    @ShotState private var range: ReportRange = .day
    @ShotState private var data: ReportData?
    @ShotState private var message: String?
    @ShotState private var copied = false
    private func refresh() {
        copied = false
        do {
            data = try ReportData(
                period: range, anchor: anchor, ledger: ledger, log: activity.snapshot(),
                pay: includePay && modules.allows(.earnings) ? earnings.load() : nil)
            message = nil
        } catch {
            message = error.localizedDescription
            data = nil
        }
    }
    private var time: Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: Date()).addingTimeInterval(
                    Double(max(0, activity.scheduled) * 60))
            },
            set: {
                let p = Dates.parts($0)
                activity.scheduled = (p.hour ?? 0) * 60 + (p.minute ?? 0)
            })
    }
    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 12) {
                Picker("周期", selection: $range) {
                    ForEach(ReportRange.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
                }.labelsHidden().pickerStyle(.segmented)
                HStack {
                    Button {
                        move(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    DatePicker("", selection: $anchor, in: ...Date(), displayedComponents: .date).labelsHidden()
                    Button {
                        move(1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }.disabled(range.interval(anchor).contains(Date()))
                    Button("今天") {
                        anchor = Date()
                        range = .day
                    }
                }
                if let data {
                    let ticket = Ticket(data: data, hidden: activity.hidden)
                    ScrollView { ticket }.scrollIndicators(.hidden)
                    HStack {
                        Button(copied ? "已复制" : "复制小票") {
                            if let image = ticket.render() {
                                ImageIOKit.copy(image, board: board)
                                copied = true
                            }
                        }
                        Button("保存图片") {
                            if let image = ticket.render(), let bytes = ImageIOKit.png(image) {
                                ImageIOKit.save(
                                    bytes, name: data.title + " " + ActivityLog.dayKey(anchor) + ".png")
                            }
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }.frame(width: 342)
            VStack(alignment: .leading, spacing: 12) {
                DeskTitle("小票设置", "receipt")
                if modules.allows(.earnings) {
                    Toggle("本次显示结算", isOn: $includePay)
                    Button("设置薪资与心愿…") { earnings.show() }
                    if includePay && data?.rows.contains(where: { $0.id == "pay.gross" }) != true {
                        Text("请先设置薪资与工时。").font(.caption).foregroundStyle(Color.lpMuted)
                    }
                }
                Button(activity.hidden.isSuperset(of: TicketRow.personal) ? "显示生活记录" : "隐藏生活记录") {
                    if activity.hidden.isSuperset(of: TicketRow.personal) {
                        activity.hidden.subtract(TicketRow.personal)
                    } else {
                        activity.hidden.formUnion(TicketRow.personal)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        if let data {
                            ForEach(data.rows) { row in
                                Toggle(
                                    row.label,
                                    isOn: Binding(
                                        get: { !activity.hidden.contains(row.id) },
                                        set: { shown in
                                            if shown {
                                                activity.hidden.remove(row.id)
                                            } else {
                                                activity.hidden.insert(row.id)
                                            }
                                        }))
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                Toggle(
                    "下班时自动展示",
                    isOn: Binding(get: { activity.scheduled >= 0 }, set: { activity.scheduled = $0 ? 1080 : -1 }))
                if activity.scheduled >= 0 {
                    DatePicker("每天", selection: time, displayedComponents: .hourAndMinute)
                }
                if let error = message ?? activity.error { Text(error).foregroundStyle(.red).font(.caption) }
                Text("只导出勾选的项目。陪伴按桌宠开启且屏幕唤醒的时长计算。").font(.caption).foregroundStyle(Color.lpMuted).fixedSize(
                    horizontal: false, vertical: true)
                Button("刷新", action: refresh)
            }.sheetCard(14)
        }.padding(16).onAppear(perform: refresh).onChange(of: anchor) { refresh() }.onChange(of: range) {
            refresh()
        }.onChange(of: activity.hidden) { copied = false }
            .onChange(of: includePay) { refresh() }
            .onChange(of: earnings.revision) {
                if !modules.allows(.earnings) { includePay = false }
                refresh()
            }
    }
    private func move(_ n: Int) {
        anchor = min(Date(), Calendar.current.date(byAdding: range.component, value: n, to: anchor) ?? anchor)
    }
}

extension Workbench {
    func receipt(automatic: Bool = false) {
        if windows["receipt"] != nil {
            if !automatic { windows.close("receipt") }
            return
        }
        guard app.modules.allows(.receipt), !app.deskGuard.active, !app.pet.capturing, NSApp.modalWindow == nil
        else { return }
        windows.present("receipt", "Life Partner · 打工小票", 616, 647, peek: true) {
            ReceiptView(
                ledger: app.ledger, activity: activity, earnings: earnings, modules: app.modules, board: board)
        }
    }
}
