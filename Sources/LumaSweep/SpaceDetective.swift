import Foundation

/// Only fixed, non-overlapping locations may appear in a saved reading.
/// The name or path of an arbitrary item never becomes a preference key.
enum DetectiveSource: String, CaseIterable {
    case downloads = "Downloads", documents = "Documents", desktop = "Desktop"
    case movies = "Movies", music = "Music", pictures = "Pictures", trash = ".Trash"
    case caches = "Library/Caches", support = "Library/Application Support"
    case containers = "Library/Containers", shared = "Library/Group Containers"
    case developer = "Library/Developer", logs = "Library/Logs"
    case mail = "Library/Mail", messages = "Library/Messages"
    case cloud = "Library/CloudStorage", iCloud = "Library/Mobile Documents"
    case npm = ".npm", gradle = ".gradle", cargo = ".cargo"

    var title: String {
        switch self {
        case .caches: return "App caches"
        case .support: return "Application Support"
        case .containers: return "App containers"
        case .shared: return "Shared app data"
        case .developer: return "Developer tools"
        case .logs: return "App logs"
        case .cloud: return "Cloud storage"
        case .iCloud: return "iCloud Drive"
        case .trash: return "Trash"
        case .npm: return "npm"
        case .gradle: return "Gradle"
        case .cargo: return "Rust & Cargo"
        default: return (rawValue as NSString).lastPathComponent
        }
    }

    var advice: String {
        switch self {
        case .downloads: return "Look for old installers and exports. Review individual items in Downloads Organizer."
        case .trash: return "Items in Trash still take space. Review them in Finder and put back anything you need."
        case .caches: return "Apps may rebuild previews and temporary files. Make Room can check for eligible cleanup items."
        case .logs: return "A growing log can point to a recurring app issue. Check the app before reviewing old logs."
        case .support: return "This can include databases, projects and device backups. Manage them in the original app or use Finder for iPhone backups."
        case .containers, .shared: return "Apps store documents and account data here. Review downloads and offline media inside the app."
        case .developer: return "Check Xcode builds, simulators and archives separately. Archives can be the only copy of a release."
        case .npm, .gradle, .cargo: return "Package tools can store caches, settings and credentials together. Review generated files separately."
        case .mail, .messages: return "Attachments can take up space. Review them in the app and check how deletions sync across devices."
        case .cloud, .iCloud: return "For synced files, check the provider’s offline settings. Deleting a file can remove it from every device."
        case .pictures, .music, .movies: return "Use the media app to manage its library. Check for a verified backup before removing originals."
        case .documents, .desktop: return "These may include synced work. Check the largest folders and verify backups before moving anything."
        }
    }
}

struct DetectiveReading: Codable {
    let date: Date
    let device: dev_t
    let inode: ino_t
    let free: Int64?
    let sizes: [String: Int64]

    static let key = "spaceDetective.home.v1"

    static func load(_ defaults: UserDefaults?) -> Self? {
        guard let data = defaults?.data(forKey: key), data.count < 8192,
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.date <= Date(), value.free ?? 0 >= 0, !value.sizes.isEmpty,
              value.sizes.allSatisfy({ DetectiveSource(rawValue: $0.key) != nil && $0.value >= 0 })
        else { return nil }
        return value
    }

    func follows(_ other: Self) -> Bool {
        date > other.date && device == other.device && inode == other.inode
    }

    func reference(saved: Self?, previous: Self?) -> Self? {
        if let saved, follows(saved) { return saved }
        if let previous, follows(previous) { return previous }
        return nil
    }

    func change(_ source: DetectiveSource, since other: Self) -> Int64? {
        guard follows(other), let old = other.sizes[source.rawValue], let new = sizes[source.rawValue] else { return nil }
        return new - old
    }
}

struct SpaceDetective {
    struct Finding: Identifiable {
        let node: SpaceNode
        let source: DetectiveSource?
        let largest: [SpaceNode]
        var id: String { node.path }
        var title: String { source?.title ?? node.name }
        var partial: Bool { node.flags.contains(.partial) }
    }

    let date: Date
    let findings: [Finding]
    let reading: DetectiveReading?
    let partial: Bool
    let measured: Int64
    let locations: Int

    /// Home and Library are the only levels enumerated. StorageMap already
    /// orders children by allocation. Keep every named source plus the largest
    /// other locations, even when a directory has millions of loose files.
    static func analyze(_ report: Report, home: String, free: Int64?) throws -> Self? {
        try Task.checkCancellation()
        guard let map = report.space.storage, map.root.range.count == 1,
              let root = map.child(0, of: map.root), root.path == home, root.directory else { return nil }
        var known = [SpaceNode]()
        var other = [SpaceNode]()
        var sizes = [String: Int64]()
        var count = 0
        let skip: MapFlags = [.link, .otherVolume, .unavailable, .countedElsewhere, .placeholder, .specialFile]
        func inspect(_ parent: SpaceNode) throws {
            var extras = 0
            for index in 0..<parent.range.count {
                try Task.checkCancellation()
                guard let node = map.child(index, of: parent), node.flags.isDisjoint(with: skip) else { continue }
                if node.directory && node.path == home + "/Library" {
                    try inspect(node)
                    continue
                }
                count += 1
                let relative = String(node.path.dropFirst(home.count + 1))
                if node.directory, let source = DetectiveSource(rawValue: relative) {
                    known.append(node)
                    if node.flags.isDisjoint(with: [.partial, .containsMultipleLinks]) {
                        sizes[source.rawValue] = node.size
                    }
                } else if extras < 20 {
                    other.append(node)
                    extras += 1
                }
            }
        }
        try inspect(root)
        let nodes = known + Array(other.sorted { $0.size > $1.size }.prefix(20))
        var findings = [Finding]()
        for node in nodes {
            var largest = [SpaceNode]()
            for i in 0..<node.range.count {
                if i.isMultiple(of: 512) { try Task.checkCancellation() }
                if let item = map.child(i, of: node), item.flags.isDisjoint(with: skip) {
                    largest.append(item)
                    if largest.count == 4 { break }
                }
            }
            let relative = String(node.path.dropFirst(home.count + 1))
            let source = node.directory ? DetectiveSource(rawValue: relative) : nil
            findings.append(Finding(node: node, source: source, largest: largest))
        }
        findings.sort { $0.node.size == $1.node.size ? $0.id < $1.id : $0.node.size > $1.node.size }
        let reading = map.folderIdentity.map {
            DetectiveReading(date: report.completed, device: $0.device, inode: $0.inode, free: free, sizes: sizes)
        }
        return Self(date: report.completed, findings: findings, reading: reading,
                    partial: root.flags.contains(.partial) || report.problemCount > 0 || report.omitted > 0,
                    measured: root.size, locations: count)
    }
}
