import Darwin
import XCTest
@testable import LumaSweep

final class SpaceDetectiveTests: XCTestCase {
    private let fm = FileManager.default
    private var root: String!
    private var layout: HomeLayout { HomeLayout(home: root) }

    override func setUpWithError() throws {
        let temp = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(temp) }
        root = String(cString: temp) + "/Detective-" + UUID().uuidString
        for folder in ["Downloads", "Library/Caches", "Library/Application Support", "Private Project"] {
            try fm.createDirectory(atPath: root + "/" + folder, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        if let root, fm.fileExists(atPath: root) { try fm.removeItem(atPath: root) }
    }

    private func write(_ name: String, _ size: Int) throws {
        try Data(repeating: 23, count: size).write(to: URL(fileURLWithPath: root + "/" + name))
    }

    private func snapshot() throws -> SpaceDetective {
        let report = try Inventory.folderMap(root, layout: layout)
        return try XCTUnwrap(SpaceDetective.analyze(report, home: root, free: 12345))
    }

    func testLibrarySplitByLocationWithBoundedDrilldownAndPrivateFolders() throws {
        for i in 1...30 {
            try write("Library/Caches/cache-\(i)", i * 8192)
            try write("loose-\(i)", 4096)
        }
        try write("Downloads/Installer", 1_024_000)
        let result = try snapshot()
        XCTAssertFalse(result.partial)
        XCTAssertEqual(result.findings.first?.source, .caches)
        XCTAssertEqual(result.findings.first?.largest.map(\.name), ["cache-30", "cache-29", "cache-28", "cache-27"])
        XCTAssertFalse(result.findings.contains { $0.node.path == root + "/Library" })
        XCTAssertEqual(result.findings.filter { $0.source == nil }.count, 20)
        XCTAssertEqual(Set(try XCTUnwrap(result.reading).sizes.keys), ["Downloads", "Library/Caches", "Library/Application Support"])
        XCTAssertTrue(result.locations > result.findings.count)
    }

    func testHardLinksAndSymlinksNeverGenerateSourceDeltas() throws {
        let first = try XCTUnwrap(snapshot().reading)
        try write("Downloads/shared", 8192)
        try fm.linkItem(atPath: root + "/Downloads/shared", toPath: root + "/Library/Caches/alias")
        try fm.createSymbolicLink(atPath: root + "/Movies", withDestinationPath: root + "/Downloads")
        let result = try snapshot()
        let last = try XCTUnwrap(result.reading)
        XCTAssertNil(last.sizes["Downloads"])
        XCTAssertNil(last.sizes["Library/Caches"])
        XCTAssertNil(last.change(.downloads, since: first))
        XCTAssertNil(result.findings.first { $0.source == .movies })
    }

    func testReferenceRejectsMissingStaleAndDifferentHomeReadings() {
        func reading(_ time: TimeInterval, inode: ino_t = 22, sizes: [String:Int64] = ["Downloads": 30]) -> DetectiveReading {
            DetectiveReading(date: Date(timeIntervalSince1970: time), device: 1, inode: inode, free: nil, sizes: sizes)
        }
        let current = reading(100)
        let prior = reading(99, sizes: ["Downloads": 10])
        XCTAssertEqual(current.change(.downloads, since: prior), 20)
        XCTAssertNil(current.change(.caches, since: prior))
        XCTAssertNil(current.change(.downloads, since: reading(101)))
        XCTAssertNil(current.change(.downloads, since: reading(98, inode: 25)))
        XCTAssertEqual(current.reference(saved: reading(98, inode: 25), previous: prior)?.date, prior.date)
        XCTAssertEqual(current.reference(saved: reading(75), previous: prior)?.date, reading(75).date)
    }

    @MainActor func testInvestigationPersistsOnlyOptInTotalsAndCanForget() async throws {
        let suite = "DetectiveTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = Store(layout: layout, loginHooks: LoginHooks(status: { .notRegistered }), preferences: defaults)
        func scan() async throws {
            store.investigateHome()
            for _ in 0..<300 where store.busy { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(store.busy)
            XCTAssertNil(store.error)
        }
        store.report = Report()
        let catalog = store.catalog?.id
        store.showTool(.detective)
        try write("Downloads/private-name", 8192)
        try await scan()
        XCTAssertNotNil(store.detective)
        XCTAssertNil(defaults.data(forKey: DetectiveReading.key))
        store.saveDetectiveReading()
        let data = try XCTUnwrap(defaults.data(forKey: DetectiveReading.key))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("private-name"))
        XCTAssertFalse(json.contains("Private Project"))
        XCTAssertFalse(json.contains("Detective-"))
        let pinned = try XCTUnwrap(DetectiveReading.load(defaults))
        try write("Downloads/private-name", 524288)
        try await scan()
        let report = try XCTUnwrap(store.detective)
        XCTAssertGreaterThan(try XCTUnwrap(report.reading?.change(.downloads, since: pinned)), 0)
        XCTAssertEqual(store.folderChanges?.deep?.rows.first?.name, "private-name")
        XCTAssertEqual(store.catalog?.id, catalog)
        XCTAssertEqual(store.activeTool, .detective)
        store.inspectInLens(changes: true)
        XCTAssertTrue(store.mappingFolder)
        XCTAssertTrue(store.showingFolderChanges)
        store.reset()
        XCTAssertNil(store.detective)
        XCTAssertNil(store.previousReading)
        XCTAssertNil(store.folderChanges)
        XCTAssertNotNil(DetectiveReading.load(defaults))
        store.forgetDetectiveReading()
        XCTAssertNil(DetectiveReading.load(defaults))
    }
}
