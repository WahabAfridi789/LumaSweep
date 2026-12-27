import XCTest
import Darwin
@testable import LumaSweep

// Every test uses a new local home and a private stand-in for Finder's Trash.
private struct QABin: TrashMoving {
    let home: String
    func move(_ url: URL) throws {
        guard url.path.hasPrefix(home + "/") else { throw SweepError("Outside the test home.") }
        try FileManager.default.moveItem(atPath: url.path, toPath: home + "/Bin/" + UUID().uuidString)
    }
}

final class IndependentQA: XCTestCase {
    private let fm = FileManager.default
    private var home: String!
    private var layout: HomeLayout { HomeLayout(home: home) }
    private var chosen: String { home + "/Sample" }
    private var policy: Policy {
        Policy(layout: layout, criteria: Criteria(folder: chosen, megabytes: 1, days: 30, deep: true, compare: false))
    }

    override func setUpWithError() throws {
        let root = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(root) }
        home = String(cString: root) + "/LumaQA-" + UUID().uuidString
        for dir in [layout.caches, layout.logs, chosen, home + "/Bin"] {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        guard let home, (home as NSString).lastPathComponent.hasPrefix("LumaQA-") else { return }
        try fm.removeItem(atPath: home)
    }

    private func age(_ path: String, days: Int = 60) throws {
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(days)*86400)], ofItemAtPath: path)
    }

    @discardableResult private func seed(_ path: String, _ count: Int, sparse: Bool = false) throws -> String {
        let url = URL(fileURLWithPath: path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 3, count: sparse ? 1 : count).write(to: url)
        if sparse { XCTAssertEqual(truncate(path, off_t(count)), 0) }
        try age(path)
        return path
    }

    @MainActor private func model() -> Store {
        let store = Store(layout: layout, mover: QABin(home: home), loginHooks: LoginHooks(
            status: { .notRegistered }, change: { _ in XCTFail("Unexpected login request") }))
        store.criteria = policy.criteria
        return store
    }

    @MainActor private func settle(_ store: Store) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while store.busy && ContinuousClock.now < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertFalse(store.busy)
        XCTAssertNil(store.error)
    }

    @MainActor func testMixedInventorySparseSavingsAndExclusions() async throws {
        let big = try seed(layout.caches + "/Sketch/render.cache", 12_000_000, sparse: true)
        try seed(layout.logs + "/Sketch/window.log", 4_000)
        try seed(layout.backup + "/Phone/backup.data", 19_000_000, sparse: true)
        try seed(layout.machine + "/Library/Caches/SystemData/chunk", 9_000)
        try seed(chosen + "/Book.pdf", 3_000)
        let store = model()
        let report = try FolderScanner(policy: policy, appFound: { _ in false }).run()
        store.report = report
        store.lastScan = store.criteria
        let cache = try XCTUnwrap(report.items.first { $0.path == big })
        let personal = try XCTUnwrap(report.items.first { $0.kind.personal })
        XCTAssertEqual(Set(report.items.map(\.kind)), [.cache, .logs, .old, .backups, .machineCache])
        XCTAssertEqual(store.junk.count, 2)
        XCTAssertEqual(store.junk.size, 12_004_000)
        XCTAssertEqual(store.summary(.cleanup).count, 2)
        XCTAssertEqual(store.summary(.cleanup).size, store.junk.size)
        XCTAssertEqual(store.junk.estimate, min(12_000_000, cache.stamp.allocated) + 4_000)
        XCTAssertTrue(store.plan.items.isEmpty)
        store.navigate(.cleanup)
        store.search = "window"
        XCTAssertEqual(store.visibleItems.count, 1)
        XCTAssertEqual(store.junk.size, 12_004_000, "Searching must not change scan totals.")
        store.selection.bulk(report.items, include: true)
        XCTAssertEqual(store.plan.items.count, 2)
        XCTAssertEqual(store.plan.estimate, store.junk.estimate)
        store.selection.toggle(personal)
        XCTAssertEqual(store.plan.personalCount, 1)
        XCTAssertEqual(store.plan.logicalSize, 12_007_000)
        XCTAssertEqual(store.junk.size, 12_004_000)
        store.review()
        store.selection.exclude(cache)
        XCTAssertEqual(store.junk.size, 4_000)
        XCTAssertEqual(store.junk.estimate, 4_000)
        XCTAssertEqual(store.plan.logicalSize, 7_000)
        store.confirm(personal: true)
        XCTAssertFalse(store.busy, "A changed selection cannot reuse an older review.")
        store.panel = nil
        store.selection.allow(big)
        XCTAssertEqual(store.junk.size, 12_004_000)
        XCTAssertFalse(store.plan.paths.contains(big))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: home + "/Bin").isEmpty)
    }

    @MainActor func testResultCapDoesNotInventSelectableBytes() async throws {
        for i in 1...4 { try seed(layout.caches + "/extra\(i)", i * 1000) }
        try seed(chosen + "/Older.pdf", 6_000)
        try seed(layout.backup + "/Phone/file", 7_000)
        let report = try FolderScanner(policy: policy, appFound: { _ in false }, limit: 2).run()
        let store = model()
        store.report = report
        store.selection.bulk(report.items, include: true)
        XCTAssertEqual(report.omittedRoutineCount, 3)
        XCTAssertEqual(report.omittedRoutineBytes, 6_000)
        XCTAssertEqual(report.omittedRoutineEstimate, 6_000)
        XCTAssertEqual(store.junk.count, 1)
        XCTAssertEqual(store.junk.size, 4_000)
        XCTAssertEqual(store.plan.estimate, 4_000)
        XCTAssertEqual(store.junk.size + report.omittedRoutineBytes, 10_000)
    }

    @MainActor func testStopAndRescanKeepExclusionsAndReplaceTotals() async throws {
        try seed(layout.caches + "/draft.cache", 3_000)
        try seed(layout.logs + "/draft.log", 1_000)
        let store = model()
        store.scan()
        try await settle(store)
        let items = try XCTUnwrap(store.report?.items)
        store.selection.bulk(items, include: true)
        let log = try XCTUnwrap(items.first { $0.kind == .logs })
        store.selection.exclude(log)
        try seed(layout.caches + "/second.cache", 4_000)
        store.scan()
        store.stop()
        try await settle(store)
        XCTAssertEqual(store.report?.items, items)
        XCTAssertEqual(store.plan.logicalSize, 3_000)
        XCTAssertEqual(store.junk.size, 3_000)
        store.scan()
        try await settle(store)
        XCTAssertEqual(store.junk.size, 7_000)
        XCTAssertEqual(store.junk.count, 2)
        XCTAssertTrue(store.plan.items.isEmpty)
        XCTAssertTrue(store.selection.exclusions.contains(log.path))
        store.reset()
        XCTAssertEqual(store.junk.size, 0)
        XCTAssertTrue(store.selection.exclusions.contains(log.path))
    }

    @MainActor func testProjectCreatedAfterReviewProtectsFilesAndKeepsRejectedBytes() async throws {
        let blocked = try seed(layout.caches + "/LateProject/old.bin", 5_000)
        let approved = try seed(layout.logs + "/safe.log", 1_000)
        let store = model()
        store.scan()
        try await settle(store)
        store.selection.bulk(try XCTUnwrap(store.report?.items), include: true)
        store.review()
        XCTAssertEqual(store.pending.logicalSize, 6_000)
        try seed(layout.caches + "/LateProject/Package.swift", 50)
        store.confirm(personal: false)
        try await settle(store)
        XCTAssertEqual(store.outcome?.moved.map(\.path), [approved])
        XCTAssertEqual(store.outcome?.failures.map(\.path), [blocked])
        XCTAssertEqual(store.report?.space.total, 5_000)
        XCTAssertEqual(store.junk.size, 5_000)
        XCTAssertTrue(store.plan.items.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: blocked))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home + "/Bin").count, 1)
    }

    private func developerFixture() throws -> (Report, Entry) {
        let project = layout.derived + "/Tool"
        let scratch = project + "/Build/Intermediates.noindex"
        try seed(scratch + "/old.o", 3_000)
        for path in [scratch, project + "/Build", project] { try age(path) }
        var inventory = Inventory(policy: policy, device: try SafeFS.homeDevice(layout),
                                  appFound: { _ in false }, cancelled: { false }, progress: { _ in })
        inventory.busy = { false }
        var report = Report()
        let files = try inventory.collect(report: &report)
        report.items = files
        return (report, try XCTUnwrap(files.first { $0.kind == .generated }))
    }

    @MainActor func testGeneratedFileCountedOnceAndEmptyFolderReconciled() async throws {
        let (report, file) = try developerFixture()
        XCTAssertEqual(report.items.first { $0.kind == .builds }?.size, 3_000)
        let store = model()
        store.report = report
        XCTAssertEqual(store.junk.size, 3_000)
        XCTAssertEqual(store.junk.count, 1)
        store.selection.bulk(report.items, include: true)
        XCTAssertTrue(store.plan.items.isEmpty)
        store.selection.toggle(file)
        XCTAssertEqual(store.plan.logicalSize, 3_000)
        let updated = report.afterMoving([file], policy: policy)
        store.report = updated
        XCTAssertEqual(store.junk.size, 0)
        XCTAssertEqual(updated.space.total, 0)
        XCTAssertFalse(updated.items.contains { $0.size > 0 })
    }

    func testMarkedRoutineAndBuildTreesDoNotInflateJunk() throws {
        try seed(layout.caches + "/Checkout/.git/HEAD", 200)
        try seed(layout.caches + "/Checkout/output.cache", 900)
        try seed(layout.logs + "/Tool/package.json", 150)
        try seed(layout.logs + "/Tool/main.log", 600)
        try seed(layout.caches + "/Other/plain.cache", 50)
        let report = try FolderScanner(policy: policy, appFound: { _ in false }).run()
        XCTAssertEqual(report.items.filter { $0.selectable }.map(\.name), ["plain.cache"])
        let project = layout.derived + "/Marked"
        let intermediates = project + "/Build/Intermediates.noindex"
        try seed(project + "/Package.swift", 100)
        try seed(intermediates + "/artifact.o", 1_100)
        for path in [intermediates, project + "/Build", project] { try age(path) }
        var inventory = Inventory(policy: policy, device: try SafeFS.homeDevice(layout),
                                  appFound: { _ in false }, cancelled: { false }, progress: { _ in })
        inventory.busy = { false }
        var check = Report()
        let files = try inventory.collect(report: &check)
        XCTAssertFalse(files.contains { $0.kind == .generated })
    }
}

extension IndependentQA {
    func testIncrementalTotalsStayInSyncWithReviewAfterRepeatedEdits() throws {
        for i in 0..<40 {
            try seed(layout.caches + "/Studio/Asset\(i).cache", 300 + i)
            try seed(layout.logs + "/Studio/Log\(i).log", 500 + i)
        }
        try seed(layout.backup + "/Phone/locked", 500)
        try seed(chosen + "/Personal.pdf", 5_000)
        let report = try FolderScanner(policy: policy, appFound: { _ in false }).run()
        XCTAssertEqual(report.items.count, 82)
        let index = Catalog(report, layout: layout)
        var selection = Selection()
        let query = FileQuery(page: .cleanup, kind: .cache, folder: layout.caches + "/Studio",
                              order: .name, text: "  asset  ")
        let page = Array(report.items.prefix(26))
        for i in 0..<160 {
            let item = report.items[(i * 23) % report.items.count]
            switch i % 9 {
            case 0: selection.bulk(page, include: true)
            case 1, 2: selection.exclude(item)
            case 3: selection.allow(item.id)
            case 4: selection.bulk(page, include: false)
            default: selection.toggle(item)
            }
            let expected = report.items.filter { selection.selected.contains($0.path) && $0.selectable }
            let review = index.plan(for: selection)
            XCTAssertEqual(review.items, expected)
            XCTAssertEqual(selection.totals.count, expected.count)
            XCTAssertEqual(selection.totals.size, expected.reduce(0) { $0 + $1.size })
            XCTAssertEqual(selection.totals.estimate, review.estimate)
            let available = report.items.filter { $0.kind.routine && !selection.exclusions.contains($0.id) }
            let totals = index.statistics(excluding: selection.exclusions).pages[.cleanup]
            XCTAssertEqual(totals?.count, available.count)
            XCTAssertEqual(totals?.size, available.reduce(0) { $0 + $1.size })
        }
        let shown = try index.rows(query, excluding: selection.exclusions)
        let expectedNames = (0..<40).map { "Asset\($0).cache" }.filter {
            !selection.exclusions.contains(layout.caches + "/Studio/" + $0)
        }
        XCTAssertEqual(shown.indices.map { report.items[$0].name }, expectedNames)
        selection.clear()
        XCTAssertEqual(selection.totals, Summary())
        XCTAssertFalse(selection.exclusions.isEmpty)
    }

    func testDuplicateAlsoListedAsOldNeverCountsTwiceOrAsJunk() throws {
        try seed(chosen + "/A.bin", 20_000)
        try seed(chosen + "/B.bin", 20_000)
        var rules = policy.criteria
        rules.compare = true
        rules.minimumKB = 0
        let report = try FolderScanner(policy: Policy(layout: layout, criteria: rules), appFound: { _ in false }).run()
        let index = Catalog(report, layout: layout)
        XCTAssertEqual(index.stats.pages[.files]?.size, 40_000)
        XCTAssertEqual(index.stats.pages[.files]?.estimate, 20_000)
        XCTAssertEqual(index.stats.pages[.cleanup]?.size ?? 0, 0)
        XCTAssertEqual(index.stats.kinds[.old]?.count, 2)
        XCTAssertEqual(index.stats.kinds[.duplicate]?.count, 2)
        let family = try XCTUnwrap(index.families(.duplicate).first)
        var selection = Selection()
        for row in family.files { selection.toggle(row) }
        XCTAssertEqual(selection.byGroup[family.id], 1)
        let plan = index.plan(for: selection)
        XCTAssertEqual(plan.logicalSize, 20_000)
        XCTAssertEqual(plan.personalCount, 1)
        let extra = try XCTUnwrap(plan.items.first)
        selection.exclude(extra)
        XCTAssertEqual(selection.totals.count, 0)
        XCTAssertEqual(index.statistics(excluding: selection.exclusions).pages[.files]?.estimate, 0)
        let updated = report.afterMoving([extra], policy: Policy(layout: layout, criteria: rules))
        XCTAssertTrue(updated.clusters.isEmpty)
        XCTAssertEqual(updated.items.map(\.kind), [.old])
        XCTAssertEqual(updated.space.total, 20_000)
    }
}

private final class PausingBin: TrashMoving {
    let fixture: QABin
    let completed = XCTestExpectation(description: "First fixture move completed")
    let resume = DispatchSemaphore(value: 0)
    private var first = true
    init(home: String) { fixture = QABin(home: home) }
    func move(_ url: URL) throws {
        try fixture.move(url)
        if first {
            first = false
            completed.fulfill()
            _ = resume.wait(timeout: .now() + 10)
        }
    }
}

extension IndependentQA {
    @MainActor func testStoppingAfterFirstMoveKeepsRemainingJunkAndAccurateReceipt() async throws {
        let moved = try seed(layout.logs + "/First.log", 8_000)
        let kept = try seed(layout.logs + "/Second.log", 4_000)
        let bin = PausingBin(home: home)
        let store = Store(layout: layout, mover: bin, loginHooks: LoginHooks(
            status: { .notRegistered }, change: { _ in XCTFail("Unexpected login request") }))
        store.criteria = policy.criteria
        store.scan()
        try await settle(store)
        store.selection.bulk(try XCTUnwrap(store.report?.items), include: true)
        store.review()
        store.confirm(personal: false)
        await fulfillment(of: [bin.completed], timeout: 5)
        store.stop()
        bin.resume.signal()
        try await settle(store)
        XCTAssertEqual(store.panel, .receipt)
        XCTAssertEqual(store.outcome?.stopped, true)
        XCTAssertEqual(store.outcome?.moved.map(\.path), [moved])
        XCTAssertEqual(store.report?.items.map(\.path), [kept])
        XCTAssertEqual(store.junk.size, 4_000)
        XCTAssertEqual(store.report?.space.total, 4_000)
        XCTAssertTrue(store.pending.items.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: kept))
    }

    func testMovingSummarizedLeafDecrementsMapEvenWithoutDetailRow() throws {
        try seed(layout.logs + "/First.log", 8_000)
        try seed(layout.logs + "/Second.log", 4_000)
        var report = try FolderScanner(policy: policy, appFound: { _ in false }).run()
        let first = try XCTUnwrap(report.items.first)
        let second = try XCTUnwrap(report.items.last)
        var limited = SpaceIndex()
        limited.limit = 2
        limited.add(first.path, size: first.size, root: layout.logs)
        limited.add(second.path, size: second.size, root: layout.logs)
        report.space = limited
        XCTAssertNil(report.space.nodes[second.path])
        XCTAssertEqual(report.space.total, 12_000)
        let updated = report.afterMoving([second], policy: policy)
        XCTAssertEqual(updated.space.total, 8_000)
        XCTAssertEqual(updated.space.nodes[layout.logs]?.size, 8_000)
        XCTAssertEqual(updated.space.nodes[layout.logs]?.files, 1)
        XCTAssertEqual(updated.items, [first])
    }
}

extension IndependentQA {
    func testStoppingDuringGeneratedPreflightLeavesAllTargetsAlone() throws {
        let (_, file) = try developerFixture()
        // Stop both before entering the preflight and during its directory walk.
        for stopAt in 1...2 {
            var checks = 0
            let cleanup = Cleanup(policy: policy, trash: QABin(home: home), cancelled: {
                checks += 1
                return checks >= stopAt
            })
            let result = try cleanup.perform(Plan(items: [file]), confirmed: true, personalApproved: false)
            XCTAssertTrue(result.stopped)
            XCTAssertTrue(result.failures.isEmpty)
            XCTAssertTrue(result.moved.isEmpty)
            XCTAssertTrue(fm.fileExists(atPath: file.path))
        }
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: home + "/Bin").isEmpty)
    }

    func testOverlappingImageGroupsKeepRemainingReferenceAfterLastExactCopyMoves() throws {
        // Use real file metadata with deterministic group assignments. The image
        // decoder and matching heuristic are exercised separately in Flows.
        let a = try seed(chosen + "/A.png", 3_000)
        let b = try seed(chosen + "/B.png", 3_000)
        let c = try seed(chosen + "/C.png", 2_000)
        var report = try FolderScanner(policy: policy, appFound: { _ in false }).run()
        let original = try XCTUnwrap(report.items.first { $0.path == a })
        report.items = report.items.map { item in
            let exact = item.path != c
            let link = MatchLink(anchor: a, stamp: original.stamp, keep: item.path == a, exact: exact)
            return Entry(path: item.path, kind: exact ? .duplicate : .similar, reason: "Test group",
                         stamp: item.stamp, parent: item.parent, match: link, primary: item.kind)
        }
        report.clusters = [Cluster(kind: .duplicate, paths: [a, b]), Cluster(kind: .similar, paths: [a, c])]
        let copy = try XCTUnwrap(report.items.first { $0.path == b })
        let after = report.afterMoving([copy], policy: policy)
        XCTAssertEqual(after.clusters.map(\.kind), [.similar])
        let keeper = try XCTUnwrap(after.items.first { $0.path == a })
        XCTAssertEqual(keeper.kind, .similar)
        XCTAssertEqual(keeper.match?.keep, true)
        XCTAssertEqual(keeper.match?.exact, false)
        XCTAssertFalse(keeper.selectable)
        XCTAssertEqual(after.items.filter(\.selectable).map(\.path), [c])
        let catalog = Catalog(after, layout: layout)
        XCTAssertEqual(catalog.stats.kinds[.duplicate]?.count ?? 0, 0)
        XCTAssertEqual(catalog.stats.kinds[.similar]?.count, 2)
        XCTAssertEqual(catalog.stats.pages[.files]?.size, 5_000)
        XCTAssertEqual(catalog.stats.pages[.files]?.estimate, 2_000)
    }
}
