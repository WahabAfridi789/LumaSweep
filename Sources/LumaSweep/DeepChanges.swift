import Foundation

/// Compares allocated file bytes by path while both maps are already available.
/// Only a bounded ranking and counters survive. Neither snapshot is retained.
struct DeepChanges {
    typealias Change = FolderChanges.Change
    static let limit = 1_000
    private(set) var rows: [Change] = []
    private(set) var growth: Int64 = 0
    private(set) var reduction: Int64 = 0
    private(set) var count = 0
    private(set) var traversedEntries = 0
    private(set) var incomplete = false

    private static let excluded: MapFlags = [.unavailable, .otherVolume, .countedElsewhere, .multipleLinks,
                                             .placeholder, .link, .specialFile]

    // The map holds at most UInt32.max records, so this sentinel is never an index.
    private struct Pair {
        let prior: UInt32
        let current: UInt32
    }

    // Small directories can validate all pairs without allocating a hash
    // table or decoding the common case of byte-identical names.
    private static func unique(_ map: StorageMap, _ range: Range<Int>) throws -> Bool {
        if range.count > 3 { return try NameIndex(map, range) != nil }
        if range.count < 2 { return true }
        for i in range {
            for j in range.lowerBound..<i {
                if map.sameName(map.record(at: i), as: map.record(at: j), in: map) { return false }
            }
        }
        return true
    }

    private struct Frame {
        let children: [Pair]
        var next = 0
    }

    /// An open-addressed name index stores only record numbers. Hash collisions
    /// are resolved by comparing the original names, including Unicode equivalence.
    private struct NameIndex {
        let slots: [UInt32]

        init?(_ map: StorageMap, _ range: Range<Int>) throws {
            var table = [UInt32](repeating: .max, count: range.count + range.count / 2 + 1)
            for i in range {
                if i % 1024 == 0 { try Task.checkCancellation() }
                let entry = map.record(at: i)
                var slot = Int(UInt(bitPattern: map.name(entry).hashValue) % UInt(table.count))
                while table[slot] != .max {
                    if map.sameName(entry, as: map.record(at: Int(table[slot])), in: map) { return nil }
                    slot = slot + 1 == table.count ? 0 : slot + 1
                }
                table[slot] = UInt32(i)
            }
            slots = table
        }

        func match(_ entry: StorageMap.Record, in current: StorageMap, against prior: StorageMap) -> Int? {
            var slot = Int(UInt(bitPattern: current.name(entry).hashValue) % UInt(slots.count))
            while slots[slot] != .max {
                let index = Int(slots[slot])
                if current.sameName(entry, as: prior.record(at: index), in: prior) { return index }
                slot = slot + 1 == slots.count ? 0 : slot + 1
            }
            return nil
        }
    }

    /// Validate both sibling sets before reporting anything. Visit in map order,
    /// independent of hash randomization. No index lives across a descent.
    static func forEachPair(_ before: StorageMap, _ after: StorageMap, old: Range<Int>, new: Range<Int>,
                            _ visit: (Int?, Int?) throws -> Void) throws -> Bool {
        try Task.checkCancellation()
        guard old.lowerBound >= 0, old.upperBound <= before.count,
              new.lowerBound >= 0, new.upperBound <= after.count else { return false }
        if old.isEmpty || new.isEmpty {
            let range = old.isEmpty ? new : old
            guard try unique(old.isEmpty ? after : before, range) else { return false }
            for i in range {
                if i % 1024 == 0 { try Task.checkCancellation() }
                try visit(old.isEmpty ? nil : i, new.isEmpty ? nil : i)
            }
            return true
        }

        // Most unchanged directories retain their allocation-sorted order.
        // Validate uniqueness just once when every name still lines up.
        var aligned = old.count == new.count
        if aligned {
            for (i, j) in zip(old, new) {
                if i % 1024 == 0 { try Task.checkCancellation() }
                if !before.sameName(before.record(at: i), as: after.record(at: j), in: after) {
                    aligned = false
                    break
                }
            }
        }
        if aligned {
            guard try unique(before, old) else { return false }
            for (i, j) in zip(old, new) {
                if i % 1024 == 0 { try Task.checkCancellation() }
                try visit(i, j)
            }
            return true
        }

        guard try unique(after, new) else { return false }
        if old.count <= 3 && new.count <= 3 {
            guard try unique(before, old) else { return false }
            var matched: UInt8 = 0
            for j in new {
                let entry = after.record(at: j)
                let i = old.first { after.sameName(entry, as: before.record(at: $0), in: before) }
                if let i { matched |= 1 << (i - old.lowerBound) }
                try visit(i, j)
            }
            for i in old where matched & (1 << (i - old.lowerBound)) == 0 {
                try visit(i, nil)
            }
            return true
        }
        guard let index = try NameIndex(before, old) else { return false }
        var matched = [Bool](repeating: false, count: old.count)
        for j in new {
            if j % 1024 == 0 { try Task.checkCancellation() }
            let i = index.match(after.record(at: j), in: after, against: before)
            if let i { matched[i - old.lowerBound] = true }
            try visit(i, j)
        }
        for i in old {
            if i % 1024 == 0 { try Task.checkCancellation() }
            if !matched[i - old.lowerBound] { try visit(i, nil) }
        }
        return true
    }

    static func compare(_ before: StorageMap, _ after: StorageMap,
                        left: SpaceNode, right: SpaceNode, partial: Bool) throws -> Self {
        try Task.checkCancellation()
        var result = Self(incomplete: partial)
        var pacing = MapPacing()
        var nextYield = 16_384
        let pace = !Thread.isMainThread
        guard left.flags.union(right.flags).isDisjoint(with: excluded) else {
            result.incomplete = true
            return result
        }
        var old = left.range, new = right.range
        var partialFolder = partial
        var stack = [Frame]()
        var components = [left.path]
        while true {
            var directories = [Pair]()
            var prefix: String?
            result.traversedEntries += old.count + new.count
            if pace && result.traversedEntries >= nextYield {
                pacing.yieldIfBusy()
                nextYield = result.traversedEntries + 16_384
            }
            let valid = try forEachPair(before, after, old: old, new: new) { i, j in
                // An absent path is meaningful only in a completely measured folder.
                if partialFolder && (i == nil || j == nil) { return }
                let a = i.map(before.record(at:))
                let b = j.map(after.record(at:))
                let flags = (a?.flags ?? []).union(b?.flags ?? [])
                guard flags.isDisjoint(with: excluded),
                      a == nil || b == nil || a?.flags.contains(.directory) == b?.flags.contains(.directory) else {
                    result.incomplete = true
                    return
                }
                if flags.contains(.partial) { result.incomplete = true }
                if flags.contains(.directory) {
                    // Equal directory totals may hide offsetting changes below.
                    if a?.count ?? 0 > 0 || b?.count ?? 0 > 0 {
                        directories.append(Pair(prior: i.map { UInt32($0) } ?? .max,
                                                current: j.map { UInt32($0) } ?? .max))
                    }
                } else if !flags.contains(.partial), (a?.allocated ?? 0) != (b?.allocated ?? 0) {
                    result.record(previous: a?.allocated, current: b?.allocated) {
                        if prefix == nil { prefix = components.joined(separator: "/") + "/" }
                        return prefix! + (b.map(after.name) ?? before.name(a!))
                    }
                }
            }
            if !valid { result.incomplete = true }

            // Keep only pending directory indices and one component per level.
            // No recursive calls or full parent paths accumulating down the stack.
            if !directories.isEmpty { stack.append(Frame(children: directories)) }
            while let frame = stack.last, frame.next == frame.children.count {
                stack.removeLast()
            }
            guard let top = stack.indices.last else { break }
            let child = stack[top].children[stack[top].next]
            stack[top].next += 1
            let a = child.prior == .max ? nil : before.record(at: Int(child.prior))
            let b = child.current == .max ? nil : after.record(at: Int(child.current))
            components.removeLast(components.count - stack.count)
            components.append(b.map(after.name) ?? before.name(a!))
            old = a?.children ?? 0..<0
            new = b?.children ?? 0..<0
            partialFolder = a?.flags.contains(.partial) == true || b?.flags.contains(.partial) == true
        }
        result.trim()
        try Task.checkCancellation()
        return result
    }

    private static func ranksFirst(_ a: Change, _ b: Change) -> Bool {
        abs(a.delta) == abs(b.delta) ? a.path < b.path : abs(a.delta) > abs(b.delta)
    }

    private mutating func record(previous: Int64?, current: Int64?, path: () -> String) {
        count += 1
        let delta = (current ?? 0) - (previous ?? 0)
        let (sum, overflow) = (delta > 0 ? growth : reduction).addingReportingOverflow(abs(delta))
        if overflow { incomplete = true }
        if delta > 0 { growth = overflow ? .max : sum }
        else { reduction = overflow ? .max : sum }

        // Only expand a full path if this file might enter the ranking. Ties
        // still compare by path, independent of the order of the input maps.
        if rows.count >= Self.limit && abs(delta) < abs(rows[Self.limit - 1].delta) { return }
        let change = Change(path: path(), directory: false, previous: previous, current: current)
        if rows.count >= Self.limit && !Self.ranksFirst(change, rows[Self.limit - 1]) { return }
        rows.append(change)
        if rows.count == Self.limit || rows.count == Self.limit * 2 { trim() }
    }

    private mutating func trim() {
        rows.sort(by: Self.ranksFirst)
        if rows.count > Self.limit { rows.removeLast(rows.count - Self.limit) }
    }
}

private extension StorageMap.Record {
    var children: Range<Int> { Int(first)..<(Int(first) + Int(count)) }
}
