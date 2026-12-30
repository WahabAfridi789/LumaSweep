import AppKit
import Darwin

/// A bundle identifier is a hint. Shared state, settings, login items and
/// possible leftovers are never candidates for automatic or manual removal here.
extension AppRemoval {
    struct Location {
        let name: String
        let root: String
        var plist = false
        var disposable = false
    }

    var locations: [Location] {
        [
            Location(name: "Caches", root: layout.caches, disposable: true),
            Location(name: "Logs", root: layout.logs, disposable: true),
            Location(name: "Application Support", root: layout.support),
            Location(name: "Preferences", root: layout.preferences, plist: true),
            Location(name: "Launch Agents", root: layout.agents, plist: true),
            Location(name: "Containers", root: layout.home + "/Library/Containers")
        ]
    }

    func excluded(_ path: String) -> Bool {
        let p = path.lowercased()
        return exclusions.contains {
            let key = $0.lowercased()
            return p == key || p.hasPrefix(key + "/") || key.hasPrefix(p + "/")
        }
    }

    func unambiguous(_ id: String, app: String) -> Bool {
        Self.validOwner(id) && Set(registered(id)) == [app]
    }

    private static func validOwner(_ id: String) -> Bool {
        let lower = id.lowercased()
        return id.count <= 240 && !lower.hasPrefix("group.") && !lower.hasPrefix("local.lumasweep.")
            && lower != Bundle.main.bundleIdentifier?.lowercased() && Policy.safeName(id)
            && id.range(of: #"\A[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+){2,}\z"#, options: .regularExpression) != nil
    }

    /// Limit discovery to recognizable disposable formats even within a cache.
    /// The central cleanup engine independently checks every ancestor and stamp.
    func candidate(path: String, stamp: Fingerprint, parent: ino_t, policy: Policy) -> Entry? {
        guard stamp.regular, let kind = policy.classify(path, stamp),
              kind == .logs || kind == .temp ||
                (kind == .cache && path.lowercased().hasSuffix(".cache")),
              !excluded(path) else { return nil }
        return Entry(path: path, kind: kind, reason: policy.explanation(kind), stamp: stamp, parent: parent)
    }

    /// Top-level metadata only. NSWorkspace can miss external installations
    /// and helpers, so these suggestions have no associated cleanup operation.
    func possibleLeftovers(limit: Int = 60) throws -> [AppFootprint.Related] {
        let device = try SafeFS.homeDevice(layout)
        var results = [AppFootprint.Related]()
        var remaining = 2_000
        let deadline = ContinuousClock.now + .seconds(4)
        for location in locations where !location.root.hasSuffix("/Containers") {
            try Task.checkCancellation()
            guard let fd = try? SafeFS.openPath(location.root, directory: true) else { continue }
            guard let stream = fdopendir(fd) else { close(fd); continue }
            defer { closedir(stream) }
            guard try SafeFS.allowedDirectory(SafeFS.info(fd), device: device) else { continue }
            while let pointer = readdir(stream) {
                try Task.checkCancellation()
                guard remaining > 0, results.count < min(limit, 60), ContinuousClock.now < deadline else { return results }
                remaining -= 1
                var child = pointer.pointee
                let length = Int(child.d_namlen)
                guard let name = withUnsafeBytes(of: &child.d_name, { String(bytes: $0.prefix(length), encoding: .utf8) }),
                      !location.plist || name.hasSuffix(".plist") else { continue }
                let id = location.plist ? String(name.dropLast(6)) : name
                let path = location.root + "/" + name
                guard Self.validOwner(id), !excluded(path),
                      let stamp = try? SafeFS.child(name, in: fd), !stamp.restricted,
                      stamp.device == device, stamp.uid == getuid(),
                      location.plist ? stamp.regular && stamp.links == 1 : stamp.directory,
                      registered(id).isEmpty, !active(id, path) else { continue }
                results.append(.init(name: location.name, path: path, size: stamp.regular ? stamp.allocated : nil))
            }
        }
        return results
    }
}
