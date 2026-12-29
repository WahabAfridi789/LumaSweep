import Foundation

/// A bounded, in-memory history of comparable general scans. No file entries,
/// file names or catalog references are retained. Changing scope or exclusions
/// resets the baseline instead of treating hidden results as recovered space.
struct ScanComparison {
    static let categories: [Kind] = [.cache, .temp, .logs, .generated]
    struct Point {
        let date: Date
        let junk: Summary
        let breakdown: [Kind: Int64]
        let partial: Bool

        init(report: Report, stats: Statistics) {
            date = report.completed
            junk = stats.pages[.cleanup] ?? Summary()
            breakdown = Dictionary(uniqueKeysWithValues: ScanComparison.categories.map {
                ($0, stats.kinds[$0]?.size ?? 0)
            })
            partial = report.problemCount > 0 || report.omitted > 0
        }
    }
    private(set) var points: [Point] = []
    private var scope: Criteria?
    private var exclusions: UInt64?

    mutating func record(_ point: Point, scope: Criteria, exclusions: UInt64) {
        if scope != self.scope || exclusions != self.exclusions { points.removeAll() }
        self.scope = scope
        self.exclusions = exclusions
        points.append(point)
        if points.count > 8 { points.removeFirst(points.count - 8) }
    }

    var previous: Point? { points.count < 2 ? nil : points[points.count - 2] }
    var change: Int64? {
        guard let previous, let current = points.last else { return nil }
        return current.junk.size - previous.junk.size
    }
    var headlineChange: Int64? { hasGaps ? nil : change }
    var hasGaps: Bool { points.suffix(2).contains { $0.partial } }
    static func label(_ delta: Int64) -> String {
        if delta == 0 { return "No change" }
        return (delta > 0 ? "+" : "−") + bytes(abs(delta))
    }
}

extension Statistics {
    func cleanupSize(for kind: Kind?) -> Int64 {
        guard let kind else { return pages[.cleanup]?.size ?? 0 }
        return kinds[kind]?.size ?? 0
    }
}
