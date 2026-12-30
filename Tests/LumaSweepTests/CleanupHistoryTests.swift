import Darwin
import XCTest
@testable import LumaSweep

/// Use a private fixture directory for both ends of each move. Never touch the real Trash.
final class CleanupHistoryTests: XCTestCase {
    private let fm = FileManager.default
    private var root: String!
    private var history: CleanupHistory!
    private var home: HomeLayout { HomeLayout(home: root) }
    private var folder: String { root + "/Downloads" }
    private var trash: String { root + "/.Trash" }
    private let batch = UUID()
    private let data = Data("fixture".utf8)

    override func setUpWithError() throws {
        let directory = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(directory) }
        root = String(cString: directory) + "/HistoryTest-" + UUID().uuidString
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: trash, withIntermediateDirectories: true)
        history = CleanupHistory(layout: home)
    }

    override func tearDownWithError() throws {
        history = nil
        if let root, (root as NSString).lastPathComponent.hasPrefix("HistoryTest-") {
            try fm.removeItem(atPath: root)
        }
    }

    private func move(_ name: String, binName: String? = nil, from directory: String? = nil) throws {
        let original = (directory ?? folder) + "/" + name
        let destination = trash + "/" + (binName ?? name)
        try data.write(to: URL(fileURLWithPath: original))
        try history.trackMove(original, batch: batch) {
            try fm.moveItem(atPath: original, toPath: destination)
            return destination
        }
    }

    func testDurableBulkUndoUsesActualTrashNameAndRequiresConfirmation() throws {
        try move("First.txt", binName: "First 2.txt")
        try move("Second.mov")
        history = CleanupHistory(layout: home)
        let page = try history.page()
        XCTAssertFalse(page.incomplete)
        XCTAssertEqual(page.rows.map(\.state), [.available, .available])
        let items = page.rows.map(\.receipt)
        XCTAssertEqual(Set(items.map(\.batch)), [batch])
        XCTAssertEqual(items.first?.size, Int64(data.count))
        XCTAssertThrowsError(try history.restore(items, confirmed: false))
        XCTAssertFalse(fm.fileExists(atPath: folder + "/First.txt"))
        XCTAssertEqual(try history.restore(items, confirmed: true), 2)
        XCTAssertEqual(fm.contents(atPath: folder + "/First.txt"), data)
        XCTAssertEqual(fm.contents(atPath: folder + "/Second.mov"), data)
        XCTAssertEqual(try history.page().rows.map(\.state), [.restored, .restored])
        XCTAssertEqual(try history.restore(items, confirmed: true), 0)
    }

    func testClearOnlyForgetsMovesAndFailedMoveIsNeverRecorded() throws {
        let file = folder + "/Denied.txt"
        try data.write(to: URL(fileURLWithPath: file))
        XCTAssertThrowsError(try history.trackMove(file, batch: batch) { throw SweepError("Denied") })
        try move("First.txt")
        let items = try history.page().rows.map(\.receipt)
        XCTAssertEqual(items.count, 1)
        try history.clear()
        XCTAssertTrue(try history.page().rows.isEmpty)
        XCTAssertEqual(try history.restore(items, confirmed: true), 0)
        XCTAssertEqual(fm.contents(atPath: trash + "/First.txt"), data)
    }

    func testRevalidatesExclusionsConflictsReplacementAndChangesAfterReview() throws {
        for name in ["ok", "new", "replace", "modify", "gone", "skip", "link"] { try move(name) }
        let reviewed = try history.page().rows.map(\.receipt)
        let other = Data("another".utf8)
        try other.write(to: URL(fileURLWithPath: folder + "/new"))
        try fm.moveItem(atPath: trash + "/replace", toPath: root + "/elsewhere")
        try data.write(to: URL(fileURLWithPath: trash + "/replace"))
        try other.write(to: URL(fileURLWithPath: trash + "/modify"))
        try fm.removeItem(atPath: trash + "/gone")
        try fm.createSymbolicLink(atPath: folder + "/link", withDestinationPath: root + "/absent")
        XCTAssertEqual(try history.restore(reviewed, confirmed: true, excluded: [folder + "/SKIP"]), 1)
        XCTAssertEqual(fm.contents(atPath: folder + "/new"), other)
        XCTAssertEqual(fm.contents(atPath: folder + "/ok"), data)
        XCTAssertFalse(fm.fileExists(atPath: root + "/absent"))
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: trash)), ["new", "replace", "modify", "skip", "link"])
    }

    func testRejectsSymlinkedAndReplacedOriginalParents() throws {
        try move("A.txt")
        let items = try history.page().rows.map(\.receipt)
        try fm.moveItem(atPath: folder, toPath: root + "/Original")
        try fm.createSymbolicLink(atPath: folder, withDestinationPath: root + "/Original")
        XCTAssertEqual(try history.restore(items, confirmed: true), 0)
        try fm.removeItem(atPath: folder)
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: false)
        XCTAssertEqual(try history.restore(items, confirmed: true), 0)
        XCTAssertEqual(fm.contents(atPath: trash + "/A.txt"), data)
    }

    func testFoldersAndUntrustedDestinationsAreFinderOnly() throws {
        let directory = folder + "/node_modules"
        try fm.createDirectory(atPath: directory, withIntermediateDirectories: false)
        try history.trackMove(directory, batch: batch, estimatedBytes: 900_000) {
            try fm.moveItem(atPath: directory, toPath: trash + "/node_modules")
            return trash + "/node_modules"
        }
        let original = folder + "/File.txt"
        try data.write(to: URL(fileURLWithPath: original))
        try history.trackMove(original, batch: batch) {
            try fm.moveItem(atPath: original, toPath: root + "/File.txt")
            return trash + "/../File.txt"
        }
        let rows = try history.page().rows
        XCTAssertEqual(rows.map(\.state), [.finder, .finder])
        XCTAssertEqual(rows.last?.receipt.size, 900_000)
        XCTAssertEqual(try history.restore(rows.map(\.receipt), confirmed: true), 0)
    }

    func testRejectsSymlinkInPlaceOfTrashOrTrashedFile() throws {
        try move("One.txt")
        let selection = try history.page().rows.map(\.receipt)
        let otherBin = root + "/Other"
        try fm.moveItem(atPath: trash, toPath: otherBin)
        try fm.createSymbolicLink(atPath: trash, withDestinationPath: otherBin)
        XCTAssertEqual(try history.restore(selection, confirmed: true), 0)
        try fm.removeItem(atPath: trash)
        try fm.moveItem(atPath: otherBin, toPath: trash)
        try fm.moveItem(atPath: trash + "/One.txt", toPath: root + "/Guide.txt")
        try fm.createSymbolicLink(atPath: trash + "/One.txt", withDestinationPath: root + "/Guide.txt")
        XCTAssertEqual(try history.restore(selection, confirmed: true), 0)
        XCTAssertFalse(fm.fileExists(atPath: folder + "/One.txt"))
        XCTAssertEqual(fm.contents(atPath: root + "/Guide.txt"), data)
    }

    func testUnsafeHistoryLocationDoesNotRedirectOrRetryAMove() throws {
        try fm.createDirectory(atPath: home.support, withIntermediateDirectories: true)
        let link = home.support + "/LumaSweep History"
        try fm.createSymbolicLink(atPath: link, withDestinationPath: folder)
        try move("One.txt")
        XCTAssertThrowsError(try history.page())
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: folder).isEmpty)
        XCTAssertEqual(fm.contents(atPath: trash + "/One.txt"), data)
        try fm.removeItem(atPath: link)
        let page = try history.page()
        XCTAssertTrue(page.incomplete)
        XCTAssertTrue(page.rows.isEmpty)
    }

    func testBoundedPagesAndEligibleCaches() throws {
        try fm.createDirectory(atPath: home.caches, withIntermediateDirectories: true)
        for i in 0...CleanupHistory.pageSize { try move("cache\(i)", from: home.caches) }
        let first = try history.page()
        XCTAssertEqual(first.rows.count, CleanupHistory.pageSize)
        XCTAssertTrue(first.more)
        let next = try history.page(1)
        XCTAssertFalse(next.more)
        XCTAssertEqual(next.rows.count, 1)
        XCTAssertEqual(next.rows.first?.state, .available)
        XCTAssertEqual(try history.restore(next.rows.map(\.receipt), confirmed: true), 1)
    }
}
