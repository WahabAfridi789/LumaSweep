import Darwin
import Foundation
import XCTest
@testable import LumaSweep

final class MapReviewTests: XCTestCase {
    private let fm = FileManager.default
    private var base: String!
    private var layout: HomeLayout { HomeLayout(home:base) }

    override func setUpWithError() throws {
        let pointer = try XCTUnwrap(realpath(fm.temporaryDirectory.path,nil))
        defer { free(pointer) }
        base = String(cString:pointer) + "/LumaMapReview-" + UUID().uuidString
        try fm.createDirectory(atPath:base,withIntermediateDirectories:false)
    }
    override func tearDownWithError() throws {
        guard let base, (base as NSString).lastPathComponent.hasPrefix("LumaMapReview-") else { return }
        try fm.removeItem(atPath:base)
    }

    func testWideMapRetainsUnreadableRootAndMarksParentPartial() throws {
        let bad = layout.machine + "/Library"
        try fm.createDirectory(atPath:layout.machine,withIntermediateDirectories:true)
        try fm.createSymbolicLink(atPath:bad,withDestinationPath:base)
        let policy = Policy(layout:layout,criteria:Criteria(deep:true,wideMap:true))
        let report = try FolderScanner(policy:policy,appFound:{_ in false}).run()
        let map = try XCTUnwrap(report.space.storage)
        let roots = (0..<map.root.range.count).compactMap { map.child($0,of:map.root) }
        let unavailable = try XCTUnwrap(roots.first { $0.path == bad })
        XCTAssertTrue(unavailable.flags.contains([.partial,.unavailable]))
        XCTAssertTrue(map.root.flags.contains(.partial))
        XCTAssertTrue(report.issues.contains { $0.path == bad })
        XCTAssertFalse(roots.contains { $0.path == layout.machine + "/opt" })
        XCTAssertTrue(report.items.isEmpty)
    }

    func testRescanResetsHardLinkAndIndexState() throws {
        let path = base + "/.hidden"
        XCTAssertTrue(fm.createFile(atPath:path,contents:Data(repeating:1,count:4096)))
        try fm.linkItem(atPath:path,toPath:base + "/copy")
        let walker = StorageWalker(home:layout,device:try SafeFS.homeDevice(layout),
                                   cancelled:{false},progress:{ _ in })
        var first = Report()
        try walker.run([base],into:&first)
        var second = Report()
        try walker.run([base],into:&second)
        XCTAssertEqual(second.space.total,4096)
        XCTAssertEqual(first.space.storage?.count,second.space.storage?.count)
        XCTAssertEqual(first.space.storage?.root.size,second.space.storage?.root.size)
        XCTAssertEqual(second.space.storage?.root.files,1)
    }

    func testStaleNavigationRangeIsIgnoredAfterRescan() throws {
        var map = StorageMap()
        var roots = [try map.makeRecord("/fixture")]
        try map.finish(&roots,files:0)
        var stale = map.root
        stale.range = 200..<205
        XCTAssertNil(map.child(0,of:stale))
        stale.range = -1..<2
        XCTAssertNil(map.child(0,of:stale))
    }

    func testLargeSiblingSortCanBeCancelled() throws {
        var map = StorageMap()
        var parent = try map.makeRecord("/fixture")
        var rows = (0..<40_000).map { StorageMap.Record(allocated:Int64($0 % 13)) }
        XCTAssertThrowsError(try map.put(&rows,into:&parent,cancelled:{true})) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(map.count,0)
    }

    func testStopOnInitialProgressPreventsAnotherFolderOpen() throws {
        var cancel = false
        let walker = StorageWalker(home:layout,device:try SafeFS.homeDevice(layout),
                                   cancelled:{cancel},progress:{ _ in cancel = true })
        var report = Report()
        XCTAssertThrowsError(try walker.run([base + "/no-longer-present"],into:&report)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertNil(report.space.storage)
    }
}
