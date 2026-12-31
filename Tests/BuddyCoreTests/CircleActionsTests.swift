import BuddyCore
import Foundation
import Testing

@Test func recognizeExplicitMoneyBeforeOtherNumbers() {
    let sheet = FieldReading("订单编号 20261230011011\n原价 ¥99\n实付 ￥18.90\n运单号 SF100020003456\n手机 13900000000")
    #expect(sheet.prices == [1890, 9900])
    #expect(sheet.tracking == ["SF100020003456"])
    #expect(FieldReading("¥1,280.50/月").prices == [128050])
    #expect(FieldReading("￥39/月").monthly)
    #expect(FieldReading("折扣 0.5  2026-12-31 14:00  1.777\n¥0\n-").prices.isEmpty)
    #expect(FieldReading("微信支付成功\n-26.00").prices == [2600])
    #expect(FieldReading("快递单号 1234567890").tracking == ["1234567890"])
    #expect(FieldReading("咖啡\n实付款 23.80元").prices.first == 2380)
}
@Test func quoteUsesPayPlanAndSingleChargeForLedger() {
    var plan = PayPlan()
    let subscription = TimeTag("视频会员", cents: 3900, monthly: true)
    #expect(subscription.total == 46800)
    #expect(subscription.minutes(plan) == nil)
    plan.unit = .hour
    plan.amount = 6000
    #expect(subscription.minutes(plan) == 468)
    #expect(TimeTag("机械键盘", cents: 29900, monthly: false).minutes(plan) == 299)
    #expect(TimeTag("", cents: Int.max, monthly: true).total == 0)
    let draft = LogSentence("现在花了" + Money.format(subscription.cents) + "元")
    #expect(draft.drafts.count == 1)
    #expect(Money.parse(draft.drafts.first?.amount ?? "") == 3900)
    #expect(draft.drafts.first?.clock.isEmpty == false)
}
@Test func annotationCoordinatesAndEscapes() {
    var n = PictureNote(from: .init(x: 150, y: 60), to: .init(x: -5, y: 25), in: .init(width: 100, height: 100))
    #expect(n.rect.minX == 0 && n.rect.minY == 0.25 && n.rect.maxX == 1 && n.rect.maxY == 0.6)
    #expect(!n.ready)
    n.text = "hello\r\nworld"
    #expect(BriefCopy.line(2, n, tutorial: true) == "第 3 步　hello world")
    #expect(BriefCopy.escape("A<B & <script>") == "A&lt;B &amp; &lt;script&gt;")
    #expect(!BriefCopy.markdown("![x](file)").hasPrefix("!["))
}
@Test func additionsHaveOneModuleAndStableParents() {
    #expect(PartnerModule.additions.count == 4)
    for m in PartnerModule.additions {
        #expect(PartnerModule.owner(of: m.rawValue) == m)
        var p = ModulePolicy()
        if let parent = m.parent {
            p.set(parent, enabled: false)
            #expect(!p.allows(tool: m.rawValue))
            p.set(parent, enabled: true)
        }
        #expect(p.allows(m))
        p.set(m, enabled: false)
        #expect(!p.allows(tool: m.rawValue))
    }
    #expect(WorkspacePreset.allCases.map { $0.modules.count } == [10, 33, 17, 48])
}

@Test func upgradesKeepActiveChoicesAndFutureToolsOff() {
    let laterIDs = Set([
        "groupWait", "episode", "musicFocus", "moveButton", "solutions", "contextAlerts", "carryOver", "growth",
        "visits", "shareSetup",
    ])
    for preset in WorkspacePreset.allCases {
        var custom = preset.policy
        custom.set(.cameraScan, enabled: true)
        custom.set(.tutorial, enabled: false)
        let saved = custom.stored
        #expect(laterIDs.isSubset(of: saved))
        #expect(ModulePolicy(stored: saved) == custom)
        #expect(ModulePolicy(stored: saved).allows(.cameraScan))
        #expect(!ModulePolicy(stored: saved).allows(.tutorial))
    }
}
