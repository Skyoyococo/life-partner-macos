import BuddyCore
import SwiftUI

@MainActor final class Earnings: ObservableObject {
    unowned let app: AppDelegate
    private let store: LocalShelf<PaySettings>
    @Published private(set) var revision = 0
    var work: Workbench { app.workbench }
    init(_ app: AppDelegate, root: URL?) {
        self.app = app
        store = LocalShelf(root, "earnings-v1.json")
    }
    func connect() {
        app.modules.register(.earnings) { [weak self] on in if !on { self?.stop() } }
    }
    func stop() { revision += 1 }
    func load() throws -> PaySettings {
        guard app.modules.allows(.earnings) else { return PaySettings() }
        guard let settings = try store.read().first else { return PaySettings() }
        guard settings.goals.count <= 12, Set(settings.goals.map(\.id)).count == settings.goals.count,
            settings.goals.allSatisfy(\.valid), settings.allocated >= 0,
            settings.plan.amount == 0 || settings.plan.invalid == nil
        else { throw CocoaError(.fileReadCorruptFile) }
        return settings
    }
    func save(_ profile: PaySettings) throws {
        guard app.modules.allows(.earnings), profile.plan.invalid == nil, profile.goals.count <= 12,
            profile.goals.allSatisfy(\.valid)
        else { throw CocoaError(.fileWriteUnknown) }
        try store.write([profile])
        revision += 1
        work.growth?.goals(profile)
    }
    func reset() throws {
        try store.write([])
        revision += 1
    }
    func show() {
        guard app.modules.allows(.earnings), !app.deskGuard.active else { return }
        work.windows.present("earnings", "Life Partner · 打工结算与心愿", 574, 579) { EarningsPanel(center: self) }
    }
}

private struct EarningsPanel: View {
    @ObservedObject var center: Earnings
    @ShotState var profile = PaySettings()
    @ShotState var tab = 0
    @ShotState var period = ReportRange.day
    @ShotState var income = ""
    @ShotState var days = [Day]()
    @ShotState var message = ""
    @ShotState var invalid = false
    @ShotState var goal: WishGoal?
    @ShotState var confirmReset = false
    @ShotState var now = Date()
    var plan: PayPlan { profile.plan }
    var summary: PaySummary {
        let interval = period.interval(now)
        return PaySummary(days.filter { interval.contains($0.date) }, plan: plan, now: now)
    }
    var day: String { ActivityLog.dayKey(now) }
    var free: Int {
        guard let last = days.last, Calendar.current.isDate(last.date, inSameDayAs: now) else { return 0 }
        return profile.available(PaySummary([last], plan: plan, now: now).left, day: day)
    }
    func refresh() {
        do {
            now = Date()
            days = try center.app.ledger.days(ending: now, count: 31)
        } catch {
            days = []
            message = "暂时无法读取账本。"
        }
    }
    func load() {
        do {
            profile = try center.load()
            income = plan.amount > 0 ? Money.format(plan.amount) : ""
            invalid = false
            if plan.amount == 0 { tab = 2 }
            refresh()
        } catch {
            invalid = true
            message = "无法读取结算设置，已保留原文件。"
        }
    }
    func commit(_ next: PaySettings) -> Bool {
        do {
            try center.save(next)
            profile = next
            message = ""
            return true
        } catch {
            message = "无法保存，请检查金额和磁盘空间。"
            return false
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                DeskTitle("打工结算与心愿", "wallet.pass.fill", "按班次估算 · \(day)  \(Dates.weekday(now))")
                Spacer()
                Button("打工小票") {
                    if let panel = center.work.windows["receipt"] {
                        panel.makeKeyAndOrderFront(nil)
                    } else {
                        center.work.receipt()
                    }
                }
            }
            Picker("内容", selection: $tab) {
                Text("结算").tag(0)
                Text("心愿单").tag(1)
                Text("薪资与工时").tag(2)
            }.pickerStyle(.segmented).labelsHidden().disabled(plan.amount <= 0 || invalid)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if tab == 2 { schedule } else if tab == 1 { wishes } else { report }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 2).padding(.bottom, 4)
            }.disabled(invalid)
            Text(message.isEmpty ? "金额和心愿只保存在本机。小票默认隐藏收入，修改班次会按新设置重算预估。" : message)
                .font(.caption).foregroundStyle(Color.lpMuted).lineLimit(3)
        }.padding(17)
            .onAppear { load() }.onChange(of: center.revision) { _, _ in
                if let fresh = try? center.load() { profile.goals = fresh.goals }
            }.onChange(of: tab) { old, new in
                if old == 2 && new != 2 { load() } else { refresh() }
                message = ""
            }
            .task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                    refresh()
                }
            }
            .sheet(item: $goal) { item in
                WishEditor(input: item, existing: profile.goals.contains { $0.id == item.id }) { replacement in
                    var next = profile
                    if let index = next.goals.firstIndex(where: { $0.id == item.id }) {
                        if let replacement {
                            next.goals[index] = replacement
                        } else {
                            next.goals.remove(at: index)
                        }
                    } else if let replacement {
                        next.goals.append(replacement)
                    }
                    if commit(next) { goal = nil }
                }
            }
            .alert("清空工资设置和心愿单？", isPresented: $confirmReset) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    do {
                        try center.reset()
                        load()
                        message = "设置和心愿已清空。"
                    } catch { message = "未能清空。" }
                }
            } message: {
                Text("不会改动你的生活记录和消费账本。")
            }
    }
    private var report: some View {
        let result = summary
        let have = plan.elapsed(on: now, at: now)
        return Group {
            HStack {
                Text("截至 \(Dates.time(now))").font(.callout).foregroundStyle(Color.lpMuted)
                Spacer()
                Picker("周期", selection: $period) {
                    ForEach(ReportRange.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 158)
                Button("刷新") { refresh() }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("预估结余").font(.headline)
                    Spacer()
                    Text("计薪 " + PaySummary.duration(result.minutes)).font(.callout)
                }
                Text(PaySummary.money(result.left)).font(.system(size: 33, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.65)
                HStack {
                    Text("预估收入  " + PaySummary.money(result.gross))
                    Spacer()
                    Text("扣除  " + PaySummary.money(result.costs))
                }.font(.callout)
                if period == .day && plan.isWorkday(now) {
                    ProgressView(value: Double(have) / Double(max(1, plan.paidMinutes))).tint(Color.lpGreen)
                    Text(
                        have >= plan.paidMinutes
                            ? "今天的工作时间到啦。" : "今天还剩 " + PaySummary.duration(plan.paidMinutes - have) + " 计薪时间"
                    ).font(.caption)
                }
            }.padding(16).foregroundStyle(Color.lpGreen).background(
                Color.lpMint, in: RoundedRectangle(cornerRadius: 15))
            VStack(alignment: .leading, spacing: 11) {
                metric("已记消费", PaySummary.money(result.spent))
                metric(plan.subtractSmoke ? "烟费估算 · 已扣除" : "烟费估算 · 仅展示", PaySummary.money(result.tobacco))
                if result.unpriced > 0 {
                    Text("还有 \(result.unpriced) 支没有单价。").font(.caption).foregroundStyle(Color.lpMuted)
                }
                if let time = plan.timeToEarn(result.costs, on: now) {
                    metric("这些支出约合", PaySummary.duration(time) + " 工作时间")
                }
            }.sheetCard()
            if let next = profile.goals.first(where: { $0.remaining > 0 }) {
                Button {
                    tab = 1
                } label: {
                    HStack {
                        Image(systemName: "gift.fill")
                        Text(next.title)
                        Spacer()
                        Text("还差 " + PaySummary.money(next.remaining))
                        Image(systemName: "chevron.right")
                    }.sheetCard()
                }.buttonStyle(.plain)
            } else {
                Button("去心愿单看看") { tab = 1 }
            }
        }
    }
    private func metric(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(Color.lpMuted)
            Spacer()
            Text(value).monospacedDigit().fontWeight(.medium)
        }
    }
    private var wishes: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("今天还可分配 " + PaySummary.money(free)).font(.headline)
                Spacer()
                Button("新心愿") { goal = WishGoal(title: "", price: 0) }.buttonStyle(.borderedProminent).disabled(
                    profile.goals.count >= 12)
            }
            Text("点「存入」会把今日正结余分给该心愿，最多补足差额。只记模拟进度，不会动账本或转账。").font(.caption).foregroundStyle(Color.lpMuted)
            if profile.goals.isEmpty {
                ContentUnavailableView("想给自己什么奖励？", systemImage: "gift", description: Text("先定个小目标，看看还要工作多久。"))
            }
            ForEach(profile.goals) { wish in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: wish.remaining == 0 ? "checkmark.seal.fill" : "gift.fill")
                            .foregroundStyle(Color.lpGreen)
                        Text(wish.title).font(.headline).lineLimit(1)
                        Spacer()
                        Button("编辑") { goal = wish }
                        Button("存入 " + PaySummary.money(min(free, wish.remaining))) {
                            refresh()
                            var next = profile
                            let n = next.deposit(
                                wish.id, from: days.last.map { PaySummary([$0], plan: plan, now: now).left } ?? 0,
                                day: day)
                            if n > 0 && commit(next) {
                                message = "已为「" + wish.title + "」记下 " + PaySummary.money(n) + "。"
                            }
                        }.disabled(wish.remaining == 0 || free <= 0)
                    }
                    ProgressView(value: wish.fraction).tint(Color.lpGreen)
                    metric(
                        "已攒 " + PaySummary.money(wish.saved) + " / " + PaySummary.money(wish.price),
                        String(format: "%.1f%%", wish.fraction * 100))
                    if let t = plan.timeToEarn(wish.remaining, on: now) {
                        Text(
                            wish.remaining == 0
                                ? "心愿达成，辛苦啦！"
                                : "还差 " + PaySummary.money(wish.remaining) + "，相当于约 " + PaySummary.duration(t)
                                    + " 的工资。"
                        ).font(.caption).foregroundStyle(Color.lpMuted)
                    }
                }.sheetCard()
            }
        }
    }
    private var schedule: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Picker("计薪", selection: $profile.plan.unit) {
                    ForEach(PayUnit.allCases, id: \.self) { u in Text(u.rawValue).tag(u) }
                }.frame(width: 133)
                TextField("输入金额（元）", text: $income)
            }.sheetCard()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("工作日")
                    Spacer()
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { i in
                        let on = plan.weekdays.contains(i)
                        Button {
                            if on { profile.plan.weekdays.remove(i) } else { profile.plan.weekdays.insert(i) }
                        } label: {
                            Text(["日", "一", "二", "三", "四", "五", "六"][i - 1]).frame(width: 32, height: 30)
                                .foregroundStyle(on ? Color.white : Color.lpInk).background(
                                    on ? Color.lpGreen : Color.lpPaper, in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain).accessibilityLabel("周" + ["日", "一", "二", "三", "四", "五", "六"][i - 1])
                            .accessibilityValue(on ? "工作" : "休息")
                    }
                }
                Divider()
                HStack {
                    clock("上班", $profile.plan.start)
                    Spacer()
                    clock("下班", $profile.plan.end)
                }
                Toggle("扣除休息时间", isOn: $profile.plan.hasBreak)
                if plan.hasBreak {
                    HStack {
                        clock("休息", $profile.plan.rest)
                        Spacer()
                        clock("回来", $profile.plan.back)
                    }
                }
            }.sheetCard()
            VStack(alignment: .leading, spacing: 7) {
                Toggle("额外扣除按支估算的烟费", isOn: $profile.plan.subtractSmoke)
                Text("已经记过买烟支出时保持关闭。月薪按每月所选工作日平摊，不自动识别节假日、调休或实际出勤。").font(.caption).foregroundStyle(Color.lpMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }.sheetCard()
            HStack {
                if plan.amount > 0 { Button("清空设置…") { confirmReset = true } }
                Spacer()
                Button("保存并查看结算") {
                    var next = profile
                    next.plan.amount = Money.parse(income) ?? 0
                    if let error = next.plan.invalid {
                        message = error
                        return
                    }
                    if commit(next) { tab = 0 }
                }.buttonStyle(.borderedProminent)
            }
        }
    }
    func clock(_ name: String, _ value: Binding<Int>) -> some View {
        DatePicker(
            name,
            selection: Binding(
                get: {
                    let t = value.wrappedValue
                    return Calendar.current.date(bySettingHour: t / 60, minute: t % 60, second: 0, of: Date())
                        ?? Date()
                },
                set: { date in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                    value.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                }), displayedComponents: .hourAndMinute)
    }
}

private struct WishEditor: View {
    let input: WishGoal
    let existing: Bool
    let save: (WishGoal?) -> Void
    @Environment(\.dismiss) private var dismiss
    @ShotState private var title = ""
    @ShotState private var price = ""
    @ShotState private var saved = ""
    @ShotState private var deleting = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing ? "编辑心愿" : "新心愿").font(.title3.bold())
            TextField("给自己的奖励", text: $title)
            LabeledContent("目标金额") { TextField("元", text: $price) }
            LabeledContent("已经攒了") { TextField("可以留空", text: $saved) }
            HStack {
                if existing { Button("移除…") { deleting = true } }
                Spacer()
                Button("取消") { dismiss() }
                let wish = WishGoal(
                    title: title, price: Money.parse(price) ?? 0,
                    saved: ["", "0", "0.00"].contains(saved) ? 0 : Money.parse(saved) ?? -1, id: input.id)
                Button("保存") { save(wish) }.disabled(!wish.valid).buttonStyle(.borderedProminent)
            }
        }.frame(width: 335).padding(19)
            .onAppear {
                title = input.title
                price = input.price > 0 ? Money.format(input.price) : ""
                saved = input.saved > 0 ? Money.format(input.saved) : ""
            }
            .alert("移除这一项心愿？", isPresented: $deleting) {
                Button("取消", role: .cancel) {}
                Button("移除", role: .destructive) { save(nil) }
            } message: {
                Text("当天已经分配的模拟结余不会退回。")
            }
    }
}
