import Darwin
import Testing

@testable import BuddyCore

private func sample(_ time: Double, _ cpu: MacActivity.Ticks?, _ level: Int32? = 1, _ free: Int32? = 57)
    -> MacActivity.Reading
{
    .init(time: time, ticks: cpu, level: level, available: free)
}

@Test func cpuUsesTwoIntervalsAndHandlesWraparound() throws {
    var activity = MacActivity()
    let start = MacActivity.Ticks(user: UInt32.max - 5, system: 100, idle: 55, nice: 1)
    let end = MacActivity.Ticks(user: 6, system: 104, idle: 137, nice: 3)
    activity.append(sample(0, start))
    #expect(activity.cpu == nil)
    activity.append(sample(0.02, end))
    #expect(activity.points.count == 1)
    activity.append(sample(0.35, end))
    let cpu = try #require(activity.cpu)
    #expect(cpu.system == 0.04)
    #expect(cpu.user == 0.14)
    #expect(cpu.idle == 0.82)
    #expect(abs(cpu.busy - 0.18) < 0.00001)
    activity.append(sample(1.35, end))
    #expect(activity.cpu == nil)
    activity.append(sample(2.35, nil))
    activity.append(sample(3.35, start))
    #expect(activity.cpu == nil)
}

@Test func pressureAndAvailableMemoryAreIndependent() {
    for (level, expected) in [(1, MacActivity.Pressure.normal), (2, .warning), (4, .critical)] {
        let point = sample(1, nil, Int32(level), 52)
        #expect(point.pressure == expected)
        #expect(point.pressureFraction == 0.48)
    }
    #expect(sample(0, nil, 1, 0).pressureFraction == 1)
    #expect(sample(0, nil, 4, 100).pressureFraction == 0)
    #expect(sample(0, nil, nil, nil).pressure == nil)
    #expect(sample(0, nil, 12, 101).pressure == nil)
    #expect(sample(0, nil, 1, 101).pressureFraction == nil)
    #expect(sample(0, nil, 1, -1).pressureFraction == nil)
}

@Test func activityHistoryIsBoundedAndGapsResetTheBaseline() {
    var history = MacActivity()
    for n in 0...450 {
        let ticks = MacActivity.Ticks(user: UInt32(n), system: 2, idle: 10, nice: 0)
        history.append(sample(Double(n) * 0.4, ticks))
    }
    #expect(history.points.count == 64)
    #expect(history.cpu?.busy == 1)
    for n in 181...290 { history.append(sample(Double(n), nil)) }
    #expect(history.points.count == 61 && history.points.first?.time == 230)
    history.append(sample(500, nil))
    #expect(history.points.count == 1 && history.cpu == nil)
    history.append(sample(0, nil))
    #expect(history.points.count == 1)
}

@Test func memoryExcludesReclaimableDataAndUsesPhysicalCompressorSize() {
    var pages = vm_statistics64_data_t()
    pages.internal_page_count = 900
    pages.purgeable_count = 100
    pages.external_page_count = 300
    pages.wire_count = 70
    pages.compressor_page_count = 50
    pages.total_uncompressed_pages_in_compressor = 250
    for size: UInt64 in [4096, 16384] {
        let mem = MacActivity.Memory(pages: pages, pageBytes: size, physical: 2048 * size, swap: 375)
        #expect(mem.app == 800 * size && mem.wired == 70 * size)
        #expect(mem.cached == 400 * size && mem.compressed == 50 * size)
        #expect(mem.used == 920 * size && mem.swap == 375)
    }
    pages.purgeable_count = 901
    let extreme = MacActivity.Memory(pages: pages, pageBytes: 4096, physical: 2048 * 4096, swap: nil)
    #expect(extreme.app == 0 && extreme.swap == nil)
}

@Test func summarySkipsDetailReadsAndHonorsModuleChoices() {
    let compact = MacActivity.Reading.sample(details: false)
    #expect(compact.memory == nil && compact.counts == nil)
    for preset in WorkspacePreset.allCases {
        var policy = preset.policy
        #expect(policy.allows(.macStatus))
        policy.set(.macStatus, enabled: false)
        let restored = ModulePolicy(stored: policy.stored)
        #expect(!restored.allows(.macStatus))
        #expect(restored.disabled == preset.policy.disabled.union([.macStatus]))
    }
}
