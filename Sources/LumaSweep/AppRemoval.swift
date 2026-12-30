import AppKit
import Darwin

struct AppFootprint {
    struct Related: Identifiable {
        let name: String
        let path: String
        let size: Int64?
        var id: String { path }
    }
    let path: String
    let identifier: String
    let size: Int64
    let related: [Related]
    let locked: String?
    fileprivate let stamp: Fingerprint?
    fileprivate let signature: Int
    var name: String { (path as NSString).lastPathComponent }

    static let example = Self(path: "/Applications/Orbit Studio.app", identifier: "studio.orbit.editor",
        size: 1_780_000_000, related: [
            Related(name: "Application Support", path: "~/Library/Application Support/studio.orbit.editor", size: 481_000_000),
            Related(name: "Caches", path: "~/Library/Caches/studio.orbit.editor", size: 312_000_000),
            Related(name: "Preferences", path: "~/Library/Preferences/studio.orbit.editor.plist", size: 12_000)
        ], locked: nil, stamp: nil, signature: 0)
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
        let related = includeRelated ? try relatedFiles(identifier, device: device) : []
        let blocked = exclusions.contains { key in
            let p = path.lowercased(), k = key.lowercased()
            return p == k || p.hasPrefix(k + "/") || k.hasPrefix(p + "/")
        }
        let lock: String?
        if blocked { lock = "This app or an item inside it is excluded." }
        else if walk.protected { lock = "This app contains protected or shared files." }
        else if active(identifier, path) { lock = "Quit the app and its helpers, then review it again." }
        else { lock = nil }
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
        try trash.move(URL(fileURLWithPath: app.path, isDirectory: true))
    }

    // Bundle IDs are hints. No support location is ever included in a move.
    private func relatedFiles(_ identifier: String, device: dev_t) throws -> [AppFootprint.Related] {
        let locations = [
            ("Application Support", layout.support + "/" + identifier),
            ("Caches", layout.caches + "/" + identifier),
            ("Preferences", layout.preferences + "/" + identifier + ".plist"),
            ("Logs", layout.logs + "/" + identifier),
            ("Containers", layout.home + "/Library/Containers/" + identifier)
        ]
        var result: [AppFootprint.Related] = []
        for (name, path) in locations {
            try Task.checkCancellation()
            do {
                let fd = try SafeFS.openPath(path, directory: false)
                defer { close(fd) }
                let entry = try SafeFS.info(fd)
                var walk = Contents(device: device)
                let size = try walk.read(path, entry: entry)
                result.append(.init(name: name, path: path, size: size))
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
                return counted.insert(entry.inode).inserted ? entry.allocated : 0
            }
            let fd = try SafeFS.openPath(path, directory: true)
            guard let stream = fdopendir(fd) else {
                let error = SafeFS.failure()
                close(fd)
                throw error
            }
            defer { closedir(stream) }
            guard try SafeFS.info(fd) == entry else { throw SweepError("The folder changed during inspection.") }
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
                size += try read(path + "/" + name, entry: SafeFS.child(name, in: fd), depth: depth + 1)
            }
            return size
        }
    }
}
