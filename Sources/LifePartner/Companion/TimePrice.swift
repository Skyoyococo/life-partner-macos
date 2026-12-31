import AppKit
import BuddyCore
import SwiftUI

@MainActor final class TimePrice: NSObject, ObservableObject, PictureReceiver {
    static let key = "price.reminders.v1"
    unowned let work: Workbench
    @Published var product = ""
    @Published var amount = ""
    @Published var monthly = false
    @Published var picks = [Int]()
    @Published var message = ""
    @Published var saved = [TimeTag]()
    private var scan: Task<Void, Never>?
    private var timer: Timer?
    var candidate: TimeTag? {
        guard let cents = Money.parse(amount) else { return nil }
        return TimeTag(product, cents: cents, monthly: monthly)
    }
    var activity: String? { scan != nil ? "正在取字" : timer != nil ? "待考虑提醒" : nil }
    init(_ work: Workbench) {
        self.work = work
        super.init()
        if let bytes = work.defaults?.data(forKey: Self.key), bytes.count < 65_536,
            let rows = try? JSONDecoder().decode([TimeTag].self, from: bytes), rows.count <= 12,
            rows.allSatisfy(\.valid),
            Set(rows.map(\.id)).count == rows.count
        {
            saved = rows
        }
    }
    func show() {
        work.windows.present(
            "timePrice", "时间价签", 500, 418,
            onClose: { [weak self] in
                guard let self else { return }
                scan?.cancel()
                scan = nil
                product = ""
                amount = ""
                picks = []
                message = ""
                monthly = false
                if work.defaults != nil || saved.isEmpty { work.plus.release(.timePrice, self) }
            }
        ) { PriceView(item: self, earnings: self.work.earnings) }
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        scan?.cancel()
        scan = nil
    }
    func accept(_ image: CGImage, source: RegionSource?) {
        guard work.app.modules.allows(.timePrice) else { return }
        show()
        scan?.cancel()
        message = "正在本机识别…"
        picks = []
        amount = ""
        scan = Task { [weak self] in
            let text = try? await ShotScanner.shared.read(.text, image: image).text
            guard !Task.isCancelled, let self else { return }
            scan = nil
            let result = FieldReading(text ?? "")
            picks = result.prices
            monthly = result.monthly
            if let cents = picks.first { amount = Money.format(cents) }
            message = picks.isEmpty ? "没找到金额，请手动填写。" : "请核对金额、币种和计费周期。"
        }
    }
    func capture() {
        guard work.app.modules.allows(.screenshots) else {
            work.app.modules.show("area")
            return
        }
        work.capture.frame(for: "框选价格", hiding: work.windows["timePrice"]) { [weak self] image, _ in
            if let image { self?.accept(image, source: nil) }
        }
    }
    func later(_ tag: TimeTag) {
        guard tag.valid else {
            message = "请核对商品和金额。"
            return
        }
        let same = saved.firstIndex {
            $0.id == tag.id || ($0.name == tag.name && $0.cents == tag.cents && $0.monthly == tag.monthly)
        }
        guard same != nil || saved.count < 12 else {
            message = "已暂存 12 项，请先移除一项。"
            return
        }
        var v = same.map { saved.remove(at: $0) } ?? tag
        v.due = Calendar.current.date(byAdding: .day, value: 1, to: Date())
        saved.insert(v, at: 0)
        message = same == nil ? "明天这个时间再提醒，尚未记账。" : "已更新同一件商品的提醒，尚未记账。"
        persist()
    }
    func persist() {
        if saved.isEmpty {
            work.defaults?.removeObject(forKey: Self.key)
        } else {
            work.defaults?.set(try? JSONEncoder().encode(saved), forKey: Self.key)
        }
        schedule()
    }
    func schedule() {
        timer?.invalidate()
        timer = nil
        guard let due = saved.compactMap(\.due).min(), work.app.modules.allows(.timePrice) else { return }
        let t = Timer(
            fireAt: max(due, Date().addingTimeInterval(1)), interval: 0, target: self, selector: #selector(remind),
            userInfo: nil, repeats: false)
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    @objc func remind() {
        if work.app.deskGuard.active || work.app.pet.capturing {
            timer = Timer.scheduledTimer(
                timeInterval: 60, target: self, selector: #selector(remind), userInfo: nil, repeats: false)
            return
        }
        var n = 0
        for i in saved.indices where (saved[i].due ?? .distantFuture) <= Date() {
            saved[i].due = nil
            n += 1
        }
        persist()
        if work.windows["timePrice"] == nil && work.defaults != nil { work.plus.release(.timePrice, self) }
        if n > 0 { work.plus.notify("还想买吗？时间价签里有 \(n) 件东西等你决定。", from: .timePrice) }
    }
    func wish(_ tag: TimeTag) {
        guard work.windows["earnings"]?.attachedSheet == nil else {
            message = "请先完成心愿编辑。"
            return
        }
        do {
            var profile = try work.earnings.load()
            guard profile.plan.invalid == nil else {
                message = "请先设置薪资与工时。"
                work.earnings.show()
                return
            }
            guard profile.goals.count < 12 else {
                message = "心愿已满 12 项。"
                return
            }
            let wish = WishGoal(title: tag.name, price: tag.cents)
            guard !profile.goals.contains(where: { $0.title == wish.title && $0.price == wish.price }) else {
                message = "心愿中已有同名同价项目。"
                return
            }
            profile.goals.append(wish)
            try work.earnings.save(profile)
            message = "已加入心愿，目标 ¥" + Money.format(tag.cents)
        } catch { message = "未能写入心愿，请检查设置。" }
    }
}
private struct PriceView: View {
    @ObservedObject var item: TimePrice
    @ObservedObject var earnings: Earnings
    @ShotState private var plan = PayPlan()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle("时间价签", "tag", "按当前薪资与工作日估算，只在本机计算")
                Button("薪资设置") { earnings.show() }
                Button("框选价格") { item.capture() }.buttonStyle(.borderedProminent)
            }
            HStack {
                TextField("名称（选填）", text: $item.product)
                Text("¥")
                TextField("金额", text: $item.amount).frame(width: 94)
                Toggle("每月", isOn: $item.monthly)
            }
            if item.picks.count > 1 {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(item.picks, id: \.self) { v in
                            Button("¥" + Money.format(v)) { item.amount = Money.format(v) }
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 9) {
                if let tag = item.candidate {
                    if let minutes = tag.minutes(plan) {
                        Text(PaySummary.duration(minutes)).font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.lpGreen)
                    } else {
                        Text("设好薪资和工时后，这里会显示工作时长。")
                    }
                    Text(
                        (tag.monthly ? "按全年 12 期估算 ¥" : "本次 ¥") + Money.format(tag.total)
                            + (tag.monthly ? "，记账和心愿只取单期。" : "")
                    ).font(.caption)
                    HStack {
                        Button("明天再想") { item.later(tag) }
                        Button("加入心愿") { item.wish(tag) }
                        Button("已买，记账草稿") { item.work.expenseDraft(tag.cents) }
                    }
                } else {
                    Text("输入人民币标价，或从截图「更多」读入。").foregroundStyle(Color.lpMuted).frame(minHeight: 65)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).sheetCard()
            Text("再考虑　\(item.saved.count) / 12").font(.headline)
            ScrollView {
                VStack {
                    ForEach(item.saved) { v in
                        HStack {
                            Button(v.name) {
                                item.product = v.name
                                item.amount = Money.format(v.cents)
                                item.monthly = v.monthly
                                item.message = ""
                            }.lineLimit(1)
                            Spacer()
                            Text("¥" + Money.format(v.cents) + (v.monthly ? "/月" : ""))
                            Text(v.due?.formatted(date: .abbreviated, time: .shortened) ?? "已提醒").foregroundStyle(
                                Color.lpMuted)
                            Button("移除") {
                                item.saved.removeAll { $0.id == v.id }
                                item.persist()
                            }
                        }.font(.caption).sheetCard(7)
                    }
                }
            }
            Text(item.message.isEmpty ? "不会发起购买或转账。记账需在「一句话补记」里确认。" : item.message).font(.caption).foregroundStyle(
                Color.lpMuted)
        }.padding(17).onAppear { refresh() }.onChange(of: earnings.revision) { _, _ in refresh() }
    }
    func refresh() { plan = (try? earnings.load().plan) ?? PayPlan() }
}
