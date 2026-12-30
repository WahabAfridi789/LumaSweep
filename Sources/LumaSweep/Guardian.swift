import Foundation

/// Only these short keys and aggregate readings are added to the local history.
/// Never persist the names of files or projects inside a monitored source.
enum GuardianSource: String, CaseIterable {
    case downloads, chrome, homebrew, npm, xcode

    var name: String {
        switch self {
        case .downloads: "Downloads"
        case .chrome: "Chrome cache"
        case .homebrew: "Homebrew cache"
        case .npm: "npm cache"
        case .xcode: "Xcode DerivedData"
        }
    }

    func path(_ layout: HomeLayout) -> String {
        switch self {
        case .downloads: layout.home + "/Downloads"
        case .chrome: layout.caches + "/Google/Chrome"
        case .homebrew: layout.caches + "/Homebrew"
        case .npm: layout.home + "/.npm/_cacache"
        case .xcode: layout.derived
        }
    }

    struct Reading: Codable, Equatable {
        let device: dev_t
        let inode: ino_t
        let bytes: Int64
    }

    /// Share the hourly worker and any measurements the user has already requested.
    /// One deadline applies across all sources. Partial readings are never stored.
    static func measure(_ layout: HomeLayout = .current, watched: [TimelineFolder], sizes: [UUID: Int64],
                        limit: Int = 25_000, deadline: ContinuousClock.Instant = .now + .seconds(2))
        throws -> [String: Reading] {
        var readings = [String: Reading]()
        for source in allCases {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { break }
            let path = source.path(layout)
            guard let folder = try? TimelineFolder.validate(path, layout: layout) else { continue }
            let size: Int64?
            if let tracked = watched.first(where: { $0.device == folder.device && $0.inode == folder.inode }) {
                size = sizes[tracked.id]
            } else {
                size = try? folder.measure(layout: layout, limit: limit, deadline: deadline)
            }
            if let size {
                readings[source.rawValue] = Reading(device: folder.device, inode: folder.inode, bytes: size)
            }
        }
        try Task.checkCancellation()
        return readings
    }
}

struct GuardianTrend: Identifiable {
    let source: GuardianSource
    let size: Int64
    let growth: Int64?
    let since: Date?
    var id: String { source.rawValue }
    var unusual: Bool { (growth ?? 0) >= 2_000_000_000 }
}

extension TimelineHistory {
    /// Rank growth from the lowest contiguous reading in the last 24 hours.
    /// A missing measurement or replacement folder starts a new baseline.
    var sourceTrends: [GuardianTrend] {
        guard guardian == true, let latest = points.last else { return [] }
        let cutoff = latest.date.addingTimeInterval(-86_400)
        return GuardianSource.allCases.compactMap { source -> GuardianTrend? in
            guard let current = latest.sources?[source.rawValue], current.bytes >= 0 else { return nil }
            var lowest: Int64?
            var since: Date?
            for sample in points.dropLast().reversed() {
                guard sample.date >= cutoff, let reading = sample.sources?[source.rawValue],
                      reading.device == current.device, reading.inode == current.inode, reading.bytes >= 0 else { break }
                if reading.bytes <= (lowest ?? Int64.max) {
                    lowest = reading.bytes
                    since = sample.date
                }
            }
            return GuardianTrend(source: source, size: current.bytes, growth: lowest.map { current.bytes - $0 }, since: since)
        }.sorted {
            let lhs = $0.growth ?? .min, rhs = $1.growth ?? .min
            return lhs == rhs ? $0.source.name < $1.source.name : lhs > rhs
        }
    }
}
