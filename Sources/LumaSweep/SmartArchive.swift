import Foundation
import CryptoKit
import Darwin

/// A local index only. Every path and file is checked again when it is used.
struct ArchiveRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let original: String
    let parent: ino_t
    let folder: String
    let volume: String
    let size: Int64
    let digest: Data
    let saved: Date

    var name: String { (original as NSString).lastPathComponent }
    var copy: String { folder + "/" + name }
    static let key = "archive.catalogue.v1"

    static func load(from defaults: UserDefaults?) -> [Self] {
        guard let data = defaults?.data(forKey: key),
              let records = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        var seen = Set<UUID>()
        return records.filter { seen.insert($0.id).inserted }
    }

    static func save(_ records: [Self], to defaults: UserDefaults?) throws {
        guard let defaults else { throw SweepError("The local archive index is unavailable.") }
        if records.isEmpty { defaults.removeObject(forKey: key) }
        else { defaults.set(try JSONEncoder().encode(records), forKey: key) }
    }
}

struct ArchiveSource {
    let path: String
    let stamp: Fingerprint
    let parent: ino_t
}

/// Only a fresh copy creates this in-memory receipt. Reopening the catalogue
/// never grants permission to remove an original.
struct ArchiveReceipt {
    let record: ArchiveRecord
    let originalStamp: Fingerprint
    let copyStamp: Fingerprint
}

struct SmartArchive {
    let layout: HomeLayout
    var excluded = Set<String>()
    var trash: TrashMoving = MacTrash()
    var volumeID: (String) throws -> String = externalVolume
    private var policy: Policy { Policy(layout: layout, criteria: Criteria()) }
    private var changed: SweepError { SweepError("A file, folder or drive changed. Nothing was replaced. Check both locations.") }

    static func externalVolume(_ path: String) throws -> String {
        guard path.hasPrefix("/Volumes/"), path.dropFirst("/Volumes/".count).split(separator: "/").dropFirst()
            .allSatisfy({ Policy.safeName(String($0)) }) else {
            throw SweepError("Choose a regular folder on an external drive.")
        }
        let values = try URL(fileURLWithPath: path, isDirectory: true).resourceValues(
            forKeys: [.volumeIsLocalKey, .volumeIsInternalKey, .volumeUUIDStringKey])
        guard values.volumeIsLocal == true, values.volumeIsInternal == false,
              let uuid = values.volumeUUIDString, !uuid.isEmpty else {
            throw SweepError("Choose a folder on a mounted local external drive with a volume ID.")
        }
        return uuid
    }

    private func archiveFolder(_ folder: String) throws -> (String, Fingerprint) {
        guard folder.hasPrefix("/"), !folder.utf8.contains(0),
              folder.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw SweepError("Choose an ordinary folder outside hidden and protected locations.")
        }
        let fd = try SafeFS.openPath(folder, directory: true)
        defer { close(fd) }
        let volume = try volumeID(folder)
        let stamp = try SafeFS.info(fd)
        guard !stamp.restricted, try SafeFS.ordinary(folder, directory: true) else { throw changed }
        return (volume, stamp)
    }

    private func isExcluded(_ path: String) -> Bool {
        excluded.contains { $0.caseInsensitiveCompare(path) == .orderedSame }
    }

    private func parentOfOriginal(_ path: String) throws -> Fingerprint {
        guard policy.validFolder(path), !isExcluded(path) else {
            throw SweepError("Choose a non-excluded personal file inside a local folder in your home.")
        }
        let folder = (path as NSString).deletingLastPathComponent
        try SafeFS.checkFolder(folder, policy: policy, device: SafeFS.homeDevice(layout))
        return try stamp(folder, directory: true)
    }

    private func stamp(_ path: String, directory: Bool = false) throws -> Fingerprint {
        let fd = try SafeFS.openPath(path, directory: directory)
        defer { close(fd) }
        return try SafeFS.info(fd)
    }

    func prepare(_ path: String) throws -> ArchiveSource {
        let parent = try parentOfOriginal(path)
        let file = try stamp(path)
        guard file.device == parent.device, policy.eligible(file), try SafeFS.ordinary(path, directory: false) else {
            throw SweepError("Choose an ordinary, nonempty local file. Links, cloud items and executables stay protected.")
        }
        return ArchiveSource(path: path, stamp: file, parent: parent.inode)
    }

    func archive(_ source: ArchiveSource, folder: String) throws -> ArchiveReceipt {
        let current = try prepare(source.path)
        guard current.parent == source.parent, current.stamp == source.stamp else { throw changed }
        let (volume, destination) = try archiveFolder(folder)
        let path = folder + "/" + (source.path as NSString).lastPathComponent
        let hash = try transfer(source.path, expected: source.stamp, into: path, parent: destination)
        guard try archiveFolder(folder).0 == volume else { throw changed }
        let record = ArchiveRecord(id: UUID(), original: source.path, parent: source.parent, folder: folder,
                                   volume: volume, size: source.stamp.size, digest: hash, saved: Date())
        return ArchiveReceipt(record: record, originalStamp: source.stamp, copyStamp: try stamp(path))
    }

    private func archivedFile(_ record: ArchiveRecord) throws -> Fingerprint {
        let (volume, folder) = try archiveFolder(record.folder)
        guard volume == record.volume, Policy.safeName(record.name) else { throw changed }
        let file = try stamp(record.copy)
        guard file.size == record.size, file.device == folder.device,
              try SafeFS.ordinary(record.copy, directory: false) else { throw changed }
        return file
    }

    func restore(_ record: ArchiveRecord) throws {
        let destination = try parentOfOriginal(record.original)
        guard destination.inode == record.parent else { throw changed }
        let copy = try archivedFile(record)
        _ = try transfer(record.copy, expected: copy, into: record.original, parent: destination,
                         requiredDigest: record.digest)
    }

    func trashOriginal(_ receipt: ArchiveReceipt, confirmed: Bool) throws {
        guard confirmed else { throw SweepError("Confirm moving the verified original to Trash.") }
        let record = receipt.record
        let original = try prepare(record.original)
        let copy = try archivedFile(record)
        guard copy == receipt.copyStamp, original.stamp == receipt.originalStamp, original.parent == record.parent,
              try digest(record.copy, copy) == record.digest,
              try digest(record.original, original.stamp) == record.digest,
              try archivedFile(record) == copy,
              try prepare(record.original).parent == record.parent else { throw changed }
        let fd = try SafeFS.openPath(record.original, directory: false)
        defer { close(fd) }
        guard try SafeFS.info(fd) == receipt.originalStamp else { throw changed }
        try Task.checkCancellation()
        try trash.move(URL(fileURLWithPath: record.original, isDirectory: false))
    }

    private func digest(_ path: String, _ stamp: Fingerprint) throws -> Data {
        try CheckedRead.digest(Entry(path: path, kind: .large, reason: "", stamp: stamp, parent: 0))
    }

    /// Stage privately next to the destination. A failed copy never publishes
    /// partial data under the user's filename or overwrites an existing file.
    private func transfer(_ source: String, expected: Fingerprint, into destination: String,
                          parent: Fingerprint, requiredDigest: Data? = nil) throws -> Data {
        let folder = (destination as NSString).deletingLastPathComponent
        let name = (destination as NSString).lastPathComponent
        let directory = try SafeFS.openPath(folder, directory: true)
        defer { close(directory) }
        let held = try SafeFS.info(directory)
        guard held.device == parent.device, held.inode == parent.inode, Policy.safeName(name),
              !isExcluded(destination), expected.mode & 0o6111 == 0 else { throw changed }
        var previous = stat()
        guard fstatat(directory, name, &previous, AT_SYMLINK_NOFOLLOW) == -1 && errno == ENOENT else {
            throw SweepError("The destination already exists or can’t be checked. Existing files are never replaced.")
        }
        let temp = ".lumasweep-" + UUID().uuidString
        let tempPath = folder + "/" + temp
        let fd = openat(directory, temp, O_CREAT | O_EXCL | O_NOFOLLOW | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw SafeFS.failure() }
        var published = false
        defer {
            if !published, let opened = try? SafeFS.info(fd),
               let leaf = try? SafeFS.child(temp, in: directory),
               leaf.inode == opened.inode && leaf.device == opened.device {
                unlinkat(directory, temp, 0)
            }
            close(fd)
        }
        let hash = try CheckedRead.withFile(source, expected) { input -> Data in
            // Resource forks are separate data streams. A main-stream digest
            // alone would not verify them.
            let fork = fgetxattr(input.fileDescriptor, "com.apple.ResourceFork", nil, 0, 0, 0)
            guard fork == 0 || (fork < 0 && errno == ENOATTR) else {
                throw SweepError("Resource forks can’t be verified. Keep this file in its original location.")
            }
            let output = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            var remaining = expected.size
            var digest = SHA256()
            while remaining > 0 {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let data = try input.read(upToCount: Int(min(remaining, 1024 * 1024))),
                          !data.isEmpty else { throw changed }
                    digest.update(data: data)
                    try output.write(contentsOf: data)
                    remaining -= Int64(data.count)
                }
            }
            guard fcopyfile(input.fileDescriptor, fd, nil, copyfile_flags_t(COPYFILE_METADATA)) == 0,
                  fsync(fd) == 0 else { throw SafeFS.failure() }
            return Data(digest.finalize())
        }
        let written = try SafeFS.info(fd)
        guard requiredDigest == nil || hash == requiredDigest,
              written.size == expected.size, written.device == parent.device,
              try digest(tempPath, written) == hash,
              try stamp(source) == expected, try stamp(folder, directory: true).inode == parent.inode,
              try SafeFS.child(temp, in: directory) == written else { throw changed }
        try Task.checkCancellation()
        guard renameatx_np(directory, temp, directory, name, UInt32(RENAME_EXCL)) == 0 else { throw SafeFS.failure() }
        published = true
        guard try stamp(destination).inode == written.inode else { throw changed }
        return hash
    }
}
