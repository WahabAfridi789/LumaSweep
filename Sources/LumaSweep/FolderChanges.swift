import Foundation

/// A folder overview and optional file-level changes. No old tree or file contents survive a rescan.
struct FolderChanges {
    // Cap retained display rows only. Every comparable sibling contributes.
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
    let totalChanges: Int
    var deep: DeepChanges? = nil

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

    static func compare(_ old: Report, _ new: Report, root: String, includeDeep: Bool = false) throws -> FolderChanges? {
        try Task.checkCancellation()
        guard let before = old.space.storage, let after = new.space.storage,
              before.root.range.count == 1, after.root.range.count == 1,
              let left = before.child(0, of: before.root), let right = after.child(0, of: after.root),
              left.path == root, right.path == root, left.directory, right.directory else { return nil }

        // A directory may have been replaced at the same path between scans.
        guard before.folderIdentity == after.folderIdentity else {
            return FolderChanges(root: root, since: old.completed, until: new.completed,
                                 rows: [], incomplete: true, totalChanges: 0,
                                 deep: includeDeep ? DeepChanges(incomplete: true) : nil)
        }

        // If the directory was only partly readable, an absent entry could just be hidden.
        let partial = left.flags.contains(.partial) || right.flags.contains(.partial)
            || old.problemCount > 0 || new.problemCount > 0 || old.omitted > 0 || new.omitted > 0
        var incomplete = partial
        var changes: [Change] = []
        var totalChanges = 0
        let unreliable: MapFlags = [.partial, .unavailable, .otherVolume, .countedElsewhere, .placeholder, .link,
                                    .multipleLinks, .containsMultipleLinks, .specialFile]
        func trim() {
            changes.sort { abs($0.delta) == abs($1.delta) ? $0.path < $1.path : abs($0.delta) > abs($1.delta) }
            if changes.count > limit { changes.removeLast(changes.count - limit) }
        }
        let valid = try DeepChanges.forEachPair(before, after, old: left.range, new: right.range) { i, j in
            let a = i.map(before.record(at:))
            let b = j.map(after.record(at:))
            let flags = (a?.flags ?? []).union(b?.flags ?? [])
            guard flags.isDisjoint(with: unreliable),
                  a == nil || b == nil || a?.flags.contains(.directory) == b?.flags.contains(.directory) else {
                incomplete = true
                return
            }
            if partial && (a == nil || b == nil) { return }
            guard a?.allocated != b?.allocated else { return }
            totalChanges += 1
            let delta = (b?.allocated ?? 0) - (a?.allocated ?? 0)
            if changes.count >= limit && abs(delta) < abs(changes[limit - 1].delta) { return }
            let name = b.map(after.name) ?? before.name(a!)
            changes.append(Change(path: root + "/" + name, directory: flags.contains(.directory),
                                  previous: a?.allocated, current: b?.allocated))
            if changes.count == limit || changes.count == limit * 2 { trim() }
        }
        guard valid else { return nil }
        trim()
        try Task.checkCancellation()
        let deep = includeDeep ? try DeepChanges.compare(before, after, left: left, right: right, partial: partial) : nil
        return FolderChanges(root: root, since: old.completed, until: new.completed,
                             rows: changes, incomplete: incomplete, totalChanges: totalChanges, deep: deep)
    }
}
