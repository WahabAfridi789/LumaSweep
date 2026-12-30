import Foundation

/// One level of a dedicated folder map. No old tree or file contents survive a rescan.
struct FolderChanges {
    static let limit = 10_000

    struct Change: Identifiable {
        let path: String
        let directory: Bool
        let previous: Int64?
        let current: Int64?
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
        var delta: Int64 { (current ?? 0) - (previous ?? 0) }
    }

    let root: String
    let since: Date
    let until: Date
    let rows: [Change]
    let incomplete: Bool
    let tooLarge: Bool

    enum Filter: String, CaseIterable {
        case all = "All changes", grew = "Grew", shrank = "Shrank"
    }

    func filtered(_ filter: Filter, matching query: String) -> [Change] {
        if filter == .all && query.isEmpty { return rows }
        return rows.filter {
            (filter == .all || (filter == .grew ? $0.delta > 0 : $0.delta < 0)) &&
            (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
    }

    static func compare(_ old: Report, _ new: Report, root: String) throws -> FolderChanges? {
        try Task.checkCancellation()
        guard let before = old.space.storage, let after = new.space.storage,
              before.root.range.count == 1, after.root.range.count == 1,
              let left = before.child(0, of: before.root), let right = after.child(0, of: after.root),
              left.path == root, right.path == root, left.directory, right.directory else { return nil }

        // If the directory was only partly readable, an absent entry could just be hidden.
        let partial = left.flags.contains(.partial) || right.flags.contains(.partial)
            || old.problemCount > 0 || new.problemCount > 0 || old.omitted > 0 || new.omitted > 0
        let tooLarge = max(left.range.count, right.range.count) > limit
        var incomplete = partial
        var changes: [Change] = []
        if !tooLarge {
            var unmatched = [String: SpaceNode]()
            for i in 0..<left.range.count {
                try Task.checkCancellation()
                guard let child = before.child(i, of: left),
                      unmatched.updateValue(child, forKey: child.path) == nil else { return nil }
            }
            let unreliable: MapFlags = [.partial, .unavailable, .otherVolume, .countedElsewhere, .placeholder, .link]
            var visited = Set<String>()
            for i in 0..<right.range.count {
                try Task.checkCancellation()
                guard let child = after.child(i, of: right), visited.insert(child.path).inserted else { return nil }
                let prior = unmatched.removeValue(forKey: child.path)
                guard child.flags.isDisjoint(with: unreliable),
                      prior?.flags.isDisjoint(with: unreliable) != false,
                      prior == nil || prior?.directory == child.directory else {
                    incomplete = true
                    continue
                }
                if prior == nil && partial { continue }
                if prior?.size != child.size {
                    changes.append(Change(path: child.path, directory: child.directory,
                                          previous: prior?.size, current: child.size))
                }
            }
            if !partial {
                for row in unmatched.values {
                    guard row.flags.isDisjoint(with: unreliable) else { incomplete = true; continue }
                    changes.append(Change(path: row.path, directory: row.directory, previous: row.size, current: nil))
                }
            }
            changes.sort {
                abs($0.delta) == abs($1.delta) ? $0.path < $1.path : abs($0.delta) > abs($1.delta)
            }
        }
        try Task.checkCancellation()
        return FolderChanges(root: root, since: old.completed, until: new.completed,
                             rows: changes, incomplete: incomplete, tooLarge: tooLarge)
    }
}
