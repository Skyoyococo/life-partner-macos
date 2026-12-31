import Darwin
import Foundation

/// A short, in-memory series for one visit to the menu bar. All CPU counters belong
/// to the host. An initial reading supplies a baseline, never a since-boot percentage.
public struct MacActivity: Sendable {
    public enum Pressure: Int32, Sendable {
        case normal = 1
        case warning = 2
        case critical = 4

        public var title: String {
            switch self {
            case .normal: "正常"
            case .warning: "偏高"
            case .critical: "紧张"
            }
        }
    }

    public struct CPU: Equatable, Sendable {
        public let system: Double
        public let user: Double
        public let idle: Double
        public var busy: Double { system + user }
    }

    struct Ticks: Sendable {
        let user, system, idle, nice: UInt32

        func change(from start: Self) -> CPU? {
            // Mach supplies four wrapping 32-bit tick counters. Nice time belongs to user load.
            let s = Double(system &- start.system)
            let u = Double(user &- start.user) + Double(nice &- start.nice)
            let i = Double(idle &- start.idle)
            let total = s + u + i
            guard total > 0 else { return nil }
            return CPU(system: s / total, user: u / total, idle: i / total)
        }
    }

    public struct Memory: Sendable {
        public let physical: UInt64
        public let app: UInt64
        public let wired: UInt64
        public let compressed: UInt64
        public let cached: UInt64
        public let swap: UInt64?
        public var used: UInt64 { app + wired + compressed }

        init(pages: vm_statistics64_data_t, pageBytes: UInt64, physical: UInt64, swap: UInt64?) {
            self.physical = physical
            // Purgeable anonymous pages are reclaimable. Do not count them in both app and cache.
            let reclaimable = min(pages.internal_page_count, pages.purgeable_count)
            app = UInt64(pages.internal_page_count - reclaimable) * pageBytes
            wired = UInt64(pages.wire_count) * pageBytes
            compressed = UInt64(pages.compressor_page_count) * pageBytes
            cached = (UInt64(pages.external_page_count) + UInt64(reclaimable)) * pageBytes
            self.swap = swap
        }
    }

    public struct Counts: Sendable {
        public let threads: Int
        public let processes: Int
    }

    public struct Reading: Sendable {
        let time: TimeInterval
        let ticks: Ticks?
        public let pressure: Pressure?
        public let pressureFraction: Double?
        public let memory: Memory?
        public let counts: Counts?

        init(
            time: TimeInterval, ticks: Ticks?, level: Int32?, available: Int32?,
            memory: Memory? = nil, counts: Counts? = nil
        ) {
            self.time = time
            self.ticks = ticks
            pressure = level.flatMap(Pressure.init(rawValue:))
            // Chart height is the complement of the kernel's available-memory level.
            // The color always comes from the separate system pressure notification level.
            pressureFraction = available.flatMap { (0...100).contains($0) ? Double(100 - $0) / 100 : nil }
            self.memory = memory
            self.counts = counts
        }
    }

    public struct Point: Sendable {
        public let time: TimeInterval
        public let cpu: CPU?
        public let pressure: Pressure?
        public let pressureFraction: Double?
    }

    public static let span: TimeInterval = 60
    public private(set) var points = [Point]()
    public private(set) var latest: Reading?
    public var cpu: CPU? { points.last?.cpu }
    private var baseline: Reading?

    public init() {}

    public mutating func append(_ next: Reading) {
        latest = next
        if let last = points.last, next.time < last.time || next.time - last.time > 5 {
            // A sleep or an interrupted clock must not become a long, invented graph segment.
            points.removeAll(keepingCapacity: true)
            baseline = nil
        }
        // Opening the detail page requests the memory breakdown immediately. Don't turn a
        // second snapshot a few milliseconds later into a noisy CPU interval.
        if let last = points.last, next.time - last.time < 0.20 { return }
        let delta = baseline?.ticks.flatMap { next.ticks?.change(from: $0) }
        baseline = next
        points.append(
            Point(time: next.time, cpu: delta, pressure: next.pressure, pressureFraction: next.pressureFraction))
        points.removeAll { next.time - $0.time > Self.span }
        if points.count > 64 { points.removeFirst(points.count - 64) }
    }
}

extension MacActivity.Reading {
    /// No process enumeration, shell tools, persistent listeners or privileged ports.
    public static func sample(details: Bool) -> Self {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        return Self(
            time: Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000,
            ticks: cpuTicks(host),
            level: value("kern.memorystatus_vm_pressure_level", initial: Int32(0)),
            available: value("kern.memorystatus_level", initial: Int32(0)),
            memory: details ? memoryStats(host) : nil,
            counts: details ? taskTotals(host) : nil)
    }

    private static func value<T>(_ key: String, initial: T) -> T? {
        var output = initial
        let ok = withUnsafeMutableBytes(of: &output) { bytes in
            var count = bytes.count
            return sysctlbyname(key, bytes.baseAddress, &count, nil, 0) == 0 && count == bytes.count
        }
        return ok ? output : nil
    }

    private static func cpuTicks(_ host: host_t) -> MacActivity.Ticks? {
        var cpu = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: cpu) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &cpu) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS, count >= 4 else { return nil }
        let (user, system, idle, nice) = cpu.cpu_ticks
        return MacActivity.Ticks(user: user, system: system, idle: idle, nice: nice)
    }

    private static func memoryStats(_ host: host_t) -> MacActivity.Memory? {
        var pages = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: pages) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &pages) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        return MacActivity.Memory(
            pages: pages, pageBytes: UInt64(getpagesize()), physical: ProcessInfo.processInfo.physicalMemory,
            swap: value("vm.swapusage", initial: xsw_usage())?.xsu_used)
    }

    private static func taskTotals(_ host: host_t) -> MacActivity.Counts? {
        var set = processor_set_name_t()
        guard processor_set_default(host, &set) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, set) }
        var totals = processor_set_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: totals) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &totals) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                processor_set_statistics(set, PROCESSOR_SET_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS, count >= 2, totals.task_count > 0, totals.thread_count > 0 else {
            return nil
        }
        return MacActivity.Counts(threads: Int(totals.thread_count), processes: Int(totals.task_count))
    }
}
