import Darwin
import XCTest
@testable import LumaSweep

final class DeepChangesTests: XCTestCase {
    private let root = "/fixture/Projects"
    private struct Item {
        let name: String
        let bytes: Int64
        let children: [Item]
        let flags: MapFlags

        init(_ name: String, _ bytes: Int64, _ flags: MapFlags = [], children: [Item]? = nil) {
            self.name = name
            self.bytes = bytes
            self.flags = children == nil ? flags : flags.union(.directory)
            self.children = children ?? []
        }
    }

    private func snapshot(_ items: [Item], partial: Bool = false) throws -> Report {
        var map = StorageMap()
        func build(_ item: Item) throws -> StorageMap.Record {
            var record = try map.makeRecord(item.name)
            record.allocated = item.bytes
            record.logical = 42
            record.flags = item.flags
            if !item.children.isEmpty {
                var children = try item.children.map(build)
                try map.put(&children, into: &record)
            }
            return record
        }
        var roots = [try build(Item(root, 0, partial ? .partial : [], children: items))]
        try map.finish(&roots, files: items.count)
        var report = Report()
        report.space.storage = map
        if partial { report.warn(root, "Incomplete") }
        return report
    }

    private func compare(_ a: Report, _ b: Report) throws -> DeepChanges {
        try XCTUnwrap(FolderChanges.compare(a, b, root: root, includeDeep: true)?.deep)
    }

    func testSmallFolderMatchesReorderedEquivalentNamesAndUnmatchedChildren() throws {
        let before = try snapshot([Item("old",90), Item("K",40), Item("café",10)])
        let after = try snapshot([Item("cafe\u{301}",70), Item("new",50), Item("K",10)])
        let result = try compare(before, after)
        XCTAssertFalse(result.incomplete)
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result.traversedEntries, 6)
        XCTAssertEqual(result.rows.map(\.delta), [-90, 60, 50, -30])
        XCTAssertEqual(result.growth, 110)
        XCTAssertEqual(result.reduction, 120)
    }

    func testSmallToIndexedTransitionInsideNestedRanges() throws {
        let prefix = Item("prefix", 9, children: [Item("file", 9)])
        let old = try snapshot([prefix, Item("folder", 6, children: [Item("a", 1), Item("b", 2), Item("c", 3)])])
        let new = try snapshot([prefix, Item("folder", 14, children: [
            Item("c", 3), Item("a", 5), Item("d", 4), Item("b", 2)
        ])])
        for (a, b, sign) in [(old, new, Int64(1)), (new, old, Int64(-1))] {
            let result = try compare(a, b)
            XCTAssertEqual(result.rows.map(\.path), [root + "/folder/a", root + "/folder/d"])
            XCTAssertEqual(result.rows.map(\.delta), [4 * sign, 4 * sign])
            XCTAssertEqual(result.traversedEntries, 13)
            XCTAssertFalse(result.incomplete)
        }
    }

    func testIncludesOffsettingNestedChangesWithoutCountingParentSizes() throws {
        let old = try snapshot([
            Item("Build", 300, children: [Item("a", 50), Item("b", 250)]),
            Item("Old", 180, children: [Item("a", 140)]),
            Item("empty", 0)
        ])
        let new = try snapshot([
            Item("Build", 300, children: [Item("a", 200), Item("b", 100)]),
            Item("New", 200, children: [Item("a", 170), Item("empty", 0)]),
            Item(".hidden", 10, .hidden)
        ])
        XCTAssertNil(try FolderChanges.compare(old, new, root: root)?.deep)
        let changes = try compare(old, new)
        XCTAssertEqual(changes.count, 5)
        XCTAssertEqual(changes.rows.map(\.path), ["New/a", "Build/a", "Build/b", "Old/a", ".hidden"].map { root + "/" + $0 })
        XCTAssertEqual(changes.rows.map(\.delta), [170, 150, -150, -140, 10])
        XCTAssertTrue(changes.rows.allSatisfy { !$0.directory })
        XCTAssertNil(changes.rows.first?.previous)
        XCTAssertNil(changes.rows[3].current)
        XCTAssertEqual(changes.growth, 330)
        XCTAssertEqual(changes.reduction, 290)
        XCTAssertFalse(changes.incomplete)
    }

    func testOnlyInfersAbsenceWithinCompleteSubtrees() throws {
        let old = try snapshot([
            Item("lost", 80), Item("bad", 150, .partial, children: [Item("missing", 100), Item("known", 50)]),
            Item("ok", 70, children: [Item("old", 70)])
        ], partial: true)
        let new = try snapshot([
            Item("bad", 230, children: [Item("new", 200), Item("known", 30)]),
            Item("ok", 150, children: [Item("new", 150)])
        ])
        for (a, b) in [(old, new), (new, old)] {
            let result = try compare(a, b)
            XCTAssertTrue(result.incomplete)
            XCTAssertEqual(result.rows.map(\.path), ["ok/new", "ok/old", "bad/known"].map { root + "/" + $0 })
        }
    }

    func testSkipsUnreliableRecordsAndTypeChangesInEitherDirection() throws {
        let flags: [MapFlags] = [.link, .otherVolume, .countedElsewhere, .multipleLinks, .placeholder,
                                 .unavailable, .partial, .specialFile]
        let old = try snapshot(flags.enumerated().map { Item("file-\($0.offset)", 40, $0.element) }
                                + [Item("swap", 120, children: [Item("child", 120)])])
        let new = try snapshot(flags.indices.map { Item("file-\($0)", 90) } + [Item("swap", 300)])
        for (a, b) in [(old, new), (new, old)] {
            let result = try compare(a, b)
            XCTAssertTrue(result.incomplete)
            XCTAssertEqual(result.count, 0)
        }
    }

    func testWideRootRetainsOnlyLargestFilesButTotalsIncludeAllChanges() throws {
        let n = FolderChanges.limit + 1
        let a = try snapshot([])
        let b = try snapshot((1...n).map { Item("f-\($0)", Int64($0)) })
        let overview = try XCTUnwrap(FolderChanges.compare(a, b, root: root, includeDeep: true))
        XCTAssertEqual(overview.totalChanges, n)
        XCTAssertEqual(overview.rows.count, FolderChanges.limit)
        XCTAssertEqual(overview.rows.last?.delta, 2)
        let result = try XCTUnwrap(overview.deep)
        XCTAssertFalse(result.incomplete)
        XCTAssertEqual(result.traversedEntries, n)
        XCTAssertEqual(result.count, n)
        XCTAssertEqual(result.growth, Int64(n * (n + 1) / 2))
        XCTAssertEqual(result.rows.count, 1_000)
        XCTAssertEqual(result.rows.map(\.delta), (n-999...n).reversed().map { Int64($0) })
    }

    func testDeepLongPathsAreMeasuredAndOverflowIsReported() throws {
        let name = String(repeating: "a", count: 48)
        var item = Item("leaf", 100)
        for _ in 0..<100 { item = Item(name, 100, children: [item]) }
        let empty = try snapshot([])
        let sibling = Item("short", 50, children: [Item("other", 50)])
        let result = try compare(empty, snapshot([item, sibling]))
        XCTAssertEqual(result.rows.map(\.path), [root + String(repeating: "/" + name, count: 100) + "/leaf", root + "/short/other"])
        XCTAssertEqual(result.traversedEntries, 103)
        XCTAssertFalse(result.incomplete)
        let huge = try compare(empty, snapshot([Item("huge", .max), Item("extra", 1)]))
        XCTAssertEqual(huge.growth, .max)
        XCTAssertTrue(huge.incomplete)
    }

    func testWideReorderedDirectoryRetainsEveryMatch() throws {
        let n = 61_000
        let old = try snapshot([Item("wide", 1, children: (0..<n).map { Item("f-\($0)", 1) })])
        let new = try snapshot([Item("wide", 1, children: (0..<n).map { Item("f-\($0)", $0 == n-1 ? 9 : 1) })])
        let changes = try compare(old, new)
        XCTAssertFalse(changes.incomplete)
        XCTAssertEqual(changes.traversedEntries, 2 * (n + 1))
        XCTAssertEqual(changes.rows.map(\.name), ["f-60999"])
        XCTAssertEqual(changes.growth, 8)
        XCTAssertEqual(changes.reduction, 0)
        let same = try compare(old, old)
        XCTAssertEqual(same.traversedEntries, 2 * (n + 1))
        XCTAssertEqual(same.count, 0)
        XCTAssertFalse(same.incomplete)
    }

    func testDuplicateSiblingNamesNeverPublishPartialPairs() throws {
        let bad = try snapshot([Item("bad", 5, children: [Item("a", 3), Item("a", 2)])])
        let other = try snapshot([Item("bad", 4, children: [Item("b", 4)])])
        let empty = try snapshot([])
        for (a, b) in [(bad, other), (other, bad), (bad, bad), (bad, empty), (empty, bad)] {
            let changes = try compare(a, b)
            XCTAssertTrue(changes.incomplete)
            XCTAssertTrue(changes.rows.isEmpty)
        }
    }

    func testReorderedCanonicalNamesMatchAndSkippedEntriesCount() throws {
        let before = try snapshot([Item("café", 20), Item("b", 40), Item("link", 5, .link)])
        let after = try snapshot([Item("cafe\u{301}", 60), Item("b", 40), Item("link", 10, .link)])
        let changes = try compare(before, after)
        XCTAssertTrue(changes.incomplete)
        XCTAssertEqual(changes.traversedEntries, 6)
        XCTAssertEqual(changes.rows.map(\.delta), [40])
        XCTAssertEqual(changes.rows.first?.previous, 20)
        XCTAssertEqual(changes.rows.first?.current, 60)
    }

    func testAliasFlagPropagatesToAncestorsWithoutHidingRegularFileChanges() throws {
        let old = try snapshot([])
        let new = try snapshot([
            Item("build", 400, children: [
                Item("data", 360, children: [Item("alias", 300, .multipleLinks), Item("regular", 60)]),
                Item("cache", 40, children: [Item("index", 40)])
            ])
        ])
        let map = try XCTUnwrap(new.space.storage)
        let base = try XCTUnwrap(map.child(0, of: map.root))
        let build = try XCTUnwrap(map.child(0, of: base))
        let data = try XCTUnwrap(map.child(0, of: build))
        let cache = try XCTUnwrap(map.child(1, of: build))
        for parent in [map.root, base, build, data] {
            XCTAssertTrue(parent.flags.contains(.containsMultipleLinks))
            XCTAssertTrue(parent.flags.isDisjoint(with: [.partial, .multipleLinks]))
        }
        XCTAssertFalse(cache.flags.contains(.containsMultipleLinks))
        let changes = try compare(old, new)
        XCTAssertTrue(changes.incomplete)
        XCTAssertEqual(changes.rows.map(\.name), ["regular", "index"])
    }

    func testDeepTraversalHonorsCancellation() async throws {
        let report = try snapshot([Item("file", 45)])
        let map = try XCTUnwrap(report.space.storage)
        let base = try XCTUnwrap(map.child(0, of: map.root))
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try DeepChanges.compare(map, map, left: base, right: base, partial: false)
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled comparison should not publish results")
        } catch is CancellationError { }
    }

    func testRealHardLinksAndReplacedRootAreNotReportedAsNewFiles() throws {
        let fm = FileManager.default
        let pointer = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(pointer) }
        let home = String(cString: pointer) + "/LumaDeepChanges-" + UUID().uuidString
        let folder = home + "/work"
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: home) }
        let layout = HomeLayout(home: home)
        func scan() throws -> Report {
            var report = Report()
            let walker = StorageWalker(home: layout, device: try SafeFS.homeDevice(layout),
                                       cancelled: { false }, progress: { _ in })
            try walker.run([folder], into: &report)
            return report
        }
        let baseline = try scan()
        let content = Data(repeating: 7, count: 8_192)
        XCTAssertTrue(fm.createFile(atPath: folder + "/file", contents: content))
        try fm.linkItem(atPath: folder + "/file", toPath: folder + "/alias")
        let linkScan = try scan()
        let map = try XCTUnwrap(linkScan.space.storage)
        XCTAssertTrue(map.root.flags.contains(.containsMultipleLinks))
        let direct = try XCTUnwrap(FolderChanges.compare(baseline, linkScan, root: folder, includeDeep: true))
        XCTAssertTrue(direct.rows.isEmpty)
        XCTAssertTrue(direct.incomplete)
        let links = try XCTUnwrap(direct.deep)
        XCTAssertTrue(links.incomplete)
        XCTAssertTrue(links.rows.isEmpty)
        try fm.moveItem(atPath: folder, toPath: home + "/old")
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: false)
        XCTAssertTrue(fm.createFile(atPath: folder + "/other", contents: content))
        let result = try XCTUnwrap(FolderChanges.compare(baseline, scan(), root: folder, includeDeep: true))
        XCTAssertTrue(result.incomplete)
        XCTAssertTrue(result.rows.isEmpty)
        let replacement = try XCTUnwrap(result.deep)
        XCTAssertTrue(replacement.incomplete)
        XCTAssertTrue(replacement.rows.isEmpty)
    }
}
