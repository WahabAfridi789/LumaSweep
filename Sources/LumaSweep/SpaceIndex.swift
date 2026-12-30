import Foundation

struct SpaceNode: Identifiable {
    let path: String
    var directory: Bool
    var size: Int64
    var files: Int
    // Measured maps use allocated bytes as the primary size. The lightweight
    // cleanup overview has only logical bytes and no compact record range.
    var logical: Int64? = nil
    var range: Range<Int> = 0..<0
    var flags: MapFlags = []
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

// Only the dedicated storage map needs flags, ranges and a second byte count.
// The cleanup overview keeps its parent and totals in a single path lookup.
struct SpaceIndex {
    struct Detail {
        let parent: String
        var size: Int64
        var files: Int
        let directory: Bool
    }
    func displayNode(_ path: String) -> SpaceNode? {
        guard let row = nodes[path] else { return nil }
        return SpaceNode(path: path, directory: row.directory, size: row.size, files: row.files)
    }

    var storage: StorageMap?
    var needsRemap = false
    var nodes: [String: Detail] = [:]
    var children: [String: [String]] = [:]
    var limited = false
    // Only wider-map candidates explicitly observed by its own independent walk.
    var summarizedTargets = Set<String>()
    var limit = 180_000
    var total: Int64 = 0

    mutating func add(_ file: String, size: Int64, root: String) {
        guard size > 0, file.hasPrefix(root + "/"), nodes[file] == nil else { return }
        total += size
        var here = file
        var isFolder = false
        while !here.isEmpty {
            let parent = here == root ? "" : (here as NSString).deletingLastPathComponent
            if nodes[here] != nil {
                nodes[here]!.size += size
                nodes[here]!.files += 1
            } else if nodes.count < limit || here == root {
                nodes[here] = Detail(parent: parent, size: size, files: 1, directory: isFolder)
                children[parent,default:[]].append(here)
            } else { limited = true }
            guard parent != here else { break }
            here = parent
            isFolder = true
        }
    }

    func list(_ path: String) -> [SpaceNode] {
        (children[path] ?? []).compactMap { displayNode($0) }.sorted {
            $0.size == $1.size ? $0.path < $1.path : $0.size > $1.size
        }
    }

    mutating func remove(_ file: String) {
        guard let node = nodes[file], !node.directory else { return }
        total -= node.size
        var path = file
        while let parent = nodes[path]?.parent {
            nodes[path]?.size -= node.size
            nodes[path]?.files -= 1
            if nodes[path]?.files == 0 {
                children[parent]?.removeAll { $0 == path }
                nodes[path] = nil
                children[path] = nil
            }
            path = parent
        }
    }
}

struct Cluster: Identifiable {
    let kind: Kind
    let paths: [String]
    var id: String { kind.rawValue + paths[0] }
}
// Only matched items need a second fingerprint. All copies in a family
// can safely share the same immutable reference and validation metadata.
final class MatchLink: Equatable, Sendable {
    let anchor: String
    let stamp: Fingerprint
    let keep: Bool
    let exact: Bool

    init(anchor: String, stamp: Fingerprint, keep: Bool, exact: Bool) {
        self.anchor = anchor
        self.stamp = stamp
        self.keep = keep
        self.exact = exact
    }

    static func == (lhs: MatchLink, rhs: MatchLink) -> Bool {
        lhs === rhs || (lhs.keep == rhs.keep && lhs.exact == rhs.exact
                         && lhs.anchor == rhs.anchor && lhs.stamp == rhs.stamp)
    }
}

extension Report {
    // Adjust only successful moves. Use the recorded sizes even if a detail leaf
    // was folded into its parent at the map limit. Compact sibling lists once.
    func afterMoving(_ moved: [Entry], policy: Policy) -> Report {
        guard !moved.isEmpty else { return self }
        var updated = self
        var removed = Set<String>()
        var changes = [String: (size:Int64, count:Int)]()
        var generatedDeltas = [String:Int64]()
        for item in moved where removed.insert(item.id).inserted {
            if item.kind == .generated {
                var folder = (item.path as NSString).deletingLastPathComponent
                while !folder.isEmpty && folder != "/" {
                    generatedDeltas[folder,default:0] += item.size
                    folder = (folder as NSString).deletingLastPathComponent
                }
            }
            if policy.criteria.deep && policy.criteria.wideMap && space.nodes[item.path] == nil
                && !space.summarizedTargets.contains(item.path) { continue }
            updated.space.summarizedTargets.remove(item.path)
            var path = item.path
            while !path.isEmpty && path != "/" {
                changes[path,default:(0,0)].size += item.size
                changes[path,default:(0,0)].count += 1
                if let parent = space.nodes[path]?.parent {
                    if parent.isEmpty {
                        updated.space.total = max(0, updated.space.total - item.size)
                        break
                    }
                    path = parent
                } else {
                    path = (path as NSString).deletingLastPathComponent
                }
            }
        }
        var affected = Set<String>()
        for (key,change) in changes {
            guard var node = space.nodes[key] else { continue }
            node.size = max(0, node.size - change.size)
            node.files = max(0, node.files - change.count)
            if node.files == 0 || node.size == 0 {
                updated.space.nodes[key] = nil
                updated.space.children[key] = nil
                affected.insert(node.parent)
            } else { updated.space.nodes[key] = node }
        }
        for parent in affected {
            let remaining = updated.space.children[parent]?.filter { updated.space.nodes[$0] != nil }
            updated.space.children[parent] = remaining
        }
        updated.clusters = clusters.compactMap { group in
            let kept = group.paths.filter { !removed.contains($0) }
            return kept.count < 2 ? nil : Cluster(kind:group.kind,paths:kept)
        }
        let retained = Set(updated.clusters.flatMap(\.paths))
        let exact = Set(updated.clusters.filter { $0.kind == .duplicate }.flatMap(\.paths))
        updated.items = items.compactMap { item in
            guard !removed.contains(item.id) else { return nil }
            if item.match != nil && !retained.contains(item.path) {
                guard let original = item.primary else { return nil }
                return Entry(path:item.path,kind:original,reason:policy.explanation(original),stamp:item.stamp,parent:item.parent)
            }
            if item.kind == .duplicate && item.match?.keep == true && !exact.contains(item.path) {
                // A reference can be shared by an exact and a visual group.
                return Entry(path:item.path,kind:.similar,reason:"Kept as the reference. Similar image structure and color. Review both originals.",
                             stamp:item.stamp,parent:item.parent,match:MatchLink(anchor:item.path,stamp:item.stamp,keep:true,exact:false),primary:item.primary)
            }
            if let total = item.measured, let delta = generatedDeltas[item.path] {
                guard total > delta else { return nil }
                var revised = item
                revised.measured = total - delta
                return revised
            }
            return item
        }.sorted { $0.size == $1.size ? $0.path < $1.path : $0.size > $1.size }
        // Trash can itself be inside the mapped home. Never subtract a
        // logical file size from allocated storage or keep a stale tree.
        if space.storage != nil { updated.space = SpaceIndex(needsRemap:true) }
        return updated
    }
}
