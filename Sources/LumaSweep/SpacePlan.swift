import Foundation

/// Decimal GB, like Finder. Keep the measured answer independent of any
/// pre-scan estimate, even when a user has selected enough files to cover it.
struct SpacePlan {
    static let reserves = [0, 5, 10, 20, 30, 50, 100]
    let disk: Disk
    let project: Int64
    let reserve: Int64
    let estimate: Int64
    var required: Int64 { project + reserve }
    var fitsVolume: Bool { required <= disk.total }
    var shortfall: Int64 { max(0, required - disk.free) }
    var remainingGap: Int64 { max(0, shortfall - estimate) }
    var surplus: Int64 { max(0, disk.free - required) }

    var headline: String {
        if !fitsVolume { return "Larger than this disk" }
        if shortfall > 0 { return "\(bytes(shortfall)) more needed" }
        if surplus == 0 { return "Exact fit" }
        return "Fits with \(bytes(surplus)) to spare"
    }

    // Accept up to two decimal places and no grouping. Never guess whether
    // a pasted number like 1,000 means one or one thousand GB.
    static func parseGB(_ text: String) -> Int64? {
        let number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard number.count <= 10 else { return nil }
        let parts = number.split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard parts.count <= 2, parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let whole = Int64(parts[0]), whole <= 1_000_000 else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard fraction.count <= 2, let hundredths = Int64((fraction + "00").prefix(2)) else { return nil }
        let amount = whole * 1_000_000_000 + hundredths * 10_000_000
        return (1...1_000_000_000_000_000).contains(amount) ? amount : nil
    }

    init?(disk: Disk?, size: String, reserveGB: Int, selection: Summary) {
        guard let disk, disk.total > 0, (0...disk.total).contains(disk.free),
              let amount = Self.parseGB(size), Self.reserves.contains(reserveGB) else { return nil }
        self.disk = disk
        project = amount
        reserve = Int64(reserveGB) * 1_000_000_000
        estimate = min(disk.used, max(0, selection.estimate))
    }
}
