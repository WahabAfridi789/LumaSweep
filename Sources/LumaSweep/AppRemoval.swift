import AppKit
import Darwin

struct AppFootprint {
    struct Related: Identifiable {
        let name: String
        let path: String
        let size: Int64?
        var candidates: [Entry] = []
        var id: String { path }
    }
    var candidates: [Entry] { related.flatMap(\.candidates) }
    let path: String
    let identifier: String
    let size: Int64
    let related: [Related]
    let locked: String?
    fileprivate let stamp: Fingerprint?
    fileprivate let signature: Int
    var name: String { (path as NSString).lastPathComponent }

    static let example: Self = {
        let cache = "~/Library/Caches/studio.orbit.editor"
        func preview(_ name: String, bytes: Int64) -> Entry {
            var metadata = stat()
            metadata.st_size = bytes
            metadata.st_blocks = bytes / 512
            metadata.st_mtimespec.tv_sec = Int(Date().timeIntervalSince1970) - 18 * 86400
            return Entry(path: cache + "/" + name, kind: .cache, reason: "", stamp: Fingerprint(metadata), parent: 0)
        }
        return Self(path: "/Applications/Orbit Studio.app", identifier: "studio.orbit.editor",
            size: 1_780_000_000, related: [
                Related(name: "Caches", path: cache, size: 312_000_000, candidates: [
                    preview("Previews.cache", bytes: 84_000_000), preview("Textures.cache", bytes: 128_000_000)
                ]),
                Related(name: "Application Support", path: "~/Library/Application Support/studio.orbit.editor", size: 481_000_000),
                Related(name: "Preferences", path: "~/Library/Preferences/studio.orbit.editor.plist", size: 12_000),
                Related(name: "Launch Agents", path: "~/Library/LaunchAgents/studio.orbit.editor.plist", size: 4_000)
            ], locked: nil, stamp: nil, signature: 0)
    }()
}

struct AppRemoval {
    let layout: HomeLayout
    var exclusions = Set<String>()
    var trash: TrashMoving = MacTrash()
    var active: (String, String) -> Bool = { identifier, path in
        if !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty { return true }
        return NSWorkspace.shared.runningApplications.contains {
            $0.executableURL?.path.hasPrefix(path + "/") == true
        }
    }

    var registered: (String) -> [String] = { identifier in
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).map(\.path)
    }

    func inspect(_ path: String, includeRelated: Bool = true) throws -> AppFootprint {
        try Task.checkCancellation()
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let device = try SafeFS.homeDevice(layout)
        guard [layout.home + "/Applications", layout.machine + "/Applications"].contains(parent),
              parent + "/" + name == path, !name.hasPrefix("."), name.hasSuffix(".app"),
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              name.lowercased() != "lumasweep.app", path != Bundle.main.bundlePath else {
            throw SweepError("Choose a third-party app directly inside Applications or your home Applications folder.")
        }
        let root = try SafeFS.openPath(path, directory: true)
        defer { close(root) }
        let stamp = try SafeFS.info(root)
        guard stamp.device == device, !stamp.restricted else {
            throw SweepError("This app is protected or on a different device.")
        }
        let plist = path + "/Contents/Info.plist"
        let info = try SafeFS.openPath(plist, directory: false)
        defer { close(info) }
        let metadata = try SafeFS.info(info)
        guard metadata.device == device, metadata.regular, metadata.uid == getuid(), stamp.uid == getuid() else {
            throw SweepError("Only apps owned by this account can be reviewed. Administrator and shared installations stay protected.")
        }
        let data = try CheckedRead.data(plist, metadata, limit: 2_000_000)
        guard let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String:Any],
              values["CFBundlePackageType"] as? String == "APPL",
              let identifier = values["CFBundleIdentifier"] as? String,
              identifier.range(of: #"\A[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+\z"#, options: .regularExpression) != nil,
              identifier.count <= 240, !identifier.lowercased().hasPrefix("com.apple."),
              identifier.lowercased() != "local.lumasweep.mac", identifier != Bundle.main.bundleIdentifier,
              let executable = values["CFBundleExecutable"] as? String, Policy.safeName(executable) else {
            throw SweepError("Missing app metadata or protected bundle identifier.")
        }
        let binary = try SafeFS.openPath(path + "/Contents/MacOS/" + executable, directory: false)
        defer { close(binary) }
        let main = try SafeFS.info(binary)
        guard main.device == device, main.regular, main.mode & 0o111 != 0, main.size > 0 else {
            throw SweepError("The app executable is missing or invalid.")
        }
        var walk = Contents(device: device)
        let size = try walk.read(path, entry: stamp)
        let blocked = excluded(path)
        let lock: String?
        if blocked { lock = "This app or an item inside it is excluded." }
        else if walk.protected { lock = "This app contains protected or shared files." }
        else if active(identifier, path) { lock = "Quit the app and its helpers, then review it again." }
        else { lock = nil }
        let related = includeRelated ? try relatedFiles(identifier, device: device,
            allowCleanup: lock == nil && unambiguous(identifier, app: path)) : []
        guard try SafeFS.info(root) == stamp, try SafeFS.info(info) == metadata else {
            throw SweepError("The app changed during inspection. Try again.")
        }
        return AppFootprint(path: path, identifier: identifier, size: size, related: related,
                            locked: lock, stamp: stamp, signature: walk.signature.finalize())
    }

    func remove(_ app: AppFootprint, confirmed: Bool) throws {
        guard confirmed, app.locked == nil, let previous = app.stamp else {
            throw SweepError("Review an eligible app and confirm the move first.")
        }
        let current = try inspect(app.path, includeRelated: false)
        let descriptor = try SafeFS.openPath(app.path, directory: true)
        defer { close(descriptor) }
        guard current.locked == nil, current.identifier == app.identifier, current.stamp == previous,
              current.signature == app.signature, current.size == app.size,
              try SafeFS.info(descriptor) == previous, !active(app.identifier, app.path) else {
            throw SweepError("The app changed, started running, or became protected. Review it again.")
        }
        try Task.checkCancellation()
        try trash.move(URL(fileURLWithPath: app.path, isDirectory: true), estimatedBytes: app.size)
    }

    /// This is a separate operation, never performed by the app-only move.
    func removeRelated(_ app: AppFootprint, paths: Set<String>, confirmed: Bool) throws -> Outcome {
        guard confirmed, app.locked == nil, let previous = app.stamp, !paths.isEmpty else {
            throw SweepError("Review and confirm the cache or log files first.")
        }
        let selected = app.candidates.filter { paths.contains($0.path) }
        guard selected.count == paths.count, selected.allSatisfy({ !excluded($0.path) }) else {
            throw SweepError("The selection is excluded or was not part of this review.")
        }
        let current = try inspect(app.path, includeRelated: false)
        guard current.locked == nil, current.identifier == app.identifier, current.stamp == previous,
              current.signature == app.signature, unambiguous(app.identifier, app: app.path) else {
            throw SweepError("The app changed or its data may be shared. Review it again.")
        }
        let mover = RelatedTrash(engine: self, app: app, selected: selected)
        return try Cleanup(policy: Policy(layout: layout, criteria: Criteria()), trash: mover)
            .perform(Plan(items: selected), confirmed: true, personalApproved: false)
    }

    private struct RelatedTrash: TrashMoving {
        let engine: AppRemoval
        let app: AppFootprint
        let selected: [Entry]

        func move(_ url: URL) throws { try move(url, estimatedBytes: 0) }

        func move(_ url: URL, estimatedBytes: Int64) throws {
            let fd = try SafeFS.openPath(app.path, directory: true)
            defer { close(fd) }
            guard try SafeFS.info(fd) == app.stamp, !engine.active(app.identifier, app.path),
                  engine.unambiguous(app.identifier, app: app.path) else {
                throw SweepError("The app started or changed since review.")
            }
            // Workspace checks can block. Recheck the file and its parent again
            // after those calls, immediately before handing the URL to Finder.
            let parent = try SafeFS.openPath(url.deletingLastPathComponent().path, directory: true)
            defer { close(parent) }
            guard let item = selected.first(where: { $0.path == url.path }),
                  try SafeFS.info(parent).inode == item.parent,
                  try SafeFS.child(item.name, in: parent) == item.stamp else {
                throw SweepError("The file changed during verification.")
            }
            try Task.checkCancellation()
            try engine.trash.move(url, estimatedBytes: estimatedBytes)
        }
    }

    private func relatedFiles(_ identifier: String, device: dev_t, allowCleanup: Bool) throws -> [AppFootprint.Related] {
        let policy = Policy(layout: layout, criteria: Criteria())
        var result: [AppFootprint.Related] = []
        for location in locations {
            let name = location.name
            let path = location.root + "/" + identifier + (location.plist ? ".plist" : "")
            try Task.checkCancellation()
            do {
                let fd = try SafeFS.openPath(path, directory: false)
                defer { close(fd) }
                let entry = try SafeFS.info(fd)
                guard entry.device == device, entry.uid == getuid(), !entry.restricted,
                      location.plist ? entry.regular && entry.links == 1 : entry.directory else {
                    throw SweepError("Protected location.")
                }
                var walk = Contents(device: device)
                // On case-insensitive volumes a successful open alone does
                // not establish an exact bundle identifier match.
                var actual = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                if location.disposable && allowCleanup && fcntl(fd, F_GETPATH, &actual) == 0 &&
                    (String(cString: actual) as NSString).lastPathComponent == identifier {
                    walk.collect = { file, stamp, parent in
                        candidate(path: file, stamp: stamp, parent: parent, policy: policy)
                    }
                }
                let size = try walk.read(path, entry: entry)
                result.append(.init(name: name, path: path, size: size, candidates: walk.candidates))
            } catch let error as POSIXError where error.code == .ENOENT {
                continue
            } catch is CancellationError { throw CancellationError() }
            catch { result.append(.init(name: name, path: path, size: nil)) }
        }
        return result
    }

    /// Count allocated bytes once. Never descend through links or mounts.
    private struct Contents {
        let device: dev_t
        var budget = 250_000
        var counted = Set<ino_t>()
        var protected = false
        var signature = Hasher()
        var collect: ((String, Fingerprint, ino_t) -> Entry?)?
        var candidates = [Entry]()

        mutating func read(_ path: String, entry: Fingerprint, depth: Int = 0) throws -> Int64 {
            try Task.checkCancellation()
            guard depth <= 64, budget > 0, entry.device == device,
                  entry.flags & UInt32(SF_DATALESS) == 0 else {
                throw SweepError("The app is too large to verify or contains offline or mounted data.")
            }
            budget -= 1
            signature.combine(path)
            signature.combine(entry.inode)
            signature.combine(entry.changed)
            signature.combine(entry.changedNS)
            signature.combine(entry.size)
            if entry.uid != getuid() || entry.restricted || (entry.regular && entry.links != 1) {
                protected = true
            }
            guard entry.directory else {
                if !entry.regular && entry.mode & S_IFMT != S_IFLNK { protected = true }
                return entry.links == 1 || counted.insert(entry.inode).inserted ? entry.allocated : 0
            }
            let fd = try SafeFS.openPath(path, directory: true)
            guard let stream = fdopendir(fd) else {
                let error = SafeFS.failure()
                close(fd)
                throw error
            }
            defer { closedir(stream) }
            guard try SafeFS.info(fd) == entry else { throw SweepError("The folder changed during inspection.") }
            let previous = collect
            defer { collect = previous }
            if collect != nil {
                let eligible = autoreleasepool {
                    SafeFS.allowedDirectory(entry, device: device) &&
                        (try? Guardrails.project(fd)) == false && (try? SafeFS.ordinary(path, directory: true)) == true
                }
                if !eligible { collect = nil }
            }
            var size: Int64 = 0
            while true {
                errno = 0
                guard let pointer = readdir(stream) else {
                    if errno != 0 { throw SafeFS.failure() }
                    break
                }
                var child = pointer.pointee
                let length = Int(child.d_namlen)
                guard let name = withUnsafeBytes(of: &child.d_name, { String(bytes: $0.prefix(length), encoding: .utf8) })
                else { throw SweepError("The folder contains an unreadable name.") }
                if name == "." || name == ".." { continue }
                let childPath = SafeFS.childPath(name, in: path)
                let stamp = try SafeFS.child(name, in: fd)
                if candidates.count < 100, stamp.regular, let collect,
                   let item = autoreleasepool(invoking: { collect(childPath, stamp, entry.inode) }),
                   (try? SafeFS.ordinary(childPath, directory: false)) == true {
                    candidates.append(item)
                }
                size += try read(childPath, entry: stamp, depth: depth + 1)
            }
            return size
        }
    }
}
