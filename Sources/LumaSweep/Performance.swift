import Foundation

enum MemoryPressure: String {
    case normal = "Normal"
    case warning = "Elevated"
    case critical = "Critical"
    case unknown = "Unavailable"

    init(level: Int32?) {
        switch level {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: self = .unknown
        }
    }

    func advice(cpu: Double?) -> String {
        switch self {
        case .unknown: return "Check the Memory tab in Activity Monitor for pressure."
        case .critical: return "Save your work. Close unused tabs or quit a large app you no longer need."
        case .warning: return "Review growing apps. Close unused tabs first, then watch the pressure."
        case .normal where (cpu ?? 0) >= 85:
            return "Memory looks fine. CPU use is high. Sort by CPU to see which apps are busy."
        case .normal: return "No need to free RAM. macOS can reuse cached memory when apps need it."
        }
    }
}

/// A PID can be reused. Start ticks keep a relaunched app out of earlier comparisons.
struct ProcessKey: Hashable {
    let pid: Int32
    let start: UInt64
}

struct AppReading: Identifiable {
    let id: ProcessKey
    let name: String
    let bundle: String
    let path: String
    let footprint: Int64
    // One cumulative counter per measured process. Helpers may exit between samples.
    let cpuTicks: [ProcessKey: UInt64]

    var canRequestQuit: Bool {
        id.pid > 1 && id.start > 0 && id.pid != getpid() &&
        !bundle.isEmpty && bundle != "local.lumasweep.mac" &&
        bundle != Bundle.main.bundleIdentifier && !bundle.hasPrefix("com.apple.") &&
        path.hasSuffix(".app") && !path.hasPrefix("/System/") && !path.hasPrefix("/Library/")
    }

    func matches(_ other: AppReading) -> Bool {
        id == other.id && bundle == other.bundle && path == other.path
    }

    func cpu(since previous: AppReading, elapsed: UInt64) -> Double? {
        guard matches(previous), elapsed > 0 else { return nil }
        var total = 0.0
        for (key, value) in cpuTicks {
            guard let prior = previous.cpuTicks[key], value >= prior else { continue }
            total += Double(value - prior)
        }
        return total / Double(elapsed) * 100
    }
}

struct ProcessorTicks {
    let user, system, idle, nice: UInt32

    func utilization(since before: ProcessorTicks) -> Double? {
        // HOST_CPU_LOAD_INFO counters wrap independently on long uptimes.
        let busy = Double(user &- before.user) + Double(system &- before.system) + Double(nice &- before.nice)
        let total = busy + Double(idle &- before.idle)
        return total > 0 ? 100 * busy / total : nil
    }
}

struct PerformanceSample {
    let time: Date
    let ticks: UInt64
    let pressure: MemoryPressure
    let physical, compressed, swap: Int64?
    let cpu: ProcessorTicks?
    let apps: [AppReading]
    let unreadable: Int
}

struct UsageRow: Identifiable {
    let app: AppReading
    let growth: Int64?
    let cpu: Double?
    var id: ProcessKey { app.id }
}

enum UsageOrder: String, CaseIterable { case memory = "Memory", growth = "Change", cpu = "CPU" }

struct PerformanceHistory {
    private(set) var current: PerformanceSample?
    private(set) var baseline: PerformanceSample?
    private(set) var load: [Double] = []
    private(set) var rows: [UsageRow] = []
    var swapChange: Int64? {
        guard let start = baseline?.swap, let now = current?.swap else { return nil }
        return now - start
    }

    mutating func add(_ sample: PerformanceSample) {
        let previous = current
        if baseline == nil { baseline = sample }
        current = sample
        if let before = previous?.cpu, let percent = sample.cpu?.utilization(since: before) {
            load.append(percent)
            if load.count > 60 { load.removeFirst() }
        } else { load.removeAll() }
        let old = Dictionary(uniqueKeysWithValues: (previous?.apps ?? []).map { ($0.id, $0) })
        let start = Dictionary(uniqueKeysWithValues: (baseline?.apps ?? []).map { ($0.id, $0) })
        rows = sample.apps.map { app in
            var cpu: Double?
            if let previous, sample.ticks > previous.ticks, let prior = old[app.id] {
                cpu = app.cpu(since: prior, elapsed: sample.ticks - previous.ticks)
            }
            let growth = start[app.id].flatMap { app.matches($0) ? app.footprint - $0.footprint : nil }
            return UsageRow(app: app, growth: growth, cpu: cpu)
        }
    }

    mutating func setBaseline() {
        baseline = current
        rows = rows.map { UsageRow(app: $0.app, growth: 0, cpu: $0.cpu) }
    }

    func sorted(_ order: UsageOrder, search: String) -> [UsageRow] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter { query.isEmpty || $0.app.name.localizedCaseInsensitiveContains(query) }.sorted {
            switch order {
            case .growth where $0.growth != $1.growth: return ($0.growth ?? .min) > ($1.growth ?? .min)
            case .cpu where $0.cpu != $1.cpu: return ($0.cpu ?? -1) > ($1.cpu ?? -1)
            default:
                if $0.app.footprint != $1.app.footprint { return $0.app.footprint > $1.app.footprint }
                if $0.app.name != $1.app.name { return $0.app.name < $1.app.name }
                return $0.id.pid < $1.id.pid
            }
        }
    }
}
