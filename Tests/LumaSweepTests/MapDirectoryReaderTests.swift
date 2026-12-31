import Darwin
import XCTest
@testable import LumaSweep

final class MapDirectoryReaderTests: XCTestCase {
    func testOnlyCompleteSingleLinkLocalFilesUseBulkSizes() throws {
        // Darwin's FSOPT_PACK_INVAL_ATTRS layout, with space for a short name.
        var bytes = [UInt8](repeating: 0, count: 84)
        func put<T>(_ value: T, _ offset: Int) {
            bytes.withUnsafeMutableBytes { $0.storeBytes(of:value, toByteOffset:offset, as:T.self) }
        }
        func entry() throws -> MapDirectoryReader.Entry {
            try bytes.withUnsafeBytes { try MapDirectoryReader.parse($0) }
        }
        put(UInt32(84), 0)
        put(UInt32.max, 4)
        put(UInt32.max, 16)
        put(Int32(48), 28)
        put(UInt32(3), 32)
        put(VREG.rawValue, 40)
        put(UInt32(1), 56)
        put(Int64(4096), 60)
        put(Int64(18), 68)
        bytes[76] = 65
        bytes[77] = 66
        XCTAssertEqual(try entry().regularFile?.allocated, 4096)
        XCTAssertEqual(try entry().regularFile?.size, 18)
        let good = bytes
        let exceptions: [(Int, UInt32)] = [
            (16, ~UInt32(ATTR_FILE_LINKCOUNT)), (24, UInt32(EACCES)), (40, VDIR.rawValue),
            (40, VLNK.rawValue), (44, UInt32(UF_COMPRESSED)), (44, UInt32(SF_DATALESS)), (56, 2)
        ]
        for (offset, value) in exceptions {
            bytes = good
            put(value, offset)
            let fallback = try entry()
            XCTAssertEqual(fallback.name, "AB")
            XCTAssertNil(fallback.regularFile)
            XCTAssertNil(fallback.directory)
        }
        bytes = good
        put(VDIR.rawValue, 40)
        put(UInt32(0), 16)
        put(dev_t(9), 36)
        put(ino_t(31), 48)
        XCTAssertEqual(try entry().directory, .init(device:9, inode:31))
        XCTAssertNil(try entry().regularFile)
        // APFS omits all file-only slots in a directory record.
        put(Int32(28), 28)
        bytes[56] = 65
        bytes[57] = 66
        XCTAssertEqual(try entry().directory, .init(device:9, inode:31))
        XCTAssertEqual(try entry().name, "AB")
        for flag in [UInt32(SF_FIRMLINK), UInt32(SF_DATALESS), UInt32(UF_HIDDEN)] {
            put(flag, 44)
            XCTAssertNil(try entry().directory)
        }
        for badByte: UInt8 in [0, 47, 255] {
            bytes = good
            bytes[76] = badByte
            XCTAssertThrowsError(try entry()) { XCTAssertTrue($0 is MapDirectoryReader.InvalidName) }
        }
    }

    func testBulkMetadataMatchesNoFollowStat() throws {
        // Existing source files provide a read-only fixture on the build volume.
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for path in [project.path, project.appendingPathComponent("Sources/LumaSweep").path] {
            let fd = try SafeFS.openPath(path, directory: true)
            defer { close(fd) }
            let reader = MapDirectoryReader(fd: fd)
            var found = Set<String>()
            var fast = 0
            while let entry = try reader.next() {
                XCTAssertTrue(found.insert(entry.name).inserted)
                if let id = entry.directory {
                    let reference = try SafeFS.child(entry.name, in: fd)
                    XCTAssertTrue(reference.directory)
                    XCTAssertEqual(reference.flags, 0)
                    XCTAssertEqual(id.device, reference.device)
                    XCTAssertEqual(id.inode, reference.inode)
                }
                if let info = entry.regularFile {
                    let reference = try SafeFS.child(entry.name, in: fd)
                    XCTAssertEqual(info.inode, reference.inode)
                    XCTAssertEqual(info.device, reference.device)
                    XCTAssertEqual(info.flags, reference.flags)
                    XCTAssertEqual(info.size, reference.size)
                    XCTAssertEqual(info.allocated, reference.allocated)
                    XCTAssertEqual(reference.links, 1)
                    XCTAssertTrue(reference.regular)
                    fast += 1
                }
            }
            XCTAssertEqual(found, Set(try FileManager.default.contentsOfDirectory(atPath: path)))
            XCTAssertGreaterThan(fast, 0)
        }
    }

    func testMalformedRecordsFailSafely() {
        for length in [0, 3, 24, 35, 36, 128] {
            let buffer = [UInt8](repeating: 255, count: length)
            XCTAssertThrowsError(try buffer.withUnsafeBytes { try MapDirectoryReader.parse($0) })
        }
    }

    func testChangeBeyondFormerCombinedMapLimit() throws {
        guard ProcessInfo.processInfo.environment["LUMA_LARGE_COMPARISON"] == "1" else { return }
        let root = "/fixture"
        let folders = 4100, files = 1000
        func snapshot(_ updated: Bool) throws -> Report {
            var map = StorageMap()
            var top = try map.makeRecord(root)
            top.flags = .directory
            var directories = [StorageMap.Record]()
            for i in 0..<folders {
                var folder = try map.makeRecord("group-\(i)")
                folder.flags = .directory
                var children = [StorageMap.Record]()
                for j in 0..<files {
                    var file = try map.makeRecord("data-\(j)")
                    file.allocated = updated && i == folders - 1 && j == files - 1 ? 8192 : 4096
                    children.append(file)
                }
                try map.put(&children, into: &folder)
                // Preserving equal folder totals also exercises the no-pruning rule.
                directories.append(folder)
            }
            try map.put(&directories, into: &top)
            var roots = [top]
            try map.finish(&roots, files: folders * files)
            var report = Report()
            report.space.storage = map
            return report
        }
        let a = try snapshot(false)
        let b = try snapshot(true)
        let deep = try XCTUnwrap(FolderChanges.compare(a, b, root: root, includeDeep: true)?.deep)
        XCTAssertEqual(deep.traversedEntries, 2 * folders * (files + 1))
        XCTAssertFalse(deep.incomplete)
        XCTAssertEqual(deep.count, 1)
        XCTAssertEqual(deep.rows.first?.path, "/fixture/group-4099/data-999")
        XCTAssertEqual(deep.growth, 4096)
    }
}
