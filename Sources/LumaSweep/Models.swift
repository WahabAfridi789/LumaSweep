import Foundation
import Darwin

private let byteLabels: NSCache<NSNumber,NSString> = {
    let cache = NSCache<NSNumber,NSString>()
    cache.countLimit = 2048
    return cache
}()

func bytes(_ value: Int64) -> String {
    if value == 0 { return "0 bytes" }
    let key = NSNumber(value:value)
    if let known = byteLabels.object(forKey:key) { return known as String }
    let label = ByteCountFormatter.string(fromByteCount:value,countStyle:.file)
    byteLabels.setObject(label as NSString,forKey:key)
    return label
}

func countLabel(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
    "\(count.formatted()) \(count == 1 ? singular : (plural ?? singular + "s"))"
}

struct Disk {
    let total, free: Int64
    var used: Int64 { total - free }
    var fraction: Double { Double(used) / Double(max(1, total)) }

    static func read(home: String = NSHomeDirectory()) throws -> Disk {
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: home)
        guard let total = (attributes[.systemSize] as? NSNumber)?.int64Value,
              let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value,
              total > 0, free >= 0, free <= total else {
            throw SweepError("macOS did not return valid disk capacity values.")
        }
        return Disk(total: total, free: free)
    }
}

struct SweepError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Kind: String, CaseIterable, Identifiable {
    case cache = "User Cache Files", logs = "User Log Files", temp = "Temporary Files"
    case machineCache = "System Cache Files", machineLog = "System Log Files"
    case builds = "Derived Data", modules = "Xcode Caches", generated = "Old Build Files"
    case languages = "Language Files", backups = "Device Backups", archives = "Xcode Archives"
    case broken = "Broken Preferences", support = "Orphaned App Data", damagedAgent = "Broken Login Items"
    case duplicate = "Duplicates", similar = "Similar Images"
    case leftover = "App leftovers", installer = "Installers", large = "Large files"
    case old = "Old files", both = "Large & old", agent = "Launch agents"
    var id: Self { self }
    var personal: Bool { [.installer, .large, .old, .both, .duplicate, .similar].contains(self) }
    var routine: Bool { [.cache, .logs, .temp].contains(self) }
    var locked: Bool { !personal && !routine && self != .generated }
    var symbol: String {
        switch self {
        case .cache: return "externaldrive.fill"
        case .logs: return "doc.text.fill"
        case .temp: return "clock.arrow.circlepath"
        case .leftover: return "square.stack.3d.up.fill"
        case .installer: return "shippingbox.fill"
        case .large, .both: return "doc.zipper"
        case .old: return "calendar"
        case .agent: return "power"
        case .broken, .damagedAgent: return "exclamationmark.triangle.fill"
        case .support: return "archivebox.fill"
        case .duplicate: return "doc.on.doc.fill"
        case .similar: return "photo.stack.fill"
        case .machineCache: return "internaldrive.fill"
        case .machineLog: return "doc.text.magnifyingglass"
        case .builds, .generated, .modules: return "hammer.fill"
        case .backups: return "iphone"
        case .archives: return "archivebox.fill"
        case .languages: return "globe"
        }
    }
}

struct HomeLayout: Equatable {
    let home: String
    var caches: String { home + "/Library/Caches" }
    var logs: String { home + "/Library/Logs" }
    var preferences: String { home + "/Library/Preferences" }
    var agents: String { home + "/Library/LaunchAgents" }

    // Tests use synthetic machine roots and never inspect the actual system.
    var systemRoot: String? = nil
    var machine: String { systemRoot ?? home + "/FixtureSystem" }
    var developer: String { home + "/Library/Developer/Xcode" }
    var derived: String { developer + "/DerivedData" }
    var xcache: String { caches + "/com.apple.dt.Xcode" }
    var support: String { home + "/Library/Application Support" }
    var backup: String { support + "/MobileSync/Backup" }
    static var current: HomeLayout { HomeLayout(home: NSHomeDirectory(), systemRoot: "") }
}

struct Criteria: Equatable {
    var folder: String?
    var megabytes = 100
    var days = 180
    var deep = true
    var compare = true
    var minimumKB = 100
    var wideMap = false
}

struct Fingerprint: Equatable {
    let inode: ino_t
    let size, allocated: Int64
    let modified, changed: Int
    let modifiedNS, changedNS: Int
    let device: dev_t
    let flags: UInt32
    let uid: uid_t
    let mode: mode_t
    let links: UInt16
    var date: Date { Date(timeIntervalSince1970: Double(modified)) }
    var directory: Bool { mode & S_IFMT == S_IFDIR }
    var regular: Bool { mode & S_IFMT == S_IFREG }
    var restricted: Bool {
        let mask: UInt32 = UInt32(UF_IMMUTABLE | UF_APPEND | UF_HIDDEN | UF_DATAVAULT)
            | UInt32(SF_IMMUTABLE | SF_APPEND | SF_RESTRICTED | SF_NOUNLINK | SF_DATALESS)
        return flags & mask != 0
    }
    init(_ st: stat) {
        device = st.st_dev
        inode = st.st_ino
        size = st.st_size
        allocated = max(0, st.st_blocks) * 512
        modified = st.st_mtimespec.tv_sec
        modifiedNS = st.st_mtimespec.tv_nsec
        changed = st.st_ctimespec.tv_sec
        changedNS = st.st_ctimespec.tv_nsec
        flags = st.st_flags
        mode = st.st_mode
        uid = st.st_uid
        links = st.st_nlink
    }
}

struct Entry: Identifiable, Equatable {
    let path: String
    let kind: Kind
    let reason: String
    let stamp: Fingerprint
    let parent: ino_t
    var measured: Int64? = nil
    var match: MatchLink? = nil
    var primary: Kind? = nil
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    func group(in layout: HomeLayout) -> String? {
        guard kind.routine else { return nil }
        let root = kind == .logs ? layout.logs : layout.caches
        let relative = path.dropFirst(root.count + 1)
        guard let slash = relative.firstIndex(of: "/") else { return root }
        return root + "/" + relative[..<slash]
    }
    var size: Int64 { measured ?? stamp.size }
    var selectable: Bool { !kind.locked && match?.keep != true && !stamp.directory }
    var estimated: Int64 { min(stamp.size, stamp.allocated) }
}

struct Notice: Identifiable {
    let id = UUID()
    let path, message: String
}

struct Report {
    var items: [Entry] = []
    var issues: [Notice] = []
    var problemCount = 0
    var visited = 0
    var omitted = 0
    var omittedRoutineCount = 0
    var omittedRoutineBytes: Int64 = 0
    var omittedRoutineEstimate: Int64 = 0
    var completed = Date()
    var space = SpaceIndex()
    var clusters: [Cluster] = []

    mutating func warn(_ path: String, _ message: String, limit: Int = 150) {
        problemCount += 1
        if issues.count < limit { issues.append(Notice(path: path, message: message)) }
    }
}

struct Selection {
    private(set) var selected: Set<String> = []
    private(set) var exclusions: Set<String> = []
    private(set) var exclusionVersion: UInt64 = 0
    private(set) var totals = Summary()
    private(set) var byKind = [Kind:Int]()
    private(set) var byGroup = [String:Int]()

    init(exclusions: Set<String> = []) {
        self.exclusions = exclusions
        if !exclusions.isEmpty { exclusionVersion = 1 }
    }

    private mutating func check(_ file: Entry, _ include: Bool) {
        guard file.selectable, !exclusions.contains(file.id) else { return }
        let delta = include ? 1 : -1
        if include {
            guard selected.insert(file.id).inserted else { return }
        } else {
            guard selected.remove(file.id) != nil else { return }
        }
        totals.add(file, delta)
        byKind[file.kind,default:0] += delta
        if let link = file.match {
            byGroup[file.kind.rawValue + link.anchor,default:0] += delta
        }
    }
    mutating func toggle(_ file: Entry) { check(file, !selected.contains(file.id)) }
    mutating func bulk(_ files: [Entry], include: Bool) {
        for file in files where file.kind.routine { check(file,include) }
    }
    mutating func exclude(_ file: Entry) {
        check(file,false)
        if exclusions.insert(file.id).inserted { exclusionVersion &+= 1 }
    }
    mutating func allow(_ id: String) {
        if exclusions.remove(id) != nil { exclusionVersion &+= 1 }
    }
    mutating func clear() {
        selected.removeAll()
        totals = Summary()
        byKind.removeAll()
        byGroup.removeAll()
    }
    func plan(_ files: [Entry]) -> Plan {
        Plan(items: files.filter { selected.contains($0.id) && !exclusions.contains($0.id) && $0.selectable })
    }
}

struct Plan {
    let items: [Entry]
    let estimate: Int64
    let personalCount: Int
    let logicalSize: Int64
    init(items: [Entry]) {
        self.items = items
        estimate = items.reduce(0) { $0 + $1.estimated }
        personalCount = items.lazy.filter { $0.kind.personal }.count
        logicalSize = items.reduce(0) { $0 + $1.size }
    }
    var paths: Set<String> { Set(items.map(\.id)) }
}

struct Outcome {
    var moved: [Entry] = []
    var failures: [Notice] = []
    var stopped = false
}
