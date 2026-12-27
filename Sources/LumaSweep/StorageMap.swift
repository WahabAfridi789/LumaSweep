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
}

// A compact, immutable snapshot after publication. Store a leaf name once and
// a contiguous range of child records per folder, never one full path per file.
// Chunking avoids repeatedly copying millions of names during array growth.
struct StorageMap {
    struct Record {
        var allocated: Int64 = 0
        var logical: Int64 = 0
        var nameStart: UInt32 = 0
        var first: UInt32 = 0
        var count: UInt32 = 0
        var length: UInt16 = 0
        var flags: MapFlags = []
    }
    private static let recordsPerPage = 16384
    private static let bytesPerPage = 524288
    private var records = [[Record]]()
    private var names = [[UInt8]]()
    private(set) var count = 0
    private(set) var root = SpaceNode(path:"",directory:true,size:0,files:0,logical:0)
    mutating func makeRecord(_ name: String) throws -> Record {
        let length = name.utf8.count
        guard length <= Int(UInt16.max) else { throw SweepError("A file name is too long to index.") }
        if names.isEmpty || names[names.count-1].count + length > Self.bytesPerPage {
            names.append([])
            names[names.count-1].reserveCapacity(Self.bytesPerPage)
        }
        let last = names.count - 1
        guard let start = UInt32(exactly:last * Self.bytesPerPage + names[last].count) else {
            throw SweepError("This folder exceeds the map’s name storage. Choose a smaller folder.")
        }
        names[last].append(contentsOf:name.utf8)
        return Record(nameStart:start,length:UInt16(length))
    }
    private func name(_ record: Record) -> String {
        let start = Int(record.nameStart)
        let offset = start % Self.bytesPerPage
        return String(decoding:names[start / Self.bytesPerPage][offset..<(offset+Int(record.length))],as:UTF8.self)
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
            if count % Self.recordsPerPage == 0 {
                if cancelled() { throw CancellationError() }
                records.append([])
                records[records.count-1].reserveCapacity(Self.recordsPerPage)
            }
            records[records.count-1].append(child)
            count += 1
        }
    }
    mutating func finish(_ areas: inout [Record], files: Int) throws {
        var all = Record(flags:.directory)
        for area in areas { all.add(area) }
        try put(&areas,into:&all)
        root = SpaceNode(path:"",directory:true,size:all.allocated,files:files,
                         logical:all.logical,range:Int(all.first)..<count,flags:all.flags)
    }
    func child(_ index: Int, of parent: SpaceNode) -> SpaceNode? {
        // Navigation may still reference a parent from an older, larger snapshot.
        guard parent.range.lowerBound >= 0, parent.range.upperBound <= count,
              index >= 0, index < parent.range.count else { return nil }
        let i = parent.range.lowerBound + index
        let row = records[i / Self.recordsPerPage][i % Self.recordsPerPage]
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

// Used exclusively for Space Lens. Only open directories. Every other object
// is measured by fstatat(AT_SYMLINK_NOFOLLOW) relative to an open parent.
final class StorageWalker {
    private typealias Record = StorageMap.Record
    private struct Identity: Hashable { let device: dev_t; let inode: ino_t }
    private final class Frame {
        let fd: Int32
        let stream: UnsafeMutablePointer<DIR>
        let path: String
        let device: dev_t
        var row: Record
        var children = [Record]()
        init(fd: Int32, path: String, expected: Fingerprint, row: Record) throws {
            let current = try SafeFS.info(fd)
            guard current.device == expected.device, current.inode == expected.inode,
                  current.directory, current.flags & UInt32(SF_DATALESS) == 0 else {
                throw SweepError("The folder changed or is no longer stored locally.")
            }
            guard let stream = fdopendir(fd) else { throw SafeFS.failure() }
            self.fd = fd
            self.stream = stream
            self.path = path
            self.device = current.device
            self.row = row
        }
        func append(_ leaf: Record) { row.add(leaf); children.append(leaf) }
        deinit { closedir(stream) }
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

    private func start(_ path: String, expected: Fingerprint, fd: Int32, row: Record) throws -> Frame {
        do { return try Frame(fd:fd,path:path,expected:expected,row:row) }
        catch { close(fd); throw error }
    }

    func run(_ roots: [String], into report: inout Report) throws {
        count = report.visited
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
                    area.flags = .directory
                    area.allocated = info.allocated
                } catch { close(fd); throw error }
                first = try start(path,expected:info,fd:fd,row:area)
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
                errno = 0
                guard let pointer = readdir(folder.stream) else {
                    if errno != 0 {
                        report.warn(folder.path,SafeFS.failure().localizedDescription,limit:10000)
                        folder.row.flags.insert(.partial)
                    }
                    try map.put(&folder.children,into:&folder.row,cancelled:cancelled)
                    stack.removeLast()
                    if let parent = stack.last { parent.append(folder.row) }
                    else { areas.append(folder.row) }
                    continue
                }
                var entry = pointer.pointee
                let length = Int(entry.d_namlen)
                let leaf = withUnsafeBytes(of:&entry.d_name) { String(bytes:$0.prefix(length),encoding:.utf8) }
                guard let leaf else {
                    report.warn(folder.path,"A file name could not be decoded.",limit:10000)
                    folder.row.flags.insert(.partial)
                    continue
                }
                if leaf == "." || leaf == ".." { continue }
                // The test machine tree is mounted inside its synthetic home.
                if home.systemRoot == nil && folder.path == home.home && leaf == "FixtureSystem" && roots.count > 1 { continue }
                count += 1
                if count % 512 == 0 && DispatchTime.now().uptimeNanoseconds &- last > 125_000_000 {
                    update(folder.path)
                    if cancelled() { throw CancellationError() }
                }
                var row = try map.makeRecord(leaf)
                do {
                    let info = try SafeFS.child(leaf,in:folder.fd)
                    if info.directory { row.flags.insert(.directory) }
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
                        let child = try start(folder.path + "/" + leaf,expected:info,fd:fd,row:row)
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
