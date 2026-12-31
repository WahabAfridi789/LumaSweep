import Darwin
import Foundation

/// Only the read-only map uses bulk attributes. Cleanup still performs fresh
/// descriptor-relative checks. Ordinary folders supply an expected identity,
/// never a size. The opened directory is always checked with fstat.
final class MapDirectoryReader {
    // Only a decoded entry has advanced the cursor. A failed system call
    // with EILSEQ must stop this directory rather than retrying forever.
    struct InvalidName: LocalizedError {
        var errorDescription: String? { "A file name could not be decoded." }
    }

    // This narrow metadata type is only valid for a singly linked ordinary
    // file in the map. It cannot be passed as a verified cleanup fingerprint.
    struct RegularFile {
        let device: dev_t
        let inode: ino_t
        let flags: UInt32
        let allocated, size: Int64
    }
    struct Entry {
        let name: String
        let regularFile: RegularFile?
        var directory: StorageMap.FolderIdentity? = nil
    }

    private static let request: attrlist = {
        var list = attrlist()
        list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) |
            attrgroup_t(ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_FLAGS | ATTR_CMN_FILEID)
        list.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH)
        return list
    }()

    private let fd: Int32
    private let buffer: UnsafeMutableRawBufferPointer
    private var offset = 0
    private var remaining = 0
    private var finished = false
    private var readAt: UInt64 = 0

    // An ancestor's batch can sit on the stack while an entire subtree is
    // scanned. After even a short delay repeat the no-follow child stat.
    var fresh: Bool {
        clock_gettime_nsec_np(CLOCK_MONOTONIC) &- readAt < 1_000_000
    }

    // The caller owns the descriptor. Never mix readdir and getattrlistbulk
    // on the same open file description, even if the bulk request failed.
    init(fd: Int32) {
        self.fd = fd
        buffer = .allocate(byteCount: 16 * 1024, alignment: 8)
    }

    deinit { buffer.deallocate() }

    func refill() throws {
        var list = Self.request
        let result = getattrlistbulk(fd, &list, buffer.baseAddress!, buffer.count, UInt64(FSOPT_PACK_INVAL_ATTRS))
        guard result >= 0 else { throw SafeFS.failure() }
        readAt = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        remaining = Int(result)
        finished = result == 0
        offset = 0
    }

    func next() throws -> Entry? {
        if remaining == 0 && !finished { try refill() }
        guard remaining > 0 else { return nil }
        guard offset <= buffer.count - 4 else { throw SafeFS.failure(EIO) }
        let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        guard length >= 36, length <= buffer.count - offset else { throw SafeFS.failure(EIO) }
        let record = UnsafeRawBufferPointer(rebasing: buffer[offset..<(offset + length)])
        offset += length
        remaining -= 1
        return try Self.parse(record)
    }

    // Darwin packs fields at 4-byte alignment in attribute order. The length
    // and attribute_set_t occupy the first 24 bytes. PACK_INVAL_ATTRS fixes the
    // offsets even for unsupported fields, whose values must never be used.
    static func parse(_ bytes: UnsafeRawBufferPointer) throws -> Entry {
        guard bytes.count >= 36 else { throw SafeFS.failure(EIO) }
        let returned = bytes.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
        guard returned.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 else { throw SafeFS.failure(EIO) }
        let ref = bytes.loadUnaligned(fromByteOffset: 28, as: attrreference_t.self)
        let start = 28 + Int(ref.attr_dataoffset)
        let end = start + Int(ref.attr_length)
        guard start >= 36, end > start + 1, end <= bytes.count, bytes[end - 1] == 0 else { throw SafeFS.failure(EIO) }
        let raw = bytes[start..<(end - 1)]
        guard !raw.contains(where: { $0 == 0 || $0 == 47 }) else { throw InvalidName() }
        let decoded: String?
        if #available(macOS 15, *) {
            decoded = String(validating: raw, as: UTF8.self)
        } else {
            decoded = String(bytes: raw, encoding: .utf8)
        }
        guard let name = decoded else { throw InvalidName() }
        let fallback = Entry(name: name, regularFile: nil)
        // Directory names can start immediately after the common attributes
        // even with PACK_INVAL_ATTRS. Only regular files have the last 20 bytes.
        guard start >= 56,
              returned.commonattr & request.commonattr == request.commonattr,
              bytes.loadUnaligned(fromByteOffset: 24, as: UInt32.self) == 0 else { return fallback }
        let type = bytes.loadUnaligned(fromByteOffset: 40, as: UInt32.self)
        let flags = bytes.loadUnaligned(fromByteOffset: 44, as: UInt32.self)
        if type == VDIR.rawValue, flags == 0 {
            let id = StorageMap.FolderIdentity(device: bytes.loadUnaligned(fromByteOffset:36, as:dev_t.self),
                                               inode: bytes.loadUnaligned(fromByteOffset:48, as:ino_t.self))
            if id.inode != 0 { return Entry(name:name, regularFile:nil, directory:id) }
        }
        guard start >= 76, type == VREG.rawValue, returned.fileattr & request.fileattr == request.fileattr,
              bytes.loadUnaligned(fromByteOffset: 56, as: UInt32.self) == 1 else { return fallback }
        let allocation = bytes.loadUnaligned(fromByteOffset: 60, as: Int64.self)
        let logical = bytes.loadUnaligned(fromByteOffset: 68, as: Int64.self)
        guard flags & UInt32(SF_DATALESS | UF_COMPRESSED) == 0,
              allocation >= 0, allocation % 512 == 0, logical >= 0 else { return fallback }
        return Entry(name: name, regularFile: RegularFile(
            device: bytes.loadUnaligned(fromByteOffset: 36, as: dev_t.self),
            inode: bytes.loadUnaligned(fromByteOffset: 48, as: ino_t.self),
            flags: flags, allocated: allocation, size: logical))
    }
}
