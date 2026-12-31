import Darwin
import Foundation

struct MapFlags: OptionSet {
    let rawValue: UInt16
    static let directory = Self(rawValue:1)
    static let link = Self(rawValue:2)
    static let countedElsewhere = Self(rawValue:4)
    static let partial = Self(rawValue:8)
    static let placeholder = Self(rawValue:16)
    static let otherVolume = Self(rawValue:32)
    static let hidden = Self(rawValue:64)
    static let unavailable = Self(rawValue:128)
    // Allocated bytes can migrate between aliases when enumeration order changes.
    // Flag the first hard link too, while keeping its allocation in the map.
    static let multipleLinks = Self(rawValue:256)
    static let specialFile = Self(rawValue:512)
    // Keep this separate from .partial: the directory is fully enumerable,
    // but its total depends on which alias was seen first.
    static let containsMultipleLinks = Self(rawValue:1024)
}

// A compact, immutable snapshot after publication. Store a leaf name once and
// a contiguous range of child records per folder, never one full path per file.
// Chunking avoids repeatedly copying millions of names during array growth.
struct StorageMap {
    struct FolderIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
    }
    fileprivate(set) var folderIdentity: FolderIdentity?
    struct Record {
        var allocated: Int64 = 0
        var logical: Int64 = 0
        var nameStart: UInt32 = 0
        var first: UInt32 = 0
        var count: UInt32 = 0
        var length: UInt16 = 0
        var flags: MapFlags = []
    }
    // The walker still sorts and aggregates full-width Records. Once published,
    // a typical file needs only three words. Small directories need three
    // additional words. All exceptional values keep their full-width record.
    private struct DirectoryRange {
        let first, count, logical: UInt32
    }
    private struct PackedRecord {
        let nameStart: UInt32
        let logicalOrIndex: UInt32
        // 11 bits of flags, 8 bits of UTF-8 length and 13 bits of 4 KiB blocks.
        static let blockShift = 19
        static let extended = UInt32(8191) << blockShift
        let metadata: UInt32

        init(_ record: Record, nextIndex: Int, nextDirectory: Int) {
            nameStart = record.nameStart
            let directory = record.flags.contains(.directory)
            if directory || (record.first == 0 && record.count == 0),
               record.length <= 255, record.flags.rawValue < 2048,
               record.allocated >= 0, record.allocated < 8191 * 4096,
               record.allocated.isMultiple(of: 4096), let size = UInt32(exactly: record.logical) {
                logicalOrIndex = directory ? UInt32(nextDirectory) : size
                metadata = UInt32(record.flags.rawValue) | UInt32(record.length) << 11
                    | UInt32(record.allocated / 4096) << Self.blockShift
            } else {
                logicalOrIndex = UInt32(nextIndex)
                metadata = Self.extended
            }
        }
    }
    private static let recordsPerPage = 16384
    private static let extendedPerPage = 4096
    private static let bytesPerPage = 524288
    private var records = [[PackedRecord]]()
    private var directories = [[DirectoryRange]]()
    private var directoryCount = 0
    private var extended = [[Record]]()
    private var extendedCount = 0
    private var names = [[UInt8]]()
    // A collision only evicts an entry. Never retain separate Strings or
    // coalesce filenames using Swift's Unicode-normalized equality.
    private struct NameRef {
        var start: UInt32 = 0
        var length: UInt16 = 0
    }
    private var recent = [NameRef]()
    private(set) var count = 0
    private(set) var root = SpaceNode(path:"",directory:true,size:0,files:0,logical:0)
    mutating func makeRecord(_ name: String) throws -> Record {
        let utf8 = name.utf8
        let length = utf8.count
        guard length <= Int(UInt16.max) else { throw SweepError("A file name is too long to index.") }
        if recent.isEmpty {
            recent = Array(repeating: NameRef(), count: 1_024)
        } else if recent.count == 1_024, names.count > 1 {
            recent = Array(repeating: NameRef(), count: 65_536)
        }
        let slot = name.hashValue & (recent.count - 1)
        let match = recent[slot]
        if length > 0, match.length == length,
           bytes(at: match.start, length: match.length).elementsEqual(utf8) {
            return Record(nameStart: match.start, length: match.length)
        }
        if names.isEmpty || names[names.count-1].count + length > Self.bytesPerPage {
            names.append([])
            names[names.count-1].reserveCapacity(Self.bytesPerPage)
        }
        let last = names.count - 1
        guard let start = UInt32(exactly:last * Self.bytesPerPage + names[last].count) else {
            throw SweepError("This folder exceeds the map’s name storage. Choose a smaller folder.")
        }
        names[last].append(contentsOf: utf8)
        recent[slot] = NameRef(start: start, length: UInt16(length))
        return Record(nameStart:start,length:UInt16(length))
    }
    private func bytes(at position: UInt32, length: UInt16) -> ArraySlice<UInt8> {
        if length == 0 { return [] }
        let start = Int(position)
        let offset = start % Self.bytesPerPage
        return names[start / Self.bytesPerPage][offset..<(offset+Int(length))]
    }
    func name(_ record: Record) -> String {
        String(decoding: bytes(at: record.nameStart, length: record.length), as: UTF8.self)
    }
    func sameName(_ lhs: Record, as rhs: Record, in other: StorageMap) -> Bool {
        let a = bytes(at: lhs.nameStart, length: lhs.length)
        let b = other.bytes(at: rhs.nameStart, length: rhs.length)
        if a.elementsEqual(b) { return true }
        // Preserve Dictionary<String, …> matching for canonically equivalent names.
        guard a.contains(where: { $0 >= 128 }) || b.contains(where: { $0 >= 128 }) else { return false }
        return String(decoding: a, as: UTF8.self) == String(decoding: b, as: UTF8.self)
    }
    mutating func put(_ children: inout [Record], into parent: inout Record,
                      cancelled: () -> Bool = { Task.isCancelled }) throws {
        guard count + children.count <= Int(UInt32.max) else {
            throw SweepError("Too many entries for one map. Choose a smaller folder.")
        }
        parent.first = UInt32(count)
        parent.count = UInt32(children.count)
        // Stable order for equal allocations without converting names back to paths.
        // One unusually large folder can otherwise keep sorting and allocating
        // long after the user has pressed Stop. Poll once per block of work.
        var comparisons = 0
        try children.sort {
            comparisons += 1
            if comparisons % Self.recordsPerPage == 0 && cancelled() { throw CancellationError() }
            if $0.allocated != $1.allocated { return $0.allocated > $1.allocated }
            return $0.logical > $1.logical
        }
        for child in children {
            if !child.flags.isDisjoint(with: [.multipleLinks, .countedElsewhere, .containsMultipleLinks]) {
                parent.flags.insert(.containsMultipleLinks)
            }
            if count % Self.recordsPerPage == 0 {
                if cancelled() { throw CancellationError() }
                records.append([])
                records[records.count-1].reserveCapacity(Self.recordsPerPage)
            }
            let packed = PackedRecord(child, nextIndex: extendedCount, nextDirectory: directoryCount)
            if packed.metadata == PackedRecord.extended {
                if extendedCount % Self.extendedPerPage == 0 {
                    extended.append([])
                    extended[extended.count-1].reserveCapacity(Self.extendedPerPage)
                }
                extended[extended.count-1].append(child)
                extendedCount += 1
            } else if child.flags.contains(.directory) {
                if directoryCount % Self.extendedPerPage == 0 {
                    directories.append([])
                    directories[directories.count-1].reserveCapacity(Self.extendedPerPage)
                }
                directories[directories.count-1].append(DirectoryRange(
                    first: child.first, count: child.count, logical: UInt32(child.logical)))
                directoryCount += 1
            }
            records[records.count-1].append(packed)
            count += 1
        }
    }
    mutating func finish(_ areas: inout [Record], files: Int) throws {
        var all = Record(flags:.directory)
        for area in areas { all.add(area) }
        try put(&areas,into:&all)
        recent = []
        root = SpaceNode(path:"",directory:true,size:all.allocated,files:files,
                         logical:all.logical,range:Int(all.first)..<count,flags:all.flags)
    }
    // For comparisons, read a leaf without expanding its entire path.
    func record(at index: Int) -> Record {
        let entry = records[index / Self.recordsPerPage][index % Self.recordsPerPage]
        if entry.metadata == PackedRecord.extended {
            let i = Int(entry.logicalOrIndex)
            return extended[i / Self.extendedPerPage][i % Self.extendedPerPage]
        }
        var record = Record(allocated: Int64(entry.metadata >> PackedRecord.blockShift) * 4096,
                      logical: Int64(entry.logicalOrIndex), nameStart: entry.nameStart,
                      length: UInt16((entry.metadata >> 11) & 255),
                      flags: MapFlags(rawValue: UInt16(entry.metadata & 2047)))
        if record.flags.contains(.directory) {
            let i = Int(entry.logicalOrIndex)
            let range = directories[i / Self.extendedPerPage][i % Self.extendedPerPage]
            record.first = range.first
            record.count = range.count
            record.logical = Int64(range.logical)
        }
        return record
    }
    func child(_ index: Int, of parent: SpaceNode) -> SpaceNode? {
        // Navigation may still reference a parent from an older, larger snapshot.
        guard parent.range.lowerBound >= 0, parent.range.upperBound <= count,
              index >= 0, index < parent.range.count else { return nil }
        let i = parent.range.lowerBound + index
        let row = record(at: i)
        let leaf = name(row)
        let path = parent.path.isEmpty ? leaf : parent.path + "/" + leaf
        return SpaceNode(path:path,directory:row.flags.contains(.directory),size:row.allocated,
                         files:0,logical:row.logical,range:Int(row.first)..<(Int(row.first)+Int(row.count)),flags:row.flags)
    }
}

private extension StorageMap.Record {
    mutating func add(_ child: Self) {
        let (a,overflowA) = allocated.addingReportingOverflow(child.allocated)
        let (l,overflowL) = logical.addingReportingOverflow(child.logical)
        allocated = overflowA ? .max : a
        logical = overflowL ? .max : l
        if child.flags.contains(.partial) || overflowA || overflowL { flags.insert(.partial) }
    }
}

// Only open directories. Bulk metadata and fallback fstatat calls both
// read entries relative to an open parent, without following symbolic links.
final class StorageWalker {
    private typealias Record = StorageMap.Record
    private struct Identity: Hashable { let device: dev_t; let inode: ino_t }
    private final class Frame {
        let fd: Int32
        private let stream: UnsafeMutablePointer<DIR>?
        private let reader: MapDirectoryReader?
        var hasFreshIdentity: Bool { reader?.fresh == true }
        let path: String
        let device: dev_t
        var row: Record
        var children = [Record]()
        init(fd: Int32, path: String, expected: StorageMap.FolderIdentity, row: Record) throws {
            let current = try SafeFS.info(fd)
            guard current.device == expected.device, current.inode == expected.inode,
                  current.directory, current.flags & UInt32(SF_DATALESS) == 0 else {
                throw SweepError("The folder changed or is no longer stored locally.")
            }
            // APFS directory sizes are a useful hint for batching. Use the
            // lightweight stream on tiny folders. Correctness is independent
            // of this threshold and all entries are visited on both paths.
            var descriptor = fd
            var bulk: MapDirectoryReader?
            if current.size >= 96 {
                let candidate = MapDirectoryReader(fd: fd)
                do {
                    try candidate.refill()
                    bulk = candidate
                } catch {
                    descriptor = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    guard descriptor >= 0 else { throw SafeFS.failure() }
                }
            }
            reader = bulk
            if bulk == nil {
                guard let stream = fdopendir(descriptor) else {
                    let failure = SafeFS.failure()
                    if descriptor != fd { close(descriptor) }
                    throw failure
                }
                self.stream = stream
            } else { stream = nil }
            if descriptor != fd { close(fd) }
            self.fd = descriptor
            self.path = path
            self.device = current.device
            self.row = row
            self.row.allocated = current.allocated
            if current.flags & UInt32(UF_HIDDEN) != 0 { self.row.flags.insert(.hidden) }
        }
        func append(_ leaf: Record) { row.add(leaf); children.append(leaf) }
        func next() throws -> MapDirectoryReader.Entry? {
            if let reader { return try reader.next() }
            guard let stream else { throw SafeFS.failure(EIO) }
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw SafeFS.failure() }
                return nil
            }
            let length = Int(entry.pointee.d_namlen)
            guard let name = withUnsafeBytes(of: &entry.pointee.d_name, {
                String(bytes: $0.prefix(length), encoding: .utf8)
            }) else { throw MapDirectoryReader.InvalidName() }
            return .init(name: name, regularFile: nil)
        }
        deinit {
            if let stream { closedir(stream) } else { close(fd) }
        }
    }
    private var count = 0
    private var last: UInt64 = 0
    private let home: HomeLayout
    private let device: dev_t
    private let cancelled: () -> Bool
    private let progress: (ProgressUpdate) -> Void

    init(home: HomeLayout, device: dev_t, cancelled: @escaping () -> Bool, progress: @escaping (ProgressUpdate) -> Void) {
        self.home = home
        self.device = device
        self.cancelled = cancelled
        self.progress = progress
    }

    private func update(_ path: String) {
        last = DispatchTime.now().uptimeNanoseconds
        progress(ProgressUpdate(label:"Measuring storage",visited:count,location:path))
    }

    private func start(_ path: String, expected: StorageMap.FolderIdentity, fd: Int32, row: Record) throws -> Frame {
        do { return try Frame(fd:fd,path:path,expected:expected,row:row) }
        catch { close(fd); throw error }
    }

    func run(_ roots: [String], into report: inout Report) throws {
        count = report.visited
        var pacing = MapPacing()
        let pace = !Thread.isMainThread
        let providers = [home.home + "/Library/CloudStorage", home.home + "/Library/Mobile Documents"]
        // These are per-scan values. An earlier snapshot, including a cancelled
        // traversal, must never cause a hard link to be omitted on rescan.
        var seen = Set<Identity>()
        var map = StorageMap()
        var files = 0
        var areas = [Record]()
        for path in roots {
            if cancelled() { throw CancellationError() }
            update(path)
            if cancelled() { throw CancellationError() }
            let first: Frame
            do {
                let fd = try SafeFS.openPath(path,directory:true)
                let info: Fingerprint
                var area: Record
                do {
                    info = try SafeFS.info(fd)
                    guard info.device == device || (roots.count > 1 && path == home.machine+"/System/Applications") else {
                        throw SweepError("This location is on a different volume.")
                    }
                    area = try map.makeRecord(path)
                    if roots.count == 1 { map.folderIdentity = .init(device: info.device, inode: info.inode) }
                    area.flags = .directory
                    area.allocated = info.allocated
                } catch { close(fd); throw error }
                first = try start(path,expected:.init(device:info.device,inode:info.inode),fd:fd,row:area)
            } catch let error as POSIXError where roots.count > 1 && path != home.home && error.code == .ENOENT {
                continue // Optional shared location is not installed.
            } catch {
                if roots.count == 1 { throw error }
                // Keep the unavailable root in the wider map so the rollup
                // and the row reflect the same partial coverage as the issue list.
                var unavailable = try map.makeRecord(path)
                unavailable.flags = [.directory,.partial,.unavailable]
                areas.append(unavailable)
                report.warn(path,error.localizedDescription,limit:10000)
                continue
            }
            var stack = [first]
            while let folder = stack.last {
                if cancelled() { throw CancellationError() }
                let entry: MapDirectoryReader.Entry?
                do {
                    entry = try folder.next()
                } catch {
                    report.warn(folder.path, error.localizedDescription, limit: 10000)
                    folder.row.flags.insert(.partial)
                    if error is MapDirectoryReader.InvalidName { continue }
                    entry = nil
                }
                guard let entry else {
                    try map.put(&folder.children,into:&folder.row,cancelled:cancelled)
                    stack.removeLast()
                    if let parent = stack.last { parent.append(folder.row) }
                    else { areas.append(folder.row) }
                    continue
                }
                let leaf = entry.name
                if leaf == "." || leaf == ".." { continue }
                // The test machine tree is mounted inside its synthetic home.
                if home.systemRoot == nil && folder.path == home.home && leaf == "FixtureSystem" && roots.count > 1 { continue }
                count += 1
                if count.isMultiple(of: 256) {
                    if pace { pacing.yieldIfBusy() }
                    if DispatchTime.now().uptimeNanoseconds &- last > 250_000_000 { update(folder.path) }
                    if cancelled() { throw CancellationError() }
                }
                var row = try map.makeRecord(leaf)
                if let file = entry.regularFile, file.device == folder.device {
                    if leaf.hasPrefix(".") || file.flags & UInt32(UF_HIDDEN) != 0 { row.flags.insert(.hidden) }
                    row.allocated = file.allocated
                    row.logical = file.size
                    files += 1
                    folder.append(row)
                    continue
                }
                do {
                    // For a plain local directory the batch already supplied
                    // the identity. Still use O_NOFOLLOW and verify the device,
                    // inode, type and residency before reading any children.
                    if let id = entry.directory, id.device == folder.device, folder.hasFreshIdentity,
                       !providers.contains(where: { folder.path.utf8.starts(with:$0.utf8) }) {
                        row.flags.insert(.directory)
                        if leaf.hasPrefix(".") { row.flags.insert(.hidden) }
                        let fd = openat(folder.fd,leaf,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                        do {
                            guard fd >= 0 else { throw SafeFS.failure() }
                            let child = try start(folder.path + "/" + leaf,expected:id,fd:fd,row:row)
                            stack.append(child)
                            continue
                        } catch {
                            // Keep the directory's own allocation in partial
                            // totals when access is denied but stat is allowed.
                            if let info = try? SafeFS.child(leaf,in:folder.fd), info.directory,
                               info.device == id.device, info.inode == id.inode {
                                row.allocated = info.allocated
                                if info.flags & UInt32(SF_DATALESS) != 0 { row.flags.insert(.placeholder) }
                                if info.flags & UInt32(UF_HIDDEN) != 0 { row.flags.insert(.hidden) }
                            }
                            throw error
                        }
                    }
                    let info = try SafeFS.child(leaf,in:folder.fd)
                    if info.directory { row.flags.insert(.directory) }
                    if !info.directory && info.links > 1 { row.flags.insert(.multipleLinks) }
                    if !info.directory && !info.regular && info.mode & S_IFMT != S_IFLNK {
                        row.flags.insert(.specialFile)
                    }
                    if leaf.hasPrefix(".") || info.flags & UInt32(UF_HIDDEN) != 0 { row.flags.insert(.hidden) }
                    if info.flags & UInt32(SF_DATALESS) != 0 { row.flags.insert(.placeholder) }
                    if info.device != folder.device {
                        row.flags.insert(.otherVolume)
                        throw SweepError("Mounted volume. Only the selected volume is measured.")
                    }
                    if !info.directory && info.links > 1 && !seen.insert(Identity(device:info.device,inode:info.inode)).inserted {
                        row.flags.insert(.countedElsewhere)
                    } else {
                        row.allocated = info.allocated
                        if info.regular { row.logical = max(0,info.size); files += 1 }
                        if info.mode & S_IFMT == S_IFLNK { row.flags.insert(.link) }
                    }
                    if info.directory {
                        if row.flags.contains(.placeholder) {
                            throw SweepError("Online-only folder. Contents weren’t downloaded.")
                        }
                        let fd = openat(folder.fd,leaf,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                        guard fd >= 0 else { throw SafeFS.failure() }
                        let id = StorageMap.FolderIdentity(device:info.device,inode:info.inode)
                        let child = try start(folder.path + "/" + leaf,expected:id,fd:fd,row:row)
                        stack.append(child)
                        continue
                    }
                } catch {
                    row.flags.formUnion([.partial,.unavailable])
                    report.warn(folder.path + "/" + leaf,error.localizedDescription,limit:10000)
                }
                folder.append(row)
            }
        }
        if cancelled() { throw CancellationError() }
        try map.finish(&areas,files:files)
        report.space = SpaceIndex()
        report.space.storage = map
        report.space.total = map.root.logical ?? 0
        report.visited = count
        report.completed = Date()
    }
}
