import XCTest
@testable import LumaSweep

final class FolderChangesTests: XCTestCase {
    private let root = "/fixture/Downloads"
    private func report(_ files: [(String, Int64, MapFlags)], path: String? = nil) throws -> Report {
        var map = StorageMap()
        var folder = try map.makeRecord(path ?? root)
        folder.flags = .directory
        var children = try files.map { name, amount, flags in
            var file = try map.makeRecord(name)
            file.allocated = amount
            file.logical = 10_000
            file.flags = flags
            return file
        }
        try map.put(&children, into: &folder)
        var areas = [folder]
        try map.finish(&areas, files: files.count)
        var result = Report()
        result.space.storage = map
        return result
    }

    func testComparesByPathUsingAllocatedBytesAndStableRanking() throws {
        let a = try report([("old",150,[]), ("Photo",20,[.directory]), ("kept",70,[])])
        let b = try report([("kept",70,[]), ("Photo",170,[.directory]), ("new",70,[])])
        let diff = try XCTUnwrap(FolderChanges.compare(a, b, root: root))
        XCTAssertEqual(diff.rows.map(\.name), ["Photo","old","new"])
        XCTAssertEqual(diff.rows.map(\.delta), [150,-150,70])
        XCTAssertTrue(diff.rows[0].directory)
        XCTAssertNil(diff.rows[1].current)
        XCTAssertNil(diff.rows[2].previous)
        XCTAssertEqual(diff.filtered(.grew, matching: "photo").map(\.name), ["Photo"])
        XCTAssertEqual(diff.filtered(.shrank, matching: "").map(\.name), ["old"])
        XCTAssertTrue(try XCTUnwrap(FolderChanges.compare(a,a,root:root)).rows.isEmpty)
        XCTAssertNil(try FolderChanges.compare(a,b,root:"/fixture"))
        XCTAssertNil(try FolderChanges.compare(a,report([],path:"/another"),root:root))
    }

    func testIncompleteCoverageDoesNotInventNewOrMissingPaths() throws {
        let a = try report([("gone",100,[]), ("same",2,[]), ("hidden",5,[]), ("link",7,[.link])])
        var b = try report([("new",45,[]), ("same",5,[]), ("hidden",0,[.partial]), ("link",45,[])])
        b.warn(root, "Partial")
        for (first, second) in [(a,b),(b,a)] {
            let diff = try XCTUnwrap(FolderChanges.compare(first,second,root:root))
            XCTAssertTrue(diff.incomplete)
            XCTAssertEqual(diff.rows.map(\.name), ["same"])
        }
    }

    func testUnreliableItemsAndReplacedTypesAreExcluded() throws {
        let before = try report([("updated",8,[.directory]), ("cloud",10,[]), ("kept",20,[])])
        let after = try report([("updated",14,[]), ("cloud",0,[.placeholder]), ("kept",10,[.countedElsewhere])])
        let diff = try XCTUnwrap(FolderChanges.compare(before,after,root:root))
        XCTAssertTrue(diff.incomplete)
        XCTAssertTrue(diff.rows.isEmpty)
    }

    func testHugeFolderCountsEveryChangeAndBoundsOnlyDisplayRows() throws {
        let large = try report((0...FolderChanges.limit).map { ("file-\($0)",1,[]) })
        let diff = try XCTUnwrap(FolderChanges.compare(large,report([]),root:root))
        XCTAssertEqual(diff.totalChanges, FolderChanges.limit + 1)
        XCTAssertEqual(diff.rows.count, FolderChanges.limit)
        XCTAssertFalse(diff.incomplete)
    }

    @MainActor func testClosingMapAndClearingScanDiscardChanges() throws {
        let layout = HomeLayout(home: "/fixture")
        let store = Store(layout: layout)
        let initial = try report([])
        let final = try report([("new",45,[])])
        let changes = try XCTUnwrap(FolderChanges.compare(initial,final,root:root))
        for clear in [false,true] {
            store.showFolderMap(root, catalog: Catalog(final,layout:layout), changes: changes, openChanges: true)
            XCTAssertTrue(store.showingFolderChanges)
            XCTAssertNil(store.catalog)
            XCTAssertTrue(store.plan.items.isEmpty)
            if clear { store.reset() } else { store.closeFolderMap() }
            XCTAssertNil(store.folderChanges)
            XCTAssertFalse(store.showingFolderChanges)
        }
    }
}
