import Darwin
import Foundation
import SQLite3

/// A receipt is metadata only. A path on its own never authorizes moving an item.
struct CleanupReceipt: Codable, Identifiable, Equatable {
    struct Stamp: Codable, Equatable {
        let device: dev_t
        let inode: ino_t
        let size: Int64
        let modified, modifiedNS, changed, changedNS: Int
        let mode: mode_t
        let flags: UInt32

        init(_ file: Fingerprint) {
            device = file.device
            inode = file.inode
            size = file.size
            modified = file.modified
            modifiedNS = file.modifiedNS
            changed = file.changed
            changedNS = file.changedNS
            mode = file.mode
            flags = file.flags
        }
    }

    let id: UUID
    let batch: UUID
    let date: Date
    let original: String
    let parent: ino_t?
    let size: Int64
    let folder: Bool
    let trashName: String?
    let stamp: Stamp?
    var name: String { (original as NSString).lastPathComponent }
}

struct CleanupHistoryRow: Identifiable {
    enum State: String {
        case available = "Ready to restore"
        case restored = "Restored"
        case conflict = "Name in use"
        case changed = "Changed or missing"
        case protected = "Protected location"
        case finder = "Check in Finder"
    }

    let receipt: CleanupReceipt
    let state: State
    var id: UUID { receipt.id }
}

/// Serial access to a private local database. Only one small page is decoded
/// at a time, even after a cleanup with thousands of items.
final class CleanupHistory: @unchecked Sendable {
    static let shared = CleanupHistory(layout: .current)
    static let pageSize = 50
    private let layout: HomeLayout
    private let lock = NSLock()
    private var db: OpaquePointer?
    private var recordingFailed = false
    private var trash: String { layout.home + "/.Trash" }
    private var unavailable: SweepError { SweepError("Cleanup history is unavailable. Use Finder to check the Trash.") }

    init(layout: HomeLayout) { self.layout = layout }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw unavailable }
    }

    private func connect() throws {
        guard db == nil else { return }
        let device = try SafeFS.homeDevice(layout)
        var path = layout.home
        var folder = try SafeFS.openPath(path, directory: true)
        defer { close(folder) }
        for part in ["Library", "Application Support", "LumaSweep History"] {
            guard mkdirat(folder, part, 0o700) == 0 || errno == EEXIST else { throw unavailable }
            path += "/" + part
            let next = try SafeFS.openPath(path, directory: true)
            close(folder)
            folder = next
            let directory = try SafeFS.info(folder)
            guard directory.uid == getuid(), directory.device == device,
                  part != "LumaSweep History" || directory.mode & 0o077 == 0 else { throw unavailable }
        }
        let name = "moves.sqlite"
        let fd = openat(folder, name, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw unavailable }
        defer { close(fd) }
        let file = try SafeFS.info(fd)
        guard file.regular, file.uid == getuid(), file.links == 1, file.device == device,
              file.mode & 0o077 == 0 else { throw unavailable }
        do {
            guard sqlite3_open_v2(path + "/" + name, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK
            else { throw unavailable }
            try execute("""
                PRAGMA journal_mode = WAL;
                PRAGMA synchronous = NORMAL;
                PRAGMA cache_size = -512;
                PRAGMA secure_delete = ON;
                CREATE TABLE IF NOT EXISTS moves (
                    n INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL,
                    receipt BLOB NOT NULL, restored INTEGER NOT NULL DEFAULT 0
                );
                CREATE TRIGGER IF NOT EXISTS trim_history AFTER INSERT ON moves
                    BEGIN DELETE FROM moves WHERE n <= NEW.n - 50000; END;
                """)
        } catch {
            sqlite3_close(db)
            db = nil
            throw error
        }
    }

    private func query<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw unavailable }
        defer { sqlite3_finalize(statement) }
        return try body(statement)
    }

    private func insert(_ receipt: CleanupReceipt) {
        lock.lock()
        defer { lock.unlock() }
        do {
            try connect()
            let data = try JSONEncoder().encode(receipt)
            try query("INSERT INTO moves(id, receipt) VALUES(?, ?)") { statement in
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                guard sqlite3_bind_text(statement, 1, receipt.id.uuidString, -1, transient) == SQLITE_OK,
                      data.withUnsafeBytes({ sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK,
                      sqlite3_step(statement) == SQLITE_DONE else { throw unavailable }
            }
        } catch {
            // Never turn a successful move into a failed cleanup or retry it.
            recordingFailed = true
        }
    }

    func trackMove(_ path: String, batch: UUID, estimatedBytes: Int64 = 0,
                   operation: () throws -> String?) throws {
        let folder = try SafeFS.openPath((path as NSString).deletingLastPathComponent, directory: true)
        defer { close(folder) }
        let file = try SafeFS.openPath(path, directory: false)
        defer { close(file) }
        let parent = try SafeFS.info(folder)
        let before = try SafeFS.info(file)
        guard before.device == parent.device,
              try SafeFS.child((path as NSString).lastPathComponent, in: folder) == before else {
            throw SweepError("This item changed before it could move to Trash.")
        }
        try Task.checkCancellation()
        let destination = try operation()
        // Even when macOS blocks listing Trash, we can still inspect our held
        // descriptor. Never guess a path when Finder resolves a name collision.
        let after = try? SafeFS.info(file)
        let leaf = destination.flatMap { value -> String? in
            guard value.hasPrefix(trash + "/") else { return nil }
            let name = String(value.dropFirst(trash.count + 1))
            return !name.isEmpty && !name.contains("/") && !name.utf8.contains(0)
                && name != "." && name != ".." ? name : nil
        }
        var stamp: CleanupReceipt.Stamp?
        if let after, before.device == after.device,
           before.inode == after.inode, before.size == after.size,
           before.modified == after.modified, before.modifiedNS == after.modifiedNS,
           before.mode == after.mode, before.flags == after.flags {
            stamp = .init(after)
        }
        insert(CleanupReceipt(id: UUID(), batch: batch, date: Date(), original: path,
                              parent: parent.inode, size: max(estimatedBytes, before.size),
                              folder: before.directory, trashName: leaf, stamp: stamp))
    }

    private func decode(_ statement: OpaquePointer) throws -> CleanupReceipt {
        let count = Int(sqlite3_column_bytes(statement, 0))
        guard count > 0, count <= 16_384, let bytes = sqlite3_column_blob(statement, 0) else { throw unavailable }
        return try JSONDecoder().decode(CleanupReceipt.self, from: Data(bytes: bytes, count: count))
    }

    struct Page {
        let rows: [CleanupHistoryRow]
        let more: Bool
        let incomplete: Bool
    }

    func page(_ index: Int = 0, excluded: Set<String> = []) throws -> Page {
        lock.lock()
        defer { lock.unlock() }
        try connect()
        let offset = min(1_000, max(0, index)) * Self.pageSize
        return try query("SELECT receipt, restored FROM moves ORDER BY n DESC LIMIT \(Self.pageSize+1) OFFSET \(offset)") { statement in
            var rows = [CleanupHistoryRow]()
            while true {
                try Task.checkCancellation()
                let result = sqlite3_step(statement)
                if result == SQLITE_DONE { return Page(rows: rows, more: false, incomplete: recordingFailed) }
                guard result == SQLITE_ROW else { throw unavailable }
                if rows.count == Self.pageSize { return Page(rows: rows, more: true, incomplete: recordingFailed) }
                let item = try decode(statement)
                let state = sqlite3_column_int(statement, 1) != 0 ? CleanupHistoryRow.State.restored
                    : inspect(item, excluded: excluded, move: false)
                rows.append(.init(receipt: item, state: state))
            }
        }
    }

    func clear() throws {
        lock.lock()
        defer { lock.unlock() }
        try connect()
        try execute("DELETE FROM moves; PRAGMA wal_checkpoint(TRUNCATE);")
        recordingFailed = false
    }

    /// Compare against the exact receipt the person reviewed before rechecking
    /// the filesystem. Skips are independent so one conflict can't hide a success.
    func restore(_ selection: [CleanupReceipt], confirmed: Bool, excluded: Set<String> = []) throws -> Int {
        guard confirmed, !selection.isEmpty, selection.count <= Self.pageSize,
              Set(selection.map(\.id)).count == selection.count else { throw SweepError("Review and confirm the selected files.") }
        lock.lock()
        defer { lock.unlock() }
        try connect()
        var restored = 0
        for item in selection {
            let matches = try? query("SELECT receipt FROM moves WHERE id='\(item.id.uuidString)' AND restored=0") {
                guard sqlite3_step($0) == SQLITE_ROW else { return false }
                return try decode($0) == item
            }
            guard matches == true, inspect(item, excluded: excluded, move: true) == .restored else { continue }
            restored += 1
            do { try execute("UPDATE moves SET restored=1 WHERE id='\(item.id.uuidString)'") }
            catch { recordingFailed = true }
        }
        return restored
    }

    private func inspect(_ item: CleanupReceipt, excluded: Set<String>, move: Bool) -> CleanupHistoryRow.State {
        guard !item.folder, let stamp = item.stamp, let leaf = item.trashName,
              Policy.safeName(leaf), !leaf.utf8.contains(0), !item.original.utf8.contains(0),
              let parent = item.parent else { return .finder }
        let policy = Policy(layout: layout, criteria: Criteria())
        let path = item.original
        let folder = (path as NSString).deletingLastPathComponent
        let name = item.name
        guard Policy.safeName(name), path == folder + "/" + name,
              !excluded.contains(where: { $0.caseInsensitiveCompare(path) == .orderedSame }) else { return .protected }
        do {
            let device = try SafeFS.homeDevice(layout)
            guard device == stamp.device else { return .protected }
            if policy.validFolder(path) {
                try SafeFS.checkFolder(folder, policy: policy, device: device)
            } else {
                guard let root = [layout.caches, layout.logs].first(where: { policy.relative(path, to: $0) != nil }),
                      let parts = policy.relative(path, to: root) else { return .protected }
                var location = root
                for part in [""] + parts.dropLast() {
                    if !part.isEmpty { location += "/" + part }
                    let fd = try SafeFS.openPath(location, directory: true)
                    defer { close(fd) }
                    guard try SafeFS.allowedDirectory(SafeFS.info(fd), device: device),
                          try !Guardrails.project(fd), try SafeFS.ordinary(location, directory: true) else { return .protected }
                }
            }
            let target = try SafeFS.openPath(folder, directory: true)
            defer { close(target) }
            let directory = try SafeFS.info(target)
            guard directory.inode == parent, SafeFS.allowedDirectory(directory, device: device) else { return .protected }
            var existing = stat()
            guard fstatat(target, name, &existing, AT_SYMLINK_NOFOLLOW) < 0, errno == ENOENT else { return .conflict }
            let bin = try SafeFS.openPath(trash, directory: false)
            defer { close(bin) }
            let info = try SafeFS.info(bin)
            guard info.directory, info.uid == getuid(), info.device == device else { return .finder }
            let fd = try SafeFS.openPath(trash + "/" + leaf, directory: false)
            defer { close(fd) }
            let current = try SafeFS.info(fd)
            guard policy.eligible(current), CleanupReceipt.Stamp(current) == stamp,
                  try SafeFS.ordinary(trash + "/" + leaf, directory: false),
                  try SafeFS.child(leaf, in: bin) == current else { return .changed }
            guard move else { return .available }
            // Ensure neither held folder was renamed away during inspection.
            // Keep the two verified directory descriptors through RENAME_EXCL.
            let destination = try SafeFS.openPath(folder, directory: true)
            defer { close(destination) }
            let source = try SafeFS.openPath(trash, directory: false)
            defer { close(source) }
            guard try SafeFS.info(destination) == directory, try SafeFS.info(source) == info,
                  try SafeFS.child(leaf, in: bin) == current, !Task.isCancelled else { return .changed }
            guard renameatx_np(bin, leaf, target, name, UInt32(RENAME_EXCL)) == 0 else {
                return errno == EEXIST ? .conflict : .finder
            }
            return .restored
        } catch let error as POSIXError where error.code == .ENOENT { return .changed }
        catch { return .finder }
    }
}
