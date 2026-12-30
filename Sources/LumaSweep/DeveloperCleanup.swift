import Darwin
import Foundation

/// Only directories inside a chosen workspace can match. A generic output
/// name (build, dist, vendor, etc.) is never enough to authorize a move.
struct DeveloperArtifact: Identifiable, Equatable {
    enum Family: String, CaseIterable {
        case web = "JavaScript", python = "Python", rust = "Rust", swift = "Swift"
        case jvm = "Java / Kotlin", dart = "Dart", dotnet = ".NET", php = "PHP"
    }
    let path: String
    let family: Family
    let rebuild: String
    let size: Int64
    let protection: String?
    fileprivate let parent: ino_t
    fileprivate let signature: Int
    fileprivate let stamp: Fingerprint?
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var project: String { ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent }
    var selectable: Bool { protection == nil }

    static var examples: [Self] {
        let rows: [(Family,String,String,Int64)] = [
            (.web, "studio/node_modules", "Reinstall packages with your package manager.", 2_410),
            (.web, "studio/.next", "Run Next.js dev or build.", 1_360),
            (.rust, "renderer/target", "Rebuild with Cargo.", 986),
            (.swift, "reader/.build", "Rebuild with Swift Package Manager.", 682),
            (.python, "forecast/.mypy_cache", "Run mypy again.", 384)
        ]
        return rows.map {
            Self(path: "/Users/demo/Projects/" + $0.1, family: $0.0, rebuild: $0.2,
                 size: $0.3 * 1_000_000, protection: nil, parent: 0, signature: 0, stamp: nil)
        }
    }
}

struct DeveloperSweep {
    typealias Artifact = DeveloperArtifact
    struct Scan {
        var rows = [Artifact]()
        var skipped = 0
    }
    struct Receipt {
        var moved = [String]()
        var failures = [Notice]()
        var stopped = false
    }

    let layout: HomeLayout
    var exclusions: Set<String> = []
    var now = Date()
    var trash: TrashMoving = MacTrash()
    var cancelled: () -> Bool = { Task.isCancelled }
    var progress: (Int) -> Void = { _ in }

    private static let outputs: Set<String> = [
        "node_modules", ".next", ".nuxt", ".svelte-kit", ".parcel-cache", ".turbo", ".angular",
        ".vite", ".astro", "dist", "build", "__pycache__", ".pytest_cache", ".mypy_cache",
        ".ruff_cache", ".venv", "target", ".build", ".gradle", ".dart_tool", "obj", "vendor", "Pods"
    ]
    private static let sensitive: Set<String> = [
        ".git", ".hg", ".svn", ".ssh", ".gnupg", ".aws", ".npmrc", ".netrc", ".env", ".envrc",
        "id_rsa", "id_ecdsa", "id_ed25519", "credentials", "credentials.json", "secrets.json"
    ]
    private static let sensitiveExtensions: Set<String> = [
        "pem","key","p8","p12","pfx","ppk","jks","keystore","keychain","keychain-db","kdbx",
        "db","db3","sqlite","sqlite3","realm","mdbx","sql","dump","backup","bak","icloud","mobileprovision","xcarchive",
        "photoslibrary","photolibrary","pvm","vmwarevm","sparsebundle","wallet","gpg","ovpn"
    ]
    private static func descend(_ name: String) -> Bool {
        // A common local workspace is ~/dev. The system /dev is outside home.
        (name.lowercased() == "dev" || Policy.safeName(name)) && !outputs.contains(name)
    }
    private func allowedParent(_ path: String, device: dev_t) throws {
        guard path.hasPrefix(layout.home + "/"), !path.utf8.contains(0) else {
            throw SweepError("Choose a local project or workspace inside your home folder.")
        }
        var cursor = layout.home
        for part in path.dropFirst(layout.home.count + 1).split(separator: "/", omittingEmptySubsequences: false) {
            cursor += "/" + part
            guard Self.descend(String(part)), try ordinaryFolder(cursor, device) else {
                throw SweepError("Choose a local workspace outside hidden, synced, protected or generated folders.")
            }
        }
    }
    private func ordinaryFolder(_ path: String, _ device: dev_t) throws -> Bool {
        let fd = try SafeFS.openPath(path, directory: true)
        defer { close(fd) }
        guard try SafeFS.allowedDirectory(SafeFS.info(fd), device: device) else { return false }
        return try autoreleasepool { try SafeFS.ordinary(path, directory: true) }
    }
    private func overlapsExclusion(_ path: String) -> Bool {
        let lower = path.lowercased()
        return exclusions.contains {
            let other = $0.lowercased()
            return other == lower || other.hasPrefix(lower + "/") || lower.hasPrefix(other + "/")
        }
    }

    /// Read names through a descriptor. Links are observed, never followed.
    private func walk(_ path: String, device: dev_t, expected: Fingerprint? = nil,
                      visit: (String, Int32, Fingerprint) throws -> Void) throws {
        if cancelled() { throw CancellationError() }
        let fd = try SafeFS.openPath(path, directory: true)
        guard let stream = fdopendir(fd) else {
            let failure = SafeFS.failure()
            close(fd)
            throw failure
        }
        defer { closedir(stream) }
        let parent = try SafeFS.info(fd)
        guard SafeFS.allowedDirectory(parent, device: device), expected == nil || expected == parent else {
            throw SweepError("The folder changed or is protected.")
        }
        while true {
            if cancelled() { throw CancellationError() }
            errno = 0
            guard let pointer = readdir(stream) else {
                if errno != 0 { throw SafeFS.failure() }
                break
            }
            var entry = pointer.pointee
            let count = Int(entry.d_namlen)
            guard let name = withUnsafeBytes(of: &entry.d_name, { String(bytes: $0.prefix(count), encoding: .utf8) }),
                  !name.contains("/"), name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw SweepError("An entry name could not be verified.")
            }
            if name != ".", name != ".." { try visit(name, fd, parent) }
        }
        guard try SafeFS.info(fd) == parent else { throw SweepError("Folder contents changed during inspection.") }
    }

    func scan(root: String) throws -> Scan {
        let device = try SafeFS.homeDevice(layout)
        try allowedParent(root, device: device)
        var results = Scan()
        var queue = [(root, 0)]
        var folders = 0
        while let (path, depth) = queue.popLast() {
            if cancelled() { throw CancellationError() }
            folders += 1
            if folders % 50 == 0 { progress(folders) }
            guard folders <= 100_000, results.rows.count < 5_000 else { results.skipped += queue.count + 1; break }
            do {
                try walk(path, device: device) { name, fd, parent in
                    let output = Self.outputs.contains(name)
                    guard output || Self.descend(name) else { return }
                    let location = SafeFS.childPath(name, in: path)
                    do {
                        let info = try SafeFS.child(name, in: fd)
                        guard info.directory else { return }
                        guard SafeFS.allowedDirectory(info, device: device) else { results.skipped += 1; return }
                        if output {
                            if let row = try inspect(path: location, parent: parent, fd: fd, info: info) {
                                results.rows.append(row)
                            }
                        } else if depth < 48, queue.count < 100_000, try ordinaryFolder(location, device) {
                            queue.append((location, depth + 1))
                        } else { results.skipped += 1 }
                    } catch is CancellationError { throw CancellationError() }
                    catch { results.skipped += 1 }
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                if path == root { throw error }
                results.skipped += 1
            }
        }
        results.rows.sort { $0.size == $1.size ? $0.path < $1.path : $0.size > $1.size }
        return results
    }

    private struct Rule {
        let family: Artifact.Family
        let rebuild: String
        let evidence: Set<String>
        let locked: String?
        init(_ family: Artifact.Family, _ rebuild: String, _ evidence: Set<String> = [], locked: String? = nil) {
            self.family = family
            self.rebuild = rebuild
            self.evidence = evidence
            self.locked = locked
        }
    }

    private func rule(_ name: String, project: Int32, parentPath: String, device: dev_t, signature: inout Hasher) throws -> Rule? {
        func manifest(_ names: String...) -> Bool {
            for marker in names {
                guard let file = try? SafeFS.child(marker, in: project), file.regular, !file.restricted,
                      file.uid == getuid(), file.device == device, file.size > 0, file.links == 1 else { continue }
                signature.combine(marker)
                Self.add(file, to: &signature)
                return true
            }
            return false
        }
        let ambiguous = "May contain custom files. Review in Finder."
        if name == "__pycache__" { return Rule(.python, "Python recreates bytecode on import.") }
        if name == ".build", manifest("Package.swift") {
            return Rule(.swift, "Rebuild with Swift Package Manager.", ["debug.yaml", "release.yaml", "workspace-state.json"])
        }
        if name == "Pods", manifest("Podfile") { return Rule(.swift, "", locked: ambiguous) }
        if name == "target", manifest("Cargo.toml") {
            return Rule(.rust, "Rebuild with Cargo.", [".rustc_info.json", "CACHEDIR.TAG"])
        }
        if name == "target", manifest("pom.xml") {
            return Rule(.jvm, "Rebuild with Maven.", ["maven-status", "maven-archiver"])
        }
        if name == "build" || name == ".gradle", manifest("build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts") {
            if name == ".gradle" { return Rule(.jvm, "", locked: "Gradle state may include local configuration.") }
            return Rule(.jvm, "Rebuild with Gradle.", ["intermediates", "kotlin", "kotlinToolingMetadata"])
        }
        if name == ".dart_tool", manifest("pubspec.yaml") {
            return Rule(.dart, "Restore packages with Dart or Flutter pub get.", ["package_config.json"])
        }
        if name == "vendor", manifest("composer.json") { return Rule(.php, "", locked: ambiguous) }
        if name == "obj" {
            var projectFile: String?
            try walk(parentPath, device: device) { entry, _, _ in
                if ["csproj", "fsproj", "vbproj"].contains((entry as NSString).pathExtension) { projectFile = entry }
            }
            guard let projectFile, manifest(projectFile) else { return nil }
            return Rule(.dotnet, "Restore and build with .NET.", ["project.assets.json"])
        }
        if [".pytest_cache", ".mypy_cache", ".ruff_cache", ".venv"].contains(name),
           manifest("pyproject.toml", "setup.py", "requirements.txt", "Pipfile", "setup.cfg", "pytest.ini") {
            if name == ".venv" { return Rule(.python, "", locked: "Local environments may contain unrecorded dependencies.") }
            return Rule(.python, "Run the Python test or analysis tool again.", ["CACHEDIR.TAG"])
        }
        guard manifest("package.json") else { return nil }
        switch name {
        case "node_modules":
            let receipt = manifest("package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb")
            return Rule(.web, "Reinstall with the project’s package manager.",
                        [".package-lock.json", ".modules.yaml", ".yarn-state.yml", ".yarn-integrity", ".pnpm", ".bun"],
                        locked: receipt ? nil : "No local dependency lockfile. Verify the install before cleanup.")
        case ".next": return Rule(.web, "Run Next.js dev or build.", ["BUILD_ID", "build-manifest.json", "routes-manifest.json", "required-server-files.json", "app-build-manifest.json"])
        case ".nuxt": return Rule(.web, "Run Nuxt prepare or dev.", ["nuxt.d.ts", "nuxt.json", "tsconfig.json"])
        case ".svelte-kit": return Rule(.web, "Run SvelteKit sync or build.", ["generated", "output"])
        case ".parcel-cache": return Rule(.web, "Run Parcel again.", ["data.mdb"])
        case ".turbo": return Rule(.web, "Run the Turborepo tasks again.", ["cache"])
        case ".angular": return Rule(.web, "Angular CLI rebuilds this cache.", ["cache"])
        case ".vite": return Rule(.web, "Run Vite again.", ["deps", "deps_temp"])
        case ".astro": return Rule(.web, "Run Astro sync.", ["types.d.ts", "content.d.ts"])
        case "dist", "build": return Rule(.web, "", locked: ambiguous)
        default: return nil
        }
    }

    private static func add(_ file: Fingerprint, to hasher: inout Hasher) {
        hasher.combine(file.device)
        hasher.combine(file.inode)
        hasher.combine(file.modified)
        hasher.combine(file.modifiedNS)
        hasher.combine(file.changed)
        hasher.combine(file.changedNS)
        hasher.combine(file.size)
        hasher.combine(file.links)
        hasher.combine(file.mode)
    }

    private func inspect(path: String, parent: Fingerprint, fd: Int32, info: Fingerprint) throws -> Artifact? {
        let name = (path as NSString).lastPathComponent
        let device = parent.device
        var signature = Hasher()
        guard Self.outputs.contains(name), SafeFS.allowedDirectory(info, device: device),
              let rule = try rule(name, project: fd, parentPath: (path as NSString).deletingLastPathComponent,
                                  device: device, signature: &signature) else { return nil }
        let values = try URL(fileURLWithPath: path, isDirectory: true)
            .resourceValues(forKeys: [.isPackageKey, .isUbiquitousItemKey, .isAliasFileKey])
        guard values.isPackage != true, values.isUbiquitousItem != true, values.isAliasFile != true else {
            throw SweepError("Package or cloud folder.")
        }
        var locked = rule.locked
        if overlapsExclusion(path) { locked = "Contains or overlaps an excluded path." }
        var total: Int64 = 0
        var count = 0
        var latest = info.modified
        var evidence = false
        var cacheEvidence = false
        func measure(_ base: String, _ stamp: Fingerprint, depth: Int) throws {
            guard depth < 96 else { throw SweepError("Depth limit reached.") }
            try walk(base, device: device, expected: stamp) { child, parentFD, _ in
                count += 1
                guard count <= 1_000_000 else { throw SweepError("Too many files to verify.") }
                let st = try SafeFS.child(child, in: parentFD)
                guard st.device == device, st.uid == getuid(), !st.restricted else {
                    throw SweepError("Protected or unavailable content.")
                }
                let lower = child.lowercased()
                if !(depth == 0 && name == ".build" && child == "build.db") && (Self.sensitive.contains(lower) || lower.hasPrefix(".env.") ||
                    Self.sensitiveExtensions.contains((lower as NSString).pathExtension) ||
                    lower.hasSuffix("-wal") || lower.hasSuffix("-journal") ||
                    (name == ".next" && lower == "lock")) {
                    locked = "Contains protected content, source control or a build lock."
                }
                signature.combine(child)
                Self.add(st, to: &signature)
                latest = max(latest, st.modified)
                if name == "__pycache__" {
                    let sourceName = String(child.prefix(while: { $0 != "." })) + ".py"
                    if st.regular, lower.hasSuffix(".pyc") || lower.hasSuffix(".pyo"),
                       let source = try? SafeFS.child(sourceName, in: fd), source.regular,
                       source.device == device, source.uid == getuid(), !source.restricted, source.size > 0 {
                        evidence = true
                        Self.add(source, to: &signature)
                    } else { locked = "Only bytecode with matching local Python source can move." }
                }
                if name == "node_modules", depth == 0, st.regular,
                   !rule.evidence.contains(child), ![".DS_Store", ".pnpm-workspace-state-v1.json"].contains(child) {
                    locked = "Contains an unexpected file beside installed packages."
                }
                if depth == 0, rule.evidence.contains(child) {
                    let fileMarker = (child.contains(".") && child != ".pnpm" && child != ".bun") || child == "BUILD_ID"
                    if fileMarker ? st.regular && st.size > 0 : st.directory { evidence = true }
                }
                if name == ".next" && depth == 1 && base == path + "/dev",
                   rule.evidence.contains(child), st.regular, st.size > 0 { evidence = true }
                if name == ".next" && depth == 1 && base == path + "/cache",
                   ["webpack", "swc", "turbopack", "next-devtools-config.json"].contains(child) {
                    cacheEvidence = true
                }
                if depth == 0, [".turbo", ".angular"].contains(name), child != "cache" {
                    locked = "Contains more than generated cache data."
                }
                if st.directory {
                    try measure(SafeFS.childPath(child, in: base), st, depth: depth + 1)
                } else if st.regular {
                    // Shared package-store links do not contribute to projected savings.
                    if st.links == 1 { total += min(st.allocated, st.size) }
                } else {
                    let packageLink = name == "node_modules" || (name == ".build" && depth == 0 && ["debug", "release"].contains(child))
                    if st.mode & S_IFMT != S_IFLNK || !packageLink {
                        locked = "Contains a link or special file. Review in Finder."
                    }
                }
            }
        }
        try measure(path, info, depth: 0)
        if cacheEvidence {
            for marker in ["next.config.ts", "next.config.mjs", "next.config.js"] {
                if let file = try? SafeFS.child(marker, in: fd), file.regular, !file.restricted,
                   file.uid == getuid(), file.device == device, file.size > 0 {
                    Self.add(file, to: &signature)
                    evidence = true
                    break
                }
            }
        }
        if !evidence { locked = locked ?? "Couldn’t verify a generated folder. Review in Finder." }
        if now.timeIntervalSince1970 - Double(latest) < 120 {
            locked = locked ?? "Recently modified. Stop builds and rescan after two minutes."
        }
        return Artifact(path: path, family: rule.family, rebuild: rule.rebuild, size: total, protection: locked,
                        parent: parent.inode, signature: signature.finalize(), stamp: info)
    }

    func move(_ items: [Artifact], root: String, confirmed: Bool) throws -> Receipt {
        guard confirmed, !items.isEmpty, items.count == Set(items.map(\.path)).count else {
            throw SweepError("Review a unique selection and confirm before moving.")
        }
        let device = try SafeFS.homeDevice(layout)
        try allowedParent(root, device: device)
        var result = Receipt()
        for item in items {
            do {
                if cancelled() { throw CancellationError() }
                try autoreleasepool { try validateAndMove(item, root: root, device: device) }
                result.moved.append(item.path)
            } catch is CancellationError {
                result.stopped = true
                break
            } catch { result.failures.append(Notice(path: item.path, message: error.localizedDescription)) }
            progress(result.moved.count + result.failures.count)
        }
        return result
    }

    private func validateAndMove(_ item: Artifact, root: String, device: dev_t) throws {
        let changed = SweepError("Folder changed or protected. Scan again.")
        guard item.selectable, item.stamp != nil, item.path.hasPrefix(root + "/") else { throw changed }
        let parent = (item.path as NSString).deletingLastPathComponent
        try allowedParent(parent, device: device)
        let fd = try SafeFS.openPath(parent, directory: true)
        defer { close(fd) }
        let folder = try SafeFS.openPath(item.path, directory: true)
        defer { close(folder) }
        let state = try SafeFS.info(fd)
        guard state.inode == item.parent, SafeFS.allowedDirectory(state, device: device),
              let seen = try inspect(path: item.path, parent: state, fd: fd, info: SafeFS.info(folder)),
              seen == item, try SafeFS.child(item.name, in: fd) == item.stamp else { throw changed }
        let last = try SafeFS.openPath(item.path, directory: true)
        defer { close(last) }
        guard try SafeFS.info(last) == item.stamp else { throw changed }
        if cancelled() { throw CancellationError() }
        try trash.move(URL(fileURLWithPath: item.path, isDirectory: true), estimatedBytes: item.size)
    }
}
