import BuddyCore
import Foundation
import Testing

@Test func wagesBreakAndCents() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    var plan = PayPlan()
    plan.amount = 1_234_567
    let full = (1...31).map { plan.earned(at($0, 0), at: at(31, 23), calendar: cal) }.reduce(0, +)
    #expect(full == plan.amount)
    #expect(plan.earned(at(5, 0), at: at(31, 23), calendar: cal) == 0)
    plan.unit = .hour
    plan.amount = 3600
    let day = at(1, 0)
    #expect(plan.earned(day, at: at(1, 8), calendar: cal) == 0)
    #expect(plan.earned(day, at: at(1, 9, 1), calendar: cal) == 60)
    #expect(plan.earned(day, at: at(1, 12, 19), calendar: cal) == 10800)
    #expect(plan.earned(day, at: at(1, 13, 0), calendar: cal) == 10800)
    #expect(plan.earned(day, at: at(1, 15), calendar: cal) == 18000)
    #expect(plan.earned(day, at: at(1, 22), calendar: cal) == 28800)
    #expect(plan.earned(at(2, 0), at: at(1, 22), calendar: cal) == 0)
    #expect(plan.timeToEarn(28800, on: day, calendar: cal) == 480)
    plan.unit = .day
    #expect(plan.earned(day, at: at(1, 14), calendar: cal) == 1800)
    plan.start = plan.end
    #expect(plan.invalid != nil && plan.earned(day, at: at(1, 22), calendar: cal) == 0)
}
@Test func costsSeparateFromPackAndNoDoubleCredit() throws {
    var settings = PaySettings()
    settings.plan.amount = 10000
    settings.plan.unit = .day
    settings.plan.weekdays = Set(1...7)
    let day = Calendar.current.startOfDay(for: Date())
    let ledger = try Ledger(path: ":memory:")
    try ledger.save(Entry(kind: .expense, date: day, cents: 500))
    let pack = try SmokePack(brand: "sample", price: 1300, sticks: 20)
    try ledger.save(Entry(kind: .smoking, date: day, pack: pack))
    let days = try ledger.days(ending: day, count: 1)
    let end = day.addingTimeInterval(25 * 3600)
    let net = PaySummary(days, plan: settings.plan, now: end)
    #expect(net.left == 9500 && net.tobacco == 65)
    settings.plan.subtractSmoke = true
    #expect(PaySummary(days, plan: settings.plan, now: end).left == 9435)
    let wish = WishGoal(title: "蛋糕", price: 10000, saved: 6000)
    let wish2 = WishGoal(title: "键盘", price: 90000)
    settings.goals = [wish, wish2]
    let n = settings.deposit(wish.id, from: net.left, day: "a")
    #expect(n == 4000 && settings.goals[0].remaining == 0)
    #expect(settings.deposit(wish2.id, from: net.left, day: "a") == 5500)
    #expect(settings.available(net.left, day: "a") == 0)
    #expect(settings.available(net.left, day: "b") == 9500)
    #expect(PaySummary.money(-37) == "−¥0.37")
    #expect(try ledger.entries(on: day).count == 2)
}
