import AppKit
import Darwin
import IOKit.ps

struct BatteryReading {
    let level: Int?
    let power: String
    let health: String?

    static func read() -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let battery = parse(description) else { continue }
            return battery
        }
        return nil
    }

    static func parse(_ values: [String: Any]) -> Self? {
        guard values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { return nil }
        var level: Int?
        if let now = values[kIOPSCurrentCapacityKey] as? Int,
           let full = values[kIOPSMaxCapacityKey] as? Int, full > 0, (0...full).contains(now) {
            level = Int((Double(now) / Double(full) * 100).rounded())
        }
        let power: String
        if values[kIOPSIsChargingKey] as? Bool == true { power = "Charging" }
        else if values[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue { power = "Plugged in" }
        else if values[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue { power = "On battery" }
        else { power = "Power unknown" }
        return BatteryReading(level: level, power: power, health: values[kIOPSBatteryHealthKey] as? String)
    }

    var label: String { level.map { "\($0)% · " + power } ?? power }
}

// One AF_LINK reading per active Ethernet / Wi-Fi interface. Exclude loopback,
// tunnels and bridges to avoid counting the same transfer at multiple layers.
struct LinkCounters: Equatable {
    let received: UInt32
    let sent: UInt32

    static func read() -> [String: Self] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return [:] }
        defer { freeifaddrs(first) }
        var result = [String: Self]()
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let address = cursor?.pointee {
            cursor = address.ifa_next
            guard address.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  address.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  let raw = address.ifa_data else { continue }
            let name = String(cString: address.ifa_name)
            guard name.hasPrefix("en"), Int(name.dropFirst(2)) != nil else { continue }
            let data = raw.assumingMemoryBound(to: if_data.self).pointee
            result[name] = LinkCounters(received: data.ifi_ibytes, sent: data.ifi_obytes)
        }
        return result
    }
}

struct TrafficRate: Equatable {
    let down, up: Int64

    static func measure(from previous: [String: LinkCounters], to current: [String: LinkCounters],
                        seconds: TimeInterval) -> Self? {
        guard (0.25...20).contains(seconds), !current.isEmpty, previous.keys == current.keys else { return nil }
        var down = 0.0, up = 0.0
        for (key, next) in current {
            // A counter can reset or wrap. Skip one interval rather than report a spike.
            guard let old = previous[key], next.received >= old.received, next.sent >= old.sent else { return nil }
            down += Double(next.received - old.received)
            up += Double(next.sent - old.sent)
        }
        return TrafficRate(down: Int64(down / seconds), up: Int64(up / seconds))
    }

    var label: String { "↓ \(bytes(down))/s   ↑ \(bytes(up))/s" }
}

struct HealthAdvice {
    let title: String
    let detail: String
    let symbol: String
    let action: Action
    let important: Bool
    enum Action: Hashable { case space, memory, cpu, battery, timeline, cleanup }

    static func suggestions(disk: Disk?, history: PerformanceHistory, battery: BatteryReading?,
                            thermal: ProcessInfo.ThermalState, estimate: Int64) -> [Self] {
        var result = [Self]()
        if let disk, disk.free < 10_000_000_000 {
            result.append(Self(title: "Free space is below 10 GB",
                detail: "\(bytes(disk.free)) available. Inspect your largest folders before a download or build.",
                symbol: "internaldrive", action: .space, important: true))
        }
        if let pressure = history.current?.pressure, pressure == .critical || pressure == .warning {
            let name = history.sorted(.memory, search: "").first?.app.name
            result.append(Self(title: "Memory pressure is \(pressure.rawValue.lowercased())",
                detail: name.map { "Check \($0) first. It has the largest measured footprint. Save your work before quitting." }
                    ?? pressure.advice(cpu: nil), symbol: "memorychip", action: .memory, important: true))
        }
        if thermal == .serious || thermal == .critical {
            result.append(Self(title: "Your Mac is reducing thermal load",
                detail: "Pause heavy work and check CPU use. A busy process may be contributing to heat.",
                symbol: "thermometer.high", action: .cpu, important: true))
        } else if history.load.count >= 3 && history.load.suffix(3).allSatisfy({ $0 >= 85 }) {
            result.append(Self(title: "CPU use stayed above 85%",
                detail: "Check the busiest apps before starting another build or export.",
                symbol: "cpu", action: .cpu, important: true))
        }
        if let battery, battery.power == "On battery", let level = battery.level, level <= 20 {
            result.append(Self(title: "Battery at \(level)%",
                detail: "Open the Energy tab in Activity Monitor to compare apps and check their recent impact.",
                symbol: "battery.25percent", action: .battery, important: true))
        }
        if estimate > 0 {
            result.append(Self(title: "Review up to \(bytes(estimate)) from your last scan",
                detail: "Check the files and their locations before moving anything to Trash.",
                symbol: "checklist", action: .cleanup, important: false))
        }
        result.append(Self(title: "Where did the space go?",
            detail: "Track selected folders over time and see which ones grew between readings.",
            symbol: "chart.xyaxis.line", action: .timeline, important: false))
        return result
    }
}

@MainActor
final class MacVitals: ObservableObject {
    @Published var history = PerformanceHistory()
    @Published var disk: Disk?
    @Published var battery: BatteryReading?
    @Published var traffic: TrafficRate?
    @Published var thermal: ProcessInfo.ThermalState = .nominal

    func observe(interval: SampleInterval) async {
        history = PerformanceHistory()
        traffic = nil
        var previous: (TimeInterval, [String: LinkCounters])?
        while !Task.isCancelled {
            let apps = NSWorkspace.shared.runningApplications.compactMap(AppTarget.init)
            let metrics = await Task.detached(priority: .utility) {
                (PerformanceReader.sample(apps), try? Disk.read(), BatteryReading.read(),
                 LinkCounters.read(), ProcessInfo.processInfo.systemUptime, ProcessInfo.processInfo.thermalState)
            }.value
            guard !Task.isCancelled else { return }
            let (sample, disk, battery, links, uptime, thermal) = metrics
            history.add(sample)
            self.disk = disk
            self.battery = battery
            self.thermal = thermal
            if let previous {
                traffic = TrafficRate.measure(from: previous.1, to: links, seconds: uptime - previous.0)
            }
            previous = (uptime, links)
            do { try await Task.sleep(for: .seconds(interval.rawValue)) } catch { return }
        }
    }
}
