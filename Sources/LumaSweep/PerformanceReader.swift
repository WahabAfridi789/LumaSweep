import AppKit
import Darwin

/// AppKit discovery stays on the main actor. The sampled counters contain no
/// document names, window contents or command lines.
struct AppTarget {
    let pid: pid_t
    let name, bundle, path: String

    @MainActor init?(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, app.isFinishedLaunching, !app.isTerminated,
              app.processIdentifier > 1, let name = app.localizedName else { return nil }
        pid = app.processIdentifier
        self.name = name
        bundle = app.bundleIdentifier ?? ""
        path = app.bundleURL?.path ?? ""
    }
}

enum PerformanceReader {
    private static func counters(_ pid: pid_t) -> rusage_info_v0? {
        var info = rusage_info_v0()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
            }
        }
        guard result == 0, info.ri_proc_start_abstime > 0, info.ri_proc_exit_abstime == 0 else { return nil }
        return info
    }

    static func isCurrent(_ app: AppReading, target: AppTarget) -> Bool {
        target.pid == app.id.pid && target.bundle == app.bundle && target.path == app.path &&
            counters(target.pid)?.ri_proc_start_abstime == app.id.start
    }

    static func isHelper(path: String, inside bundle: String) -> Bool {
        bundle.hasSuffix(".app") && path.hasPrefix(bundle + "/Contents/")
    }

    // Only count direct children running code inside this app bundle. In
    // particular a terminal doesn't own every program the user runs from it.
    private static func reading(_ target: AppTarget, excluding roots: Set<pid_t>) -> AppReading? {
        guard let info = counters(target.pid) else { return nil }
        let id = ProcessKey(pid: target.pid, start: info.ri_proc_start_abstime)
        var footprint = Int64(clamping: info.ri_phys_footprint)
        var cpu = [id: info.ri_user_time &+ info.ri_system_time]
        var pids = [pid_t](repeating: 0, count: 512)
        let capacity = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let count = proc_listchildpids(target.pid, &pids, capacity)
        if count > 0 {
            var buffer = [CChar](repeating: 0, count: 4096)
            for pid in pids.prefix(Int(count)) where pid > 1 && !roots.contains(pid) {
                guard proc_pidpath(pid, &buffer, 4096) > 0,
                      isHelper(path: String(cString: buffer), inside: target.path),
                      let child = counters(pid), child.ri_proc_start_abstime >= id.start else { continue }
                let key = ProcessKey(pid: pid, start: child.ri_proc_start_abstime)
                cpu[key] = child.ri_user_time &+ child.ri_system_time
                footprint += Int64(clamping: child.ri_phys_footprint)
            }
        }
        return AppReading(id: id, name: target.name, bundle: target.bundle, path: target.path,
                          footprint: footprint, cpuTicks: cpu)
    }

    private static func read<T>(_ key: String, into value: inout T) -> Bool {
        var size = MemoryLayout<T>.size
        let result = withUnsafeMutableBytes(of: &value) { sysctlbyname(key, $0.baseAddress, &size, nil, 0) }
        return result == 0 && size == MemoryLayout<T>.size
    }

    private static func compressed(_ host: host_t) -> Int64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Int64(stats.compressor_page_count) * Int64(getpagesize())
    }

    private static func processor(_ host: host_t) -> ProcessorTicks? {
        var stats = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = stats.cpu_ticks
        return ProcessorTicks(user: user, system: system, idle: idle, nice: nice)
    }

    static func sample(_ targets: [AppTarget]) -> PerformanceSample {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var level: Int32 = 0
        var swap = xsw_usage()
        let pressure = read("kern.memorystatus_vm_pressure_level", into: &level)
            ? MemoryPressure(level: level) : .unknown
        let used = read("vm.swapusage", into: &swap) ? Int64(clamping: swap.xsu_used) : nil
        let physical = ProcessInfo.processInfo.physicalMemory
        let roots = Set(targets.map(\.pid))
        var seen = Set<pid_t>()
        var apps = [AppReading]()
        for target in targets where seen.insert(target.pid).inserted {
            if let app = reading(target, excluding: roots) { apps.append(app) }
        }
        return PerformanceSample(time: Date(), ticks: mach_absolute_time(), pressure: pressure,
                                 physical: physical > 0 ? Int64(clamping: physical) : nil,
                                 compressed: compressed(host), swap: used, cpu: processor(host),
                                 apps: apps, unreadable: roots.count - apps.count)
    }
}

/// Capture the exact application shown in the review, never relaunch by path
/// and never signal a PID. Check the same instance again after confirmation.
@MainActor
struct ReviewedApp {
    let reading: AppReading
    let instance: NSRunningApplication

    init?(_ app: AppReading) {
        guard let live = NSRunningApplication(processIdentifier: app.id.pid),
              let target = AppTarget(live), PerformanceReader.isCurrent(app, target: target) else { return nil }
        reading = app
        instance = live
    }

    func requestQuit() -> Bool {
        guard reading.canRequestQuit, !instance.isTerminated,
              let live = ReviewedApp(reading), live.instance.isEqual(instance) else { return false }
        return instance.terminate()
    }
}
