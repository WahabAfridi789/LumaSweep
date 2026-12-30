import Darwin
import Foundation

enum DownloadCategory: String, CaseIterable {
    case installers = "Old installers"
    case duplicates = "Exact matches"
    case videos = "Large videos"
    case screenshots = "Screenshots"
    case documents = "Documents"
    case archives = "Archives"
    case incomplete = "Incomplete"

    var folder: String {
        switch self {
        case .installers: return "Installers"
        case .duplicates: return "Duplicates"
        case .videos: return "Videos"
        default: return rawValue
        }
    }

    static func classify(_ entry: Entry, now: Date) -> Self? {
        if entry.match?.exact == true { return .duplicates }
        let name = entry.name.lowercased()
        let ext = (name as NSString).pathExtension
        switch ext {
        case "dmg", "pkg", "xip":
            return now.timeIntervalSince(entry.stamp.date) >= 7 * 86400 ? .installers : nil
        case "mov", "mp4", "m4v", "avi", "mkv", "webm", "mpg", "mpeg":
            return entry.size >= 100_000_000 ? .videos : nil
        case "png", "jpg", "jpeg", "heic", "tiff", "webp":
            return name.hasPrefix("screenshot") || name.hasPrefix("screen shot") ? .screenshots : nil
        case "txt", "pdf", "rtf", "md", "doc", "docx", "xls", "xlsx", "csv", "ppt", "pptx", "odt":
            return .documents
        case "zip", "rar", "7z", "tar", "gz", "gzip", "tgz", "bz2", "xz", "zst":
            return .archives
        default: return nil
        }
    }
}

struct DownloadItem: Identifiable {
    let file: Entry
    let category: DownloadCategory
    var id: String { file.path }
    var locked: Bool { category == .incomplete || file.match?.keep == true }
    var destination: String {
        let downloads = (file.path as NSString).deletingLastPathComponent
        return downloads + "/" + category.folder + "/" + file.name
    }

    fileprivate init(_ entry: Entry, _ category: DownloadCategory) {
        file = entry
        self.category = category
    }
}

/// Only immediate children of Downloads. No folder recursion or background watching.
struct DownloadsOrganizer {
    let layout: HomeLayout
    var excluded = Set<String>()
    var trash: TrashMoving = MacTrash()
    var volumeID: (String) throws -> String = SmartArchive.externalVolume
    private var root: String { layout.home + "/Downloads" }
    private var policy: Policy { Policy(layout: layout, criteria: Criteria()) }
    private static let partials = ["crdownload", "download", "part", "partial", "opdownload", "filepart", "aria2", "tmp"]
    private static let limit = 5_000

    struct Scan {
        var files: [DownloadItem] = []
        var limited = false
        var issues = 0
    }

    private var changed: SweepError {
        SweepError("The file, its matching original or a folder changed or is protected. Review Downloads again.")
    }

    private func isExcluded(_ path: String) -> Bool {
        excluded.contains { $0.caseInsensitiveCompare(path) == .orderedSame }
    }

    // Firefox can leave a placeholder beside its active .part file.
    private func complete(_ name: String, in fd: Int32) -> Bool {
        var info = stat()
        for suffix in Self.partials {
            if fstatat(fd, name + "." + suffix, &info, AT_SYMLINK_NOFOLLOW) == 0 || errno != ENOENT { return false }
        }
        return true
    }

    func scan() throws -> Scan {
        try Task.checkCancellation()
        let device = try SafeFS.homeDevice(layout)
        guard !isExcluded(root) else { throw changed }
        let policy = self.policy
        try SafeFS.checkFolder(root, policy: policy, device: device)
        let fd = try SafeFS.openPath(root, directory: true)
        guard let stream = fdopendir(fd) else {
            let failure = SafeFS.failure()
            close(fd)
            throw failure
        }
        defer { closedir(stream) }
        let parent = try SafeFS.info(fd)
        guard SafeFS.allowedDirectory(parent, device: device), try !Guardrails.project(fd) else { throw changed }
        var candidates = [Entry]()
        var result = Scan()
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let pointer = readdir(stream) else {
                if errno != 0 { throw SafeFS.failure() }
                break
            }
            var item = pointer.pointee
            let count = Int(item.d_namlen)
            guard let name = withUnsafeBytes(of: &item.d_name, { String(bytes: $0.prefix(count), encoding: .utf8) }),
                  !name.hasPrefix(".") else { continue }
            if candidates.count + result.files.count >= Self.limit { result.limited = true; break }
            autoreleasepool {
                let path = SafeFS.childPath(name, in: root)
                let partial = Self.partials.contains((name as NSString).pathExtension.lowercased())
                let base = partial ? (name as NSString).deletingPathExtension : name
                guard Policy.safeName(base), !isExcluded(path) else { return }
                do {
                    let stamp = try SafeFS.child(name, in: fd)
                    guard stamp.uid == getuid(), stamp.device == device, !stamp.restricted,
                          (stamp.regular && stamp.links == 1) || (partial && stamp.directory),
                          try SafeFS.ordinary(path, directory: false) else { return }
                    let file = Entry(path: path, kind: .large, reason: "", stamp: stamp, parent: parent.inode)
                    if partial {
                        result.files.append(DownloadItem(file, .incomplete))
                    } else if policy.eligible(stamp), policy.now.timeIntervalSince(stamp.date) >= 120,
                              complete(name, in: fd) {
                        candidates.append(file)
                    }
                } catch { result.issues += 1 }
            }
        }
        guard try SafeFS.info(fd) == parent, Set(candidates.lazy.map(\.path)).count == candidates.count else { throw changed }
        var report = Report()
        let matching = Matching(cancelled: { Task.isCancelled }, progress: { _ in })
        let matches = try matching.evaluate(candidates, report: &report, exactOnly: true)
        result.issues += report.problemCount
        let pairs = Dictionary(uniqueKeysWithValues: matches.map { ($0.path, $0) })
        for candidate in candidates {
            let file = pairs[candidate.path] ?? candidate
            if let category = DownloadCategory.classify(file, now: policy.now) {
                result.files.append(DownloadItem(file, category))
            }
        }
        result.files.sort {
            if $0.locked != $1.locked { return !$0.locked }
            if $0.file.size != $1.file.size { return $0.file.size > $1.file.size }
            return $0.id < $1.id
        }
        return result
    }

    enum Action {
        case organize, archive(String), trash
    }

    /// Recheck the reference for every action, including organizing a copy.
    /// A reference is never also offered under its ordinary file category.
    func perform(_ action: Action, on item: DownloadItem, confirmed: Bool) throws -> ArchiveRecord? {
        try Task.checkCancellation()
        let file = item.file
        let policy = self.policy
        guard confirmed, !item.locked, !isExcluded(root),
              policy.relative(file.path, to: root)?.count == 1,
              DownloadCategory.classify(file, now: policy.now) == item.category else { throw changed }
        let archive = SmartArchive(layout: layout, excluded: excluded, trash: trash, volumeID: volumeID)
        let source = try archive.prepare(file.path)
        guard source.parent == file.parent, source.stamp == file.stamp else { throw changed }
        let fd = try SafeFS.openPath(root, directory: true)
        defer { close(fd) }
        if let match = file.match {
            guard match.exact, !match.keep, policy.relative(match.anchor, to: root)?.count == 1 else { throw changed }
            let original = try archive.prepare(match.anchor)
            guard original.parent == file.parent, original.stamp == match.stamp,
                  try CheckedRead.same(file, path: match.anchor, stamp: match.stamp) else { throw changed }
        }
        let homeFD = try SafeFS.openPath(layout.home, directory: true)
        defer { close(homeFD) }
        func revalidate() throws {
            let parent = try SafeFS.info(fd)
            guard parent.inode == file.parent, SafeFS.allowedDirectory(parent, device: file.stamp.device),
                  try !Guardrails.project(fd), try SafeFS.child("Downloads", in: homeFD) == parent,
                  complete(file.name, in: fd), try SafeFS.child(file.name, in: fd) == file.stamp else { throw changed }
            if let match = file.match {
                let name = (match.anchor as NSString).lastPathComponent
                guard complete(name, in: fd), try SafeFS.child(name, in: fd) == match.stamp else { throw changed }
            }
            try Task.checkCancellation()
        }
        try revalidate()
        switch action {
        case .trash:
            try trash.move(URL(fileURLWithPath: file.path, isDirectory: false))
        case .archive(let folder):
            guard !isExcluded(folder), !isExcluded(folder + "/" + file.name) else { throw changed }
            return try archive.archive(source, folder: folder).record
        case .organize:
            let name = item.category.folder
            let folder = root + "/" + name
            guard !isExcluded(folder), !isExcluded(item.destination) else { throw changed }
            guard mkdirat(fd, name, 0o700) == 0 || errno == EEXIST else { throw SafeFS.failure() }
            let destination = try SafeFS.openPath(folder, directory: true)
            defer { close(destination) }
            let stamp = try SafeFS.info(destination)
            guard SafeFS.allowedDirectory(stamp, device: file.stamp.device),
                  try SafeFS.ordinary(folder, directory: true), try !Guardrails.project(destination) else { throw changed }
            try revalidate()
            guard complete(file.name, in: destination), try SafeFS.child(name, in: fd) == stamp else { throw changed }
            guard renameatx_np(fd, file.name, destination, file.name, UInt32(RENAME_EXCL)) == 0 else {
                if errno == EEXIST { throw SweepError("A file with that name is already in \(name). Nothing was replaced.") }
                throw SafeFS.failure()
            }
        }
        return nil
    }
}

extension DownloadsOrganizer.Scan {
    static let sample: Self = {
        func row(_ name: String, _ category: DownloadCategory, _ size: Int64, _ days: Int, original: Entry? = nil) -> DownloadItem {
            var st = stat()
            st.st_size = size
            st.st_mtimespec.tv_sec = Int(Date().timeIntervalSince1970) - days * 86400
            let path = "/Users/Sam/Downloads/" + name
            let stamp = Fingerprint(st)
            var entry = Entry(path: path, kind: .large, reason: "", stamp: stamp, parent: 0)
            if category == .duplicates {
                entry.match = MatchLink(anchor: original?.path ?? path, stamp: original?.stamp ?? stamp,
                                        keep: original == nil, exact: true)
            }
            return DownloadItem(entry, category)
        }
        let kept = row("Brand assets.zip", .duplicates, 846_000_000, 21)
        return Self(files: [
            row("Coastline • Final cut.mov", .videos, 3_600_000_000, 13),
            row("Brand assets (1).zip", .duplicates, kept.file.size, 10, original: kept.file),
            row("Studio Installer.dmg", .installers, 735_000_000, 45),
            row("Press kit.zip", .archives, 326_000_000, 8),
            row("Research notes.pdf", .documents, 12_800_000, 2),
            row("Screenshot 2026-09-01.png", .screenshots, 3_900_000, 5),
            kept,
            row("Footage.mov.crdownload", .incomplete, 182_000_000, 0)
        ])
    }()
}
