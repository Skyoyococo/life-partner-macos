import Foundation
import Testing

@testable import BuddyCore

@Test func ringOverrideInheritanceAndPolicies() throws {
    var layouts = RingOverrides()
    var rule = RingOverrides.Rule(name: "Code")
    rule.tools[2] = "routine.sample"
    layouts.rules["com.example.code"] = rule
    #expect(layouts.valid)
    var base = RingLayout()
    base.slots[0] = "note"
    let resolved = layouts.resolve(base, bundle: "com.example.code")
    #expect(resolved[0] == "note" && resolved[2] == "routine.sample")
    #expect(layouts.resolve(base, bundle: "com.other") == base.slots)
    layouts.rules["com.example.code"]?.tools[9] = "none"
    #expect(!layouts.valid)
    var policy = ModulePolicy()
    for parent in [PartnerModule.pet, .wheel, .pocket] {
        policy.set(parent, enabled: false)
        #expect(!policy.allows(.dropWheel))
        policy.set(parent, enabled: true)
        #expect(policy.allows(.dropWheel))
    }
    for (parent, child) in [
        (PartnerModule.duty, PartnerModule.awake), (.screenshots, .attachment), (.routines, .countdown),
        (.phone, .player), (.quickLog, .dictation),
    ] {
        policy.set(parent, enabled: false)
        #expect(!policy.allows(child))
        policy.set(parent, enabled: true)
        #expect(policy.allows(child))
        policy.set(child, enabled: false)
        #expect(policy.allows(parent))
    }
    #expect(PhoneInstruction.Command.reading.permission == .reading)
    #expect(PhoneInstruction.Command.player.permission == .player)
}
@Test func boundedPowerRenewal() {
    var board = DutyBoard()
    var tasks = TaskActivity()
    let time = Date()
    func pulse(_ id: String, _ phase: DutyPhase, _ offset: Double = 0) {
        let event = DutyPulse(agent: .build, session: id, phase: phase)
        board.receive(event, now: time.addingTimeInterval(offset))
        tasks.update(board, pulse: event, now: time.addingTimeInterval(offset))
    }
    pulse("A", .thinking)
    pulse("B", .working)
    pulse("B", .working, 100)
    tasks.expire(minutes: 2, now: time.addingTimeInterval(129))
    #expect(tasks.heartbeats.count == 1)
    #expect(tasks.deadline(minutes: 2) == time.addingTimeInterval(220))
    tasks.cancelCurrent()
    pulse("B", .working, 140)
    #expect(tasks.heartbeats.isEmpty)
    pulse("B", .ended, 145)
    pulse("B", .thinking, 150)
    #expect(tasks.heartbeats.count == 1)
    for n in 1...50 { pulse("new\(n)", .working, 155) }
    #expect(tasks.heartbeats.count == DutyBoard.capacity)
    tasks.expire(minutes: 1, now: time.addingTimeInterval(215))
    #expect(tasks.heartbeats.isEmpty)
}
@Test func motionAndTimerRules() {
    var dial = VolumeDial()
    #expect(dial.turn(delta: 4, precise: true, momentum: false, now: 0) == nil)
    #expect(dial.turn(delta: 16, precise: true, momentum: false, now: 0.1) == true)
    #expect(dial.turn(delta: 25, precise: true, momentum: false, now: 0.15) == nil)
    #expect(dial.turn(delta: -22, precise: true, momentum: true, now: 0.4) == nil)
    #expect(dial.turn(delta: -1, precise: false, momentum: false, now: 0.5) == false)
    var motion = ReadingMotion()
    let pixels = (0..<100).reduce(Int32(0)) { result, _ in
        result + motion.pixels(rate: 60, distance: nil, elapsed: 0.04)
    }
    #expect(abs(pixels + 240) <= 1)
    #expect(motion.pixels(rate: 60, distance: 10, elapsed: 0.04) == 0)
    #expect(motion.pixels(rate: 60, distance: 100, elapsed: 0.04) > 0)
    #expect(motion.pixels(rate: 60, distance: -100, elapsed: 0.04) < 0)
    #expect(motion.pixels(rate: 100, distance: 100, elapsed: 100) < 49)
    #expect(Routine(title: "ok", steps: [.pauseScreen, .greet]).validForTimer)
    for step in [
        RoutineAction.restore, .mute, .endScreen, .shot, .guardDesk, .live, .playToggle, .book, .note, .bag,
    ] {
        #expect(!Routine(title: "no", steps: [step]).validForTimer)
    }
}
@Test func localLogParser() throws {
    let now = Date()
    let day = Calendar.current.date(byAdding: .day, value: -2, to: now)!
    let sample = LogSentence("早上九点一支，午饭 26 元", on: day)
    #expect(sample.drafts.count == 2 && sample.skipped.isEmpty)
    let first = try #require(sample.drafts.first)
    let second = try #require(sample.drafts.last)
    #expect(first.kind == .smoking && first.clock == "09:00" && first.count == 1)
    #expect(second.kind == .expense && second.category == "餐饮" && second.amount == "26.00")
    #expect(second.clock.isEmpty)
    #expect(throws: LedgerError.self) { try second.entries() }
    let input = "昨天上午九点抽了一根烟，中午十二点半午饭花了二十六块五，下午两点喝了两杯水，16:04上小号，晚上七点一刻大便"
    let full = LogSentence(input)
    #expect(full.drafts.map(\.kind) == [.smoking, .expense, .water, .pee, .poop])
    #expect(full.drafts.map(\.clock) == ["09:00", "12:30", "14:00", "16:04", "19:15"])
    #expect(full.drafts.map(\.amount) == ["", "26.50", "", "", ""])
    #expect(try full.drafts.flatMap { try $0.entries() }.count == 6)
    #expect(LogSentence("午饭 ¥26.50").drafts.first?.amount == "26.50")
    #expect(LogSentence("０９：０５打车３２．８元").drafts.first?.amount == "32.80")
    for text in ["没喝水", "没抽烟", "明天喝水", "午饭 -2 元", "喝水抽烟", "午饭 0 元", "买了 1.234 元", "喝了200杯水"] {
        #expect(LogSentence(text).drafts.isEmpty, "\(text)")
    }
    let invalid = try #require(LogSentence("25:81抽烟").drafts.first)
    #expect(throws: LedgerError.self) { try invalid.entries() }
}
@Test func logCurrencyAndAmbiguity() {
    let examples = [
        "午饭 26元5分": "26.05", "奶茶十块五毛": "10.50", "地铁三元五角二分": "3.52",
        "购物 1,280.05元": "1280.05", "买了 7 元 05 分": "7.05", "刚才打车¥23.9": "23.90",
    ]
    for (text, amount) in examples {
        #expect(LogSentence(text).drafts.first?.amount == amount, "\(text)")
    }
    for text in ["午饭¥26又¥8", "午饭 2.5元4角", "交通23元300分", "午饭.26元", "喝两杯水又喝两杯水", "还没喝水", "明早一支烟"] {
        #expect(LogSentence(text).drafts.isEmpty, "\(text)")
    }
}

@Test func draftBatchAndUndo() throws {
    let ledger = try Ledger(path: ":memory:")
    let now = Date()
    let day = Calendar.current.date(byAdding: .day, value: -1, to: now)!
    let existing = Entry(
        kind: .smoking, date: day, note: "unchanged", pack: try SmokePack(brand: "sample", price: 2020, sticks: 20)
    )
    try ledger.save(existing)
    let before = try ledger.entries(on: day)
    var draft = try #require(LogSentence("九点一支", on: day).drafts.first)
    let candidate = try #require(draft.candidates(in: before).first)
    draft.retime = candidate
    let changed = try #require(draft.entries().first)
    #expect(changed.id == existing.id && changed.note == existing.note && changed.pack == existing.pack)
    let cost = Entry(kind: .expense, date: day, cents: 2650)
    try ledger.saveDrafts([cost, changed], replacing: before)
    #expect(try ledger.entries(on: day).count == 2)
    try ledger.undo()
    #expect(try ledger.entries(on: day) == before)
    try ledger.delete(existing.id)
    #expect(throws: LedgerError.self) { try ledger.saveDrafts([cost, changed], replacing: before) }
    #expect(try ledger.entries(on: day).isEmpty)
    try ledger.undo()
    #expect(try ledger.entries(on: day) == before)
    #expect(throws: LedgerError.self) { try ledger.saveDrafts([changed, changed], replacing: before) }
}
