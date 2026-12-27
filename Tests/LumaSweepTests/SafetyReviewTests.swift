import Darwin
import XCTest
@testable import LumaSweep

// Only observe the final handoff. No file ever goes to the real Trash.
private final class ReviewTrash: TrashMoving {
    var calls = [String]()
    func move(_ url: URL) throws { calls.append(url.path) }
}

final class SafetyReviewTests: XCTestCase {
    private let fm = FileManager.default
    private var home: String!
    private var layout: HomeLayout { HomeLayout(home: home) }
    private var folder: String { home + "/Downloads" }
    private var policy: Policy {
        Policy(layout: layout, criteria: Criteria(folder: folder, deep: false, compare: true, minimumKB: 0))
    }

    override func setUpWithError() throws {
        let root = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(root) }
        home = String(cString: root) + "/LumaReview-\(UUID())"
        for path in [layout.caches, layout.logs, layout.preferences, layout.agents, folder] {
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        guard let home, (home as NSString).lastPathComponent.hasPrefix("LumaReview-") else { return }
        try fm.removeItem(atPath: home)
    }

    private func file(_ path: String, age: Int = 10) throws {
        let url = URL(fileURLWithPath: path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 42, count: 4096).write(to: url)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(age) * 86400)], ofItemAtPath: path)
    }

    private func scan() throws -> Report {
        try FolderScanner(policy: policy, appFound: { _ in false }).run()
    }

    private func copyToReview() throws -> Entry {
        try file(folder + "/A/document.dat", age: 11)
        try file(folder + "/B/copy.dat", age: 8)
        let report = try scan()
        return try XCTUnwrap(report.items.first { $0.kind == .duplicate && $0.selectable })
    }

    func testBackupsAndKeyMaterialAreNeverCleanupCandidates() throws {
        for path in ["Phone Backups/save.dat", "ProjectBackups/old.dat", "vault.BAK.gz", "store.sql.xz",
                     "id_ecdsa", "id_dsa", "Key.p8", "keys.ppk", "store.jks"] {
            try file(layout.caches + "/" + path)
        }
        let cache = layout.caches + "/preview.cache"
        try file(cache)
        XCTAssertEqual(try scan().items.filter(\.selectable).map(\.path), [cache])
    }

    func testReferenceBecomingAProjectBlocksDuplicateCleanup() throws {
        let copy = try copyToReview()
        let anchor = try XCTUnwrap(copy.match?.anchor)
        let referenceParent = (anchor as NSString).deletingLastPathComponent
        XCTAssertNotEqual(referenceParent, (copy.path as NSString).deletingLastPathComponent)
        try file(referenceParent + "/.git/HEAD")
        let trash = ReviewTrash()
        let result = try Cleanup(policy: policy, trash: trash)
            .perform(Plan(items: [copy]), confirmed: true, personalApproved: true)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testStaleComparisonOptionsBlockDuplicateCleanup() throws {
        let copy = try copyToReview()
        for compare in [false, true] {
            var rules = policy.criteria
            rules.compare = compare
            rules.minimumKB = compare ? 100 : 0
            let trash = ReviewTrash()
            let cleanup = Cleanup(policy: Policy(layout: layout, criteria: rules), trash: trash)
            let result = try cleanup.perform(Plan(items: [copy]), confirmed: true, personalApproved: true)
            XCTAssertEqual(result.failures.count, 1)
            XCTAssertTrue(trash.calls.isEmpty)
        }
    }

    func testStopDuringValidationPreventsLastMove() throws {
        try file(layout.caches + "/preview.cache")
        let entry = try XCTUnwrap(scan().items.first { $0.kind == .cache })
        let trash = ReviewTrash()
        var checks = 0
        let cleanup = Cleanup(policy: policy, trash: trash, cancelled: {
            checks += 1
            return checks > 1
        })
        let result = try cleanup.perform(Plan(items: [entry]), confirmed: true, personalApproved: false)
        XCTAssertTrue(result.stopped)
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertTrue(trash.calls.isEmpty)
    }
}

extension SafetyReviewTests {
    @MainActor private func reviewStore(_ fixture: HomeLayout) -> Store {
        Store(layout: fixture, mover: ReviewTrash(), loginHooks: LoginHooks(
            status: { .notRegistered }, change: { _ in XCTFail("Unexpected login change") }
        ))
    }

    @MainActor func testFailedRefreshClearsStaleDiskReading() throws {
        let store = reviewStore(HomeLayout(home: home + "/Missing"))
        store.disk = Disk(total: 100, free: 50)
        store.refresh()
        XCTAssertNil(store.disk)
        XCTAssertNotNil(store.diskIssue)
        try fm.createDirectory(atPath: store.layout.home, withIntermediateDirectories: true)
        store.refresh()
        XCTAssertNotNil(store.disk)
        XCTAssertNil(store.diskIssue)
    }

    @MainActor func testStopInvalidatesOrdinaryScanAndFolderValidationImmediately() async throws {
        let store = reviewStore(layout)
        store.criteria = Criteria(deep: false, compare: false)
        try file(layout.caches + "/original.cache")
        store.report = try scan()
        let original = try XCTUnwrap(store.catalog)
        store.selection.bulk(original.report.items, include: true)
        try file(layout.caches + "/new.cache")
        store.scan()
        XCTAssertTrue(store.scanning)
        store.stop()
        XCTAssertFalse(store.busy)
        XCTAssertFalse(store.stopping)
        store.navigate(.files)
        store.selectFolder(folder)
        XCTAssertTrue(store.checkingFolder)
        store.stop()
        XCTAssertFalse(store.busy)
        XCTAssertFalse(store.stopping)
        store.stop() // An idle stop must not block a future operation.
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(store.stopping)
        XCTAssertNil(store.criteria.folder)
        XCTAssertNil(store.error)
        XCTAssertEqual(store.catalog?.id, original.id)
        XCTAssertEqual(store.plan.items.count, 1)
    }

    func testIssueSearchUsesSavedPathsAndReasonsInReportOrder() throws {
        var report = Report()
        for i in 0...10_000 {
            report.warn("/Fixture/\(i)/Folder", i % 100 == 0 ? "Online-only folder" : "Permission denied", limit: 10_000)
        }
        XCTAssertEqual(report.problemCount, 10_001)
        let issues = report.issues
        XCTAssertEqual(try issues.matchingIssues("  \n").count, 10_000)
        XCTAssertEqual(try issues.matchingIssues(" /100/fOLDER ").map(\.id), [issues[100].id])
        let cloud = try issues.matchingIssues("ONLINE-ONLY")
        XCTAssertEqual(cloud.count, 100)
        XCTAssertEqual(cloud.first?.id, issues.first?.id)
        XCTAssertEqual(cloud.last?.id, issues[9900].id)
        XCTAssertTrue(try issues.matchingIssues("/10000/").isEmpty)
    }
}
