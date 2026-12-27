import Foundation

/// During DFS most consecutive files have the same parent. Aggregate siblings in
/// one pass so updating ancestors costs O(directory transitions × tree depth).
/// File details stay bounded. Folder totals also count files over the detail cap.
struct ScanMap {
    private var index: SpaceIndex
    private let enabled: Bool
    private var directory = ""
    private var root = ""
    private var bytes: Int64 = 0
    private var files = 0

    init(_ initial: SpaceIndex = SpaceIndex(), enabled: Bool = true) {
        self.index = initial
        self.enabled = enabled
    }

    mutating func add(_ file: String, in parent: String, size: Int64, root area: String) {
        guard enabled, size > 0, index.nodes[file] == nil else { return }
        if directory != parent || area != root {
            guard parent == area || parent.hasPrefix(area + "/") else { return }
            flush()
            directory = parent
            root = area
            register(parent)
        }
        bytes += size
        files += 1
        guard index.nodes.count < index.limit, index.nodes[parent] != nil else {
            index.limited = true
            return
        }
        index.nodes[file] = SpaceNode(path:file,directory:false,size:size,files:1)
        index.parents[file] = parent
        index.children[parent,default:[]].append(file)
    }

    private mutating func register(_ path: String) {
        if index.nodes[path] != nil { return }
        let parent = path == root ? "" : (path as NSString).deletingLastPathComponent
        if !parent.isEmpty, parent != path { register(parent) }
        guard index.nodes.count < index.limit || path == root else {
            index.limited = true
            return
        }
        index.nodes[path] = SpaceNode(path:path,directory:true,size:0,files:0)
        index.parents[path] = parent
        index.children[parent,default:[]].append(path)
    }

    private mutating func flush() {
        guard files > 0 else { return }
        index.total += bytes
        var path = directory
        while !path.isEmpty {
            if let parent = index.parents[path] {
                index.nodes[path]?.size += bytes
                index.nodes[path]?.files += files
                path = parent
            } else {
                // This directory had no room in the detail index. Continue up
                // the path to keep the visible ancestor totals accurate.
                let parent = (path as NSString).deletingLastPathComponent
                if parent == path { break }
                path = parent
            }
        }
        bytes = 0
        files = 0
    }

    mutating func finish() -> SpaceIndex {
        flush()
        let result = index
        index = SpaceIndex()
        directory = ""
        root = ""
        return result
    }
}
