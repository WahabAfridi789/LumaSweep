import XCTest
@testable import LumaSweep

final class PackedMapTests: XCTestCase {
    func testDirectoryRangesAcrossPagesAndExceptionalSizes() throws {
        var map = StorageMap()
        var rows = [StorageMap.Record]()
        for i in 0..<8_220 {
            var row = try map.makeRecord("item-\(i)")
            row.flags = [.directory, .hidden, .containsMultipleLinks]
            row.first = UInt32(i * 12)
            row.count = UInt32(i % 13)
            row.logical = i % 1400 == 0 ? Int64.max : Int64(UInt32.max) - Int64(i)
            row.allocated = i % 1700 == 0 ? 1 : 8192
            rows.append(row)
        }
        var parent = try map.makeRecord("parent")
        try map.put(&rows, into: &parent)
        for i in rows.indices { assertRecord(map.record(at:i), equals:rows[i]) }
    }

    private func assertRecord(_ actual: StorageMap.Record, equals expected: StorageMap.Record,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.allocated, expected.allocated, file: file, line: line)
        XCTAssertEqual(actual.logical, expected.logical, file: file, line: line)
        XCTAssertEqual(actual.nameStart, expected.nameStart, file: file, line: line)
        XCTAssertEqual(actual.first, expected.first, file: file, line: line)
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        XCTAssertEqual(actual.length, expected.length, file: file, line: line)
        XCTAssertEqual(actual.flags, expected.flags, file: file, line: line)
    }

    func testRoundTripPreservesInlineLimitsAndExceptionalValues() throws {
        var map = StorageMap()
        let cases: [(Int, Int64, Int64, MapFlags)] = [
            (0, 0, 0, []),
            (255, 8190 * 4096, Int64(UInt32.max), [.hidden, .multipleLinks, .countedElsewhere]),
            (256, 4096, 1, []),
            (65535, 8191 * 4096, 100, .link),
            (14, 512, 0, .specialFile),
            (7, 4097, 5, []),
            (30, 0, Int64(UInt32.max) + 1, []),
            (9, .max, .max, [.unavailable, .partial]),
            (2, 8191 * 4096, 0, []),
            (11, 8192, 4096, MapFlags(rawValue: 1 << 15)),
            (10, 4096, 4096, [.placeholder, .hidden, .partial, .unavailable])
        ]
        var files = try cases.map { length, allocated, logical, flags -> StorageMap.Record in
            var record = try map.makeRecord(String(repeating: "f", count: length))
            record.allocated = allocated
            record.logical = logical
            record.flags = flags
            return record
        }
        XCTAssertThrowsError(try map.makeRecord(String(repeating: "x", count: 65536)))
        var home = try map.makeRecord("/fixture")
        home.flags = .directory
        try map.put(&files, into: &home)
        var roots = [home]
        try map.finish(&roots, files: files.count)
        for (index, input) in files.enumerated() {
            let stored = map.record(at: index)
            assertRecord(stored, equals: input)
            XCTAssertEqual(map.name(stored), String(repeating: "f", count: Int(input.length)))
        }
        assertRecord(map.record(at: files.count), equals: home)
    }

    func testNameInterningIsByteExactAndComparisonPreservesUnicodeEquivalence() throws {
        var map = StorageMap()
        let composed = "caf\u{e9}"
        let decomposed = "cafe\u{301}"
        let one = try map.makeRecord(composed)
        let repeated = try map.makeRecord(composed)
        XCTAssertEqual(one.nameStart, repeated.nameStart)
        let another = try map.makeRecord(decomposed)
        XCTAssertNotEqual(one.nameStart, another.nameStart)
        XCTAssertEqual(Array(map.name(one).utf8), Array(composed.utf8))
        XCTAssertEqual(Array(map.name(another).utf8), Array(decomposed.utf8))
        var other = StorageMap()
        let distinct = try other.makeRecord("Cafe")
        let equivalent = try other.makeRecord(decomposed)
        let exact = try other.makeRecord(composed)
        XCTAssertTrue(map.sameName(one, as: equivalent, in: other))
        XCTAssertTrue(map.sameName(one, as: exact, in: other))
        XCTAssertFalse(map.sameName(one, as: distinct, in: other))
    }

    func testMixedRowsAcrossRecordNameAndOverflowPagesKeepTheirIndexes() throws {
        var map = StorageMap()
        let prefix = String(repeating: "z", count: 32)
        var files = try (0..<17_013).map { i -> StorageMap.Record in
            var record = try map.makeRecord(prefix + String(i))
            record.allocated = i.isMultiple(of: 2) ? 4096 : 512
            record.logical = Int64(i)
            return record
        }
        let first = try map.makeRecord("repeat.js")
        let second = try map.makeRecord("repeat.js")
        XCTAssertEqual(first.nameStart, second.nameStart)
        var root = try map.makeRecord("/fixture")
        root.flags = .directory
        try map.put(&files, into: &root)
        var areas = [root]
        try map.finish(&areas, files: files.count)
        let parent = try XCTUnwrap(map.child(0, of: map.root))
        for i in files.indices {
            let stored = map.record(at: i)
            assertRecord(stored, equals: files[i])
            XCTAssertEqual(map.name(stored), prefix + String(stored.logical))
        }
        XCTAssertEqual(parent.range, 0..<files.count)
        XCTAssertEqual(map.child(16_384, of: parent)?.path, "/fixture/" + prefix + String(files[16_384].logical))
    }
}
