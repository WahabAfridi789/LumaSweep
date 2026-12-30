import Darwin
import Foundation

struct Summary: Equatable {
    var count = 0
    var size: Int64 = 0
    var estimate: Int64 = 0

    mutating func add(_ item: Entry, _ sign: Int = 1) {
        count += sign
        size += Int64(sign) * item.size
        if item.selectable { estimate += Int64(sign) * item.estimated }
    }
}

struct Statistics {
    var pages = [Page:Summary]()
    var kinds = [Kind:Summary]()
    mutating func record(_ item: Entry, _ direction: Int = 1) {
        let page = Catalog.pages[item.kind]!
        // The headline includes only actionable junk, never an enclosing Xcode folder.
        if page != .cleanup || item.selectable {
            pages[page,default:Summary()].add(item,direction)
        }
        kinds[item.kind,default:Summary()].add(item,direction)
        if let primary = item.primary, primary != item.kind {
            kinds[primary,default:Summary()].add(item,direction)
        }
    }
}

struct Family: Identifiable {
    let id: String
    let files: [Entry]
    let size: Int64
    let selectableCount: Int
    // Never a display row, thumbnail source, search hit or cleanup candidate.
    let excludedReference: Entry?

    init(id: String, files: [Entry], excludedReference: Entry? = nil) {
        self.id = id
        self.files = files
        self.excludedReference = excludedReference
        size = files.reduce(0) { $0 + $1.size }
        selectableCount = files.reduce(0) { $0 + ($1.selectable ? 1 : 0) }
    }
}

struct FileQuery: Equatable {
    let page: Page
    let kind: Kind?
    let folder: String?
    let order: Order
    let text: String
    // A nil category usually means the whole page. The combined large/old
    // view is narrower, excluding installers and comparison-only matches.
    var largeOrOldOnly = false
    var fileType: ClutterType = .all
    var filtersType: Bool {
        page == .files && (largeOrOldOnly || kind?.largeOrOld == true) && fileType != .all
    }
}

typealias FolderTotal = (key:String,value:Int64)
struct RowSet {
    var indices: [Int] = []
    var folders: [FolderTotal] = []
    var size: Int64 = 0

    mutating func append(_ index: Int, size: Int64) {
        indices.append(index)
        self.size += size
    }
}

// Immutable, constructed on the scan worker before a single publication to the UI.
// Row identifiers are offsets in this report only. UI tasks are keyed by report UUID.
final class Catalog: @unchecked Sendable {
    static let pages = Dictionary(uniqueKeysWithValues:Page.allCases.flatMap { page in page.kinds.map { ($0,page) } })
    let id = UUID()
    let report: Report
    private(set) var stats = Statistics()
    private var offsets = [String:Int]()
    private var perKind = [Kind:RowSet]()
    private var perPage = [Page:RowSet]()
    private var largeOrOld = RowSet()
    private var folders = [String?]()
    private var clusters = [Kind:[Family]]()

    init(_ source: Report, layout: HomeLayout) {
        var prepared = source
        // Keep one order per folder in the published snapshot. Sort small
        // (path, size) pairs instead of materializing a SpaceNode for every file.
        for (path, children) in source.space.children where children.count > 1 {
            if Task.isCancelled { break }
            var rows = children.compactMap { child in
                source.space.nodes[child].map { (path: child, size: $0.size) }
            }
            rows.sort { $0.size == $1.size ? $0.path < $1.path : $0.size > $1.size }
            prepared.space.children[path] = rows.map(\.path)
        }
        report = prepared
        if Task.isCancelled { return }
        var sharedFolders = Set<String>()
        offsets.reserveCapacity(source.items.count)
        var sums = [Kind:[String:Int64]]()
        for (i,item) in source.items.enumerated() {
            if i % 1024 == 0 && Task.isCancelled { return }
            // Keep lookups, display rows and cleanup plans on the same record.
            guard offsets[item.path] == nil else { continue }
            offsets[item.path] = i
            stats.record(item)
            perPage[Self.pages[item.kind]!,default:RowSet()].append(i, size:item.size)
            perKind[item.kind,default:RowSet()].append(i, size:item.size)
            if let k = item.primary, k != item.kind { perKind[k,default:RowSet()].append(i, size:item.size) }
            if item.kind.largeOrOld || item.primary?.largeOrOld == true {
                largeOrOld.append(i, size:item.size)
            }
            if let folder = item.group(in:layout) {
                if folders.isEmpty { folders = Array(repeating: nil, count: source.items.count) }
                let canonical = sharedFolders.insert(folder).memberAfterInsert
                folders[i] = canonical
                sums[item.kind,default:[:]][canonical,default:0] += item.size
            }
        }
        for (kind,map) in sums {
            perKind[kind]?.folders = Self.ordered(map)
        }
        if let all = perPage[.cleanup]?.indices {
            perPage[.cleanup]?.folders = grouped(all)
        }
        for cluster in source.clusters where !cluster.paths.isEmpty {
            if Task.isCancelled { return }
            let files = cluster.paths.compactMap { entry($0) }
            guard files.count > 1, files[0].id == cluster.paths[0], files[0].match?.keep == true else { continue }
            clusters[cluster.kind,default:[]].append(Family(id:cluster.id, files:files))
        }
        for k in [Kind.duplicate,.similar] {
            clusters[k]?.sort { $0.size == $1.size ? $0.id < $1.id : $0.size > $1.size }
        }
    }

    // Large snapshots own many small allocations. Drop the last reference
    // off the UI thread, then let malloc return unused pages to macOS after
    // the old views have unmounted. Never purge a live report or run a timer.
    private static let retirement = DispatchQueue(label: "LumaSweep.catalog-retirement", qos: .utility)
    func retire() {
        Self.retirement.async { withExtendedLifetime(self) {} }
        if report.items.count >= 10_000 || report.space.nodes.count >= 10_000
            || (report.space.storage?.count ?? 0) >= 10_000 {
            Self.retirement.asyncAfter(deadline: .now() + .milliseconds(150)) {
                malloc_zone_pressure_relief(nil, 0)
            }
        }
    }

    func entry(_ path: String) -> Entry? { offsets[path].map {report.items[$0]} }
    func children(_ path: String) -> [String] { report.space.children[path] ?? [] }
    func statistics(excluding excluded: Set<String>) -> Statistics {
        var result = stats
        for path in excluded {
            if let item = entry(path) { result.record(item,-1) }
        }
        return result
    }
    func plan(for selection: Selection) -> Plan {
        let selected = selection.selected
        if offsets.count == report.items.count, selected.count > report.items.count / 5 {
            return selection.plan(report.items)
        }
        let files = selected.compactMap { offsets[$0] }.sorted().map { report.items[$0] }
        return selection.plan(files)
    }
    private static func ordered(_ map: [String:Int64]) -> [FolderTotal] {
        map.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
    }
    private func grouped(_ indices: [Int]) -> [FolderTotal] {
        guard !folders.isEmpty else { return [] }
        var values = [String:Int64]()
        for i in indices {
            if let folder = folders[i] { values[folder,default:0] += report.items[i].size }
        }
        return Self.ordered(values)
    }

    func base(_ query: FileQuery) -> RowSet {
        if query.page == .files, query.largeOrOldOnly { return largeOrOld }
        if let kind = query.kind { return perKind[kind] ?? RowSet() }
        return perPage[query.page] ?? RowSet()
    }
    func rows(_ query: FileQuery, excluding excluded: Set<String>) throws -> RowSet {
        var result = base(query)
        let text = query.text.trimmingCharacters(in:.whitespacesAndNewlines)
        if !excluded.isEmpty {
            result.indices = try result.indices.filter {
                try Task.checkCancellation()
                return !excluded.contains(report.items[$0].path)
            }
            if !result.folders.isEmpty { result.folders = grouped(result.indices) }
        }
        let byType = query.filtersType
        if byType || query.folder != nil || !text.isEmpty {
            result.indices = try result.indices.filter { index in
                try Task.checkCancellation()
                let path = report.items[index].path
                return (query.folder == nil || (!folders.isEmpty && folders[index] == query.folder))
                    && (!byType || ClutterType.classify(path) == query.fileType)
                    && (text.isEmpty || path.localizedCaseInsensitiveContains(text))
            }
        }
        if byType || query.folder != nil || !text.isEmpty || !excluded.isEmpty {
            result.size = try result.indices.reduce(0) { total, index in
                try Task.checkCancellation()
                return total + report.items[index].size
            }
        }
        switch query.order {
        case .size: break
        case .age:
            try result.indices.sort { a,b in
                try Task.checkCancellation()
                return report.items[a].stamp.modified < report.items[b].stamp.modified
            }
        case .name:
            var names = try result.indices.map { i -> (Int,String) in
                try Task.checkCancellation()
                return (i, report.items[i].name)
            }
            try names.sort {
                try Task.checkCancellation()
                return $0.1.localizedStandardCompare($1.1) == .orderedAscending
            }
            result.indices = names.map { $0.0 }
        }
        return result
    }
    func families(_ kind: Kind, text: String = "", order: Order = .size, excluding excluded: Set<String> = []) throws -> [Family] {
        var result = clusters[kind] ?? []
        if !text.isEmpty || !excluded.isEmpty {
            result = try result.compactMap { group in
                try Task.checkCancellation()
                let reference = group.files[0]
                let hidden = excluded.contains(reference.id)
                let files = try group.files.filter {
                    try Task.checkCancellation()
                    return !excluded.contains($0.id)
                }
                // Preserve the original reference identity. Never promote a copy
                // or include an excluded path in the group's byte count.
                guard files.count > 1 || (hidden && files.first?.selectable == true) else { return nil }
                guard text.isEmpty || files.contains(where:{$0.path.localizedCaseInsensitiveContains(text)}) else { return nil }
                return Family(id:group.id, files:files, excludedReference:hidden ? reference : nil)
            }
        }
        if order == .size && excluded.isEmpty { return result }
        try result.sort { a,b in
            try Task.checkCancellation()
            switch order {
            case .size: return a.size == b.size ? a.id < b.id : a.size > b.size
            case .name: return a.files[0].name.localizedStandardCompare(b.files[0].name) == .orderedAscending
            case .age: return a.files[0].stamp.modified < b.files[0].stamp.modified
            }
        }
        return result
    }
}

// Both map sources page and search at one level. A full home scan constructs
// at most 14 paths per displayed page, regardless of the number of descendants.
struct LensRows {
    let parent: SpaceNode
    let catalog: Catalog
    let count: Int
    private let paths: [String]
    init(_ catalog: Catalog, parent: SpaceNode) {
        self.parent = parent
        self.catalog = catalog
        paths = catalog.children(parent.path)
        count = catalog.report.space.storage == nil ? paths.count : parent.range.count
    }
    func node(_ i: Int) -> SpaceNode? {
        guard i >= 0, i < count else { return nil }
        if let storage = catalog.report.space.storage { return storage.child(i,of:parent) }
        return catalog.report.space.displayNode(paths[i])
    }
    func matching(_ text: String) throws -> [Int] {
        try (0..<count).filter { i in
            try Task.checkCancellation()
            return node(i)?.name.localizedCaseInsensitiveContains(text) == true
        }
    }
}
