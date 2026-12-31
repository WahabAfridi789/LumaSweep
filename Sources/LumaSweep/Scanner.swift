import Foundation
import AppKit
import Darwin

enum SafeFS {
    // Many paths survive for the lifetime of a scan. Reserve the final UTF-8
    // length once to avoid storing spare growth capacity for each long name.
    static func childPath(_ name: String, in directory: String) -> String {
        var path = String()
        path.reserveCapacity(directory.utf8.count + 1 + name.utf8.count)
        path.append(directory)
        path.append("/")
        path.append(name)
        return path
    }

    static func failure(_ number: Int32 = errno) -> Error {
        POSIXError(POSIXErrorCode(rawValue: number) ?? .EIO)
    }
    static func openPath(_ path: String, directory: Bool) throws -> Int32 {
        let flags = directory ? O_RDONLY | O_DIRECTORY : O_EVTONLY | O_NONBLOCK
        let fd = open(path, flags | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw failure() }
        return fd
    }
    static func info(_ fd: Int32) throws -> Fingerprint {
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw failure() }
        return Fingerprint(st)
    }
    static func child(_ name: String, in parent: Int32) throws -> Fingerprint {
        var st = stat()
        guard fstatat(parent, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure() }
        return Fingerprint(st)
    }
    static func homeDevice(_ layout: HomeLayout) throws -> dev_t {
        guard getuid() != 0, geteuid() == getuid(), layout.home.hasPrefix("/"), layout.home != "/" else {
            throw SweepError("Run LumaSweep as your normal macOS account, without sudo.")
        }
        let home = try openPath(layout.home, directory: true)
        defer { close(home) }
        let st = try info(home)
        guard st.uid == getuid(), try URL(fileURLWithPath: layout.home).resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true
        else { throw SweepError("Only a local home folder owned by this account is supported.") }
        return st.device
    }
    static func allowedDirectory(_ st: Fingerprint, device: dev_t) -> Bool {
        st.directory && st.device == device && st.uid == getuid() && !st.restricted
    }
    static func ordinary(_ path: String, directory: Bool) throws -> Bool {
        let url = URL(fileURLWithPath: path, isDirectory: directory)
        let values = try url.resourceValues(forKeys: [.isAliasFileKey, .isUbiquitousItemKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey])
        return values.isAliasFile != true && values.isUbiquitousItem != true && values.isHidden != true
            && values.isSymbolicLink != true && (!directory || values.isPackage != true)
    }
    // Map-only scope never participates in Policy.classify or cleanup.
    static func checkMapFolder(_ path: String, policy: Policy,
                               cancelled: () -> Bool = { Task.isCancelled }) throws -> dev_t {
        if cancelled() { throw CancellationError() }
        let device = try homeDevice(policy.layout)
        let home = policy.layout.home
        if path == home { return device }
        guard path.hasPrefix(home + "/"), !path.utf8.contains(0) else {
            throw SweepError("Choose your local home folder or a folder inside it.")
        }
        let parts = path.dropFirst(home.count+1).split(separator:"/",omittingEmptySubsequences:false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw SweepError("Choose a direct folder path.")
        }
        // A picker grant may cover only the selected directory. Do not try
        // to list its parents. O_NOFOLLOW_ANY rejects links in every component.
        let fd = try openPath(path,directory:true)
        defer { close(fd) }
        let info = try info(fd)
        guard info.device == device, info.flags & UInt32(SF_DATALESS) == 0 else {
            throw SweepError("Choose a local folder on your home volume. Online-only folders aren’t downloaded.")
        }
        return device
    }

    // Validate the entire path selected in the open panel, including parents of the selection.
    static func checkFolder(_ path: String, policy: Policy, device: dev_t,
                            cancelled: () -> Bool = { Task.isCancelled }) throws {
        guard let parts = policy.relative(path, to: policy.layout.home) else {
            throw SweepError("Choose a folder inside your home, outside Library, hidden folders, apps and protected locations.")
        }
        var location = policy.layout.home
        for part in parts {
            location += "/" + part
            let fd = try openPath(location, directory: true)
            defer { close(fd) }
            guard try !Guardrails.project(fd,cancelled:cancelled) else { throw SweepError("This folder is inside a software project. Choose a folder outside projects.") }
            guard try allowedDirectory(info(fd), device: device), try ordinary(location, directory: true)
            else { throw SweepError("Choose an ordinary local folder on your home volume. Packages and cloud folders are skipped.") }
        }
    }
}

struct ProgressUpdate: Equatable {
    let label: String
    let visited: Int
    var location: String = ""
    var routineBytes: Int64? = nil
}

// Keep the largest results even if a huge cache is encountered before other roots.
private struct Biggest {
    var heap: [Entry] = []
    var omitted = 0
    private(set) var omittedRoutineCount = 0
    private(set) var omittedRoutineBytes: Int64 = 0
    private(set) var omittedRoutineEstimate: Int64 = 0
    let capacity: Int

    mutating func add(_ item: Entry) {
        if heap.count < capacity {
            heap.append(item)
            var i = heap.count - 1
            while i > 0 && heap[i].size < heap[(i-1)/2].size {
                heap.swapAt(i, (i-1)/2)
                i = (i-1)/2
            }
            return
        }
        omitted += 1
        // Count the discarded entry, whether it was already in the heap or
        // failed to enter it. Only routine cleanup contributes to junk totals.
        let dropped = item.size > heap[0].size ? heap[0] : item
        if dropped.kind.routine {
            omittedRoutineCount += 1
            omittedRoutineBytes += dropped.size
            omittedRoutineEstimate += dropped.estimated
        }
        guard item.size > heap[0].size else { return }
        heap[0] = item
        var i = 0
        while i * 2 + 1 < heap.count {
            var k = i * 2 + 1
            if k + 1 < heap.count, heap[k+1].size < heap[k].size { k += 1 }
            if heap[i].size <= heap[k].size { break }
            heap.swapAt(i, k)
            i = k
        }
    }
}

struct FolderScanner {
    let policy: Policy
    var appFound: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    var limit = 50_000
    var progress: (ProgressUpdate) -> Void = { _ in }
    var cancelled: () -> Bool = { Task.isCancelled }

    func run() throws -> Report {
        let layout = policy.layout
        let device = try SafeFS.homeDevice(layout)
        var report = Report()
        var biggest = Biggest(capacity: max(1, limit))
        var previous = Date.distantPast
        var routineBytes: Int64 = 0
        var map = ScanMap(enabled:!(policy.criteria.deep && policy.criteria.wideMap))
        var area: Policy.Area = .caches
        var label = ""
        var root = ""
        var candidates: [Entry] = []
        var comparisonLimited = false
        let inventory = Inventory(policy:policy, device:device, appFound:appFound, cancelled:cancelled, progress:progress)

        func visit(_ path: String, depth: Int, deep: Bool, personal: Bool, expected: ino_t? = nil) throws {
            if cancelled() { throw CancellationError() }
            guard depth <= 64 else { report.warn(path, "Skipped a folder more than 64 levels deep."); return }
            let fd = try SafeFS.openPath(path, directory: true)
            guard let stream = fdopendir(fd) else {
                let error = SafeFS.failure()
                close(fd)
                throw error
            }
            defer { closedir(stream) }

            let parent = try SafeFS.info(fd)
            guard SafeFS.allowedDirectory(parent, device: device), expected == nil || parent.inode == expected else {
                throw SweepError("Folder changed, is protected, or belongs to another user or volume.")
            }
            if try Guardrails.project(fd,cancelled:cancelled) { return }
            while true {
                if cancelled() { throw CancellationError() }
                errno = 0
                guard let pointer = readdir(stream) else {
                    if errno != 0 { throw SafeFS.failure() }
                    break
                }
                var value = pointer.pointee
                let length = Int(value.d_namlen)
                guard let name = withUnsafeBytes(of: &value.d_name, { String(bytes: $0.prefix(length), encoding: .utf8) }),
                      Policy.safeName(name) else { continue }
                report.visited += 1
                if report.visited % 256 == 0, Date().timeIntervalSince(previous) > 0.15 {
                    previous = Date()
                    progress(ProgressUpdate(label: label, visited: report.visited,location:path,routineBytes:routineBytes))
                }
                let location = SafeFS.childPath(name, in: path)
                do {
                    let st = try SafeFS.child(name, in: fd)
                    guard st.device == device, st.uid == getuid(), !st.restricted else { continue }
                    if st.directory {
                        if deep, try autoreleasepool(invoking: { try SafeFS.ordinary(location, directory: true) }) {
                            try visit(location, depth: depth + 1, deep: true, personal: personal, expected: st.inode)
                        }
                        continue
                    }
                    guard st.regular, st.links == 1 else { continue }
                    if personal, try !autoreleasepool(invoking: { try SafeFS.ordinary(location, directory: false) }) { continue }
                    map.add(location,in:path,size:st.size,root:root)
                    guard policy.eligible(st) else { continue }
                    var proposed = policy.classifyCheckedFile(name, st, in:area)
                    if personal, policy.criteria.compare, st.size > Int64(policy.criteria.minimumKB)*1000 {
                        if candidates.count < 40_000 {
                            candidates.append(Entry(path:location,kind:.duplicate,reason:"",stamp:st,parent:parent.inode,primary:proposed))
                            // Matches have a separate budget. Wait for verification before
                            // spending a regular result slot on an old or large file.
                            continue
                        } else { comparisonLimited = true }
                    }
                    if policy.criteria.deep, proposed == .agent || proposed == .leftover {
                        if let invalid = try autoreleasepool(invoking:{ try inventory.checkPlist(location,st,agent:proposed == .agent) }) { proposed = invalid }
                    }
                    guard let kind = proposed else { continue }
                    if kind == .leftover && appFound((name as NSString).deletingPathExtension) { continue }
                    if kind.routine { routineBytes += st.size }
                    biggest.add(Entry(path: location, kind: kind, reason: policy.explanation(kind),
                                      stamp: st, parent: parent.inode))
                } catch is CancellationError { throw CancellationError() }
                catch { report.warn(location, error.localizedDescription) }
            }
        }

        var roots: [(String,String,Bool,Policy.Area)] = [
            (layout.caches, "User caches", true, .caches), (layout.logs, "Logs", true, .logs),
            (layout.preferences, "App leftovers", false, .preferences), (layout.agents, "Login items", false, .agents)
        ]
        if let folder = policy.criteria.folder { roots.append((folder, "Large & old files", true, .personal)) }
        for (path, title, deep, currentArea) in roots {
            area = currentArea
            root = path
            label = title
            progress(ProgressUpdate(label: label, visited: report.visited,location:path,routineBytes:routineBytes))
            let chosen = currentArea == .personal
            do {
                if chosen { try SafeFS.checkFolder(path, policy: policy, device: device, cancelled:cancelled) }
                try visit(path, depth: 0, deep: deep, personal: chosen)
            } catch is CancellationError { throw CancellationError() }
            catch let error as POSIXError where error.code == .ENOENT && !chosen { continue }
            catch { report.warn(path, error.localizedDescription) }
        }
        progress(ProgressUpdate(label:"Indexing files", visited:report.visited,routineBytes:routineBytes))
        report.space = map.finish()
        let extra = policy.criteria.deep ? try inventory.collect(report:&report) : []
        if comparisonLimited { report.warn("My Clutter","Comparison limited to the first 40,000 eligible files. Choose a smaller folder to check others.") }
        let scanned = report.visited
        let matches = try Matching(cancelled:cancelled,progress:{ message in
            progress(ProgressUpdate(label:message,visited:scanned))
        }).evaluate(candidates,report:&report)
        if cancelled() { throw CancellationError() }
        let keys = Set(matches.map(\.path))
        for candidate in candidates {
            if cancelled() { throw CancellationError() }
            if let kind = candidate.primary, !keys.contains(candidate.path) {
                biggest.add(Entry(path:candidate.path,kind:kind,reason:policy.explanation(kind),
                                  stamp:candidate.stamp,parent:candidate.parent))
            }
        }
        var result = biggest.heap
        biggest.heap = []
        report.items = []
        result.append(contentsOf:matches)
        result.append(contentsOf:extra)
        if report.space.limited { report.warn("Space Lens","Some small files are counted only in folder totals because the map reached its detail limit.") }
        result.sort { $0.size == $1.size ? $0.path < $1.path : $0.size > $1.size }
        if cancelled() { throw CancellationError() }
        report.items = result
        report.omitted = biggest.omitted
        report.omittedRoutineBytes = biggest.omittedRoutineBytes
        report.omittedRoutineEstimate = biggest.omittedRoutineEstimate
        report.omittedRoutineCount = biggest.omittedRoutineCount
        report.completed = Date()
        return report
    }
}
