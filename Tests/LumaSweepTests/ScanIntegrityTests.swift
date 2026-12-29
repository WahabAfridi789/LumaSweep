import AppKit
import Darwin
import XCTest
@testable import LumaSweep

private final class RecordingTrash: TrashMoving {
    var requests: [String] = []
    func move(_ url: URL) throws { requests.append(url.path) }
}

final class ScanIntegrityTests: XCTestCase {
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
        home = String(cString: root) + "/LumaIntegrity-\(UUID())"
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        guard let home, (home as NSString).lastPathComponent.hasPrefix("LumaIntegrity-") else { return }
        try fm.removeItem(atPath: home)
    }

    private func age(_ path: String) throws {
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-220 * 86400)], ofItemAtPath: path)
    }

    private func seed(_ path: String, count: Int = 4096, aged: Bool = true) throws {
        let url = URL(fileURLWithPath: path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 42, count: count).write(to: url)
        if aged { try age(path) }
    }

    private func scan(limit: Int = 50_000) throws -> Report {
        try FolderScanner(policy: policy, appFound: { _ in false }, limit: limit).run()
    }

    func testVerifiedMatchesDoNotEvictUnrelatedCleanupCandidates() throws {
        try seed(folder + "/original.bin")
        try seed(folder + "/copy.bin")
        try seed(layout.caches + "/preview.cache", count: 512)
        let report = try scan(limit: 1)
        XCTAssertEqual(report.items.filter { $0.kind == .duplicate && $0.primary == .old }.count, 2)
        XCTAssertEqual(report.items.filter { $0.kind.routine }.map(\.size), [512])
        XCTAssertEqual(report.omitted, 0)
        XCTAssertEqual(report.omittedRoutineBytes, 0)
        // Non-matches still compete for regular slots and count the evicted cache.
        try seed(folder + "/unmatched.bin", count: 1024)
        let capped = try scan(limit: 1)
        XCTAssertEqual(capped.items.filter { $0.kind == .old }.map(\.name), ["unmatched.bin"])
        XCTAssertEqual(capped.omitted, 1)
        XCTAssertEqual(capped.omittedRoutineBytes, 512)
    }

    func testCompressedDocumentsNeverBecomeBulkCacheResults() throws {
        for name in ["report.pdf.gz", "notes.docx.xz", "family.jpg.zst", "workspace.tar.gz", "photos.tgz"] {
            try seed(layout.caches + "/" + name)
        }
        try seed(layout.logs + "/studio.log.gz")
        XCTAssertEqual(try scan().items.map(\.name), ["studio.log.gz"])
    }

    func testLayeredArchivesAndProjectChangesStayProtected() throws {
        for name in ["private.pem.gz.zip", "archive.db.tar.gz", "Dump.SQL.ZST", "store.bak.tgz"] {
            try seed(layout.caches + "/" + name)
        }
        for marker in ["pubspec.yaml", "project.godot", "build.gradle.kts"] {
            try seed(folder + "/" + marker + "-project/" + marker)
            try seed(folder + "/" + marker + "-project/work.dat")
        }
        try seed(folder + "/New/notes.dat")
        let report = try scan()
        XCTAssertEqual(report.items.map(\.name), ["notes.dat"])
        try seed(folder + "/New/settings.gradle.kts")
        let trash = RecordingTrash()
        let result = try Cleanup(policy: policy, trash: trash)
            .perform(Plan(items: report.items), confirmed: true, personalApproved: true)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(trash.requests.isEmpty)
    }

    func testProtectedInventoryCountsLinksOncePerFolderAndOnceInOverview() throws {
        let file = layout.backup + "/Phone/state.dat"
        try seed(file)
        try fm.linkItem(atPath: file, toPath: layout.backup + "/Phone/other.dat")
        try fm.createDirectory(atPath: layout.backup + "/Tablet", withIntermediateDirectories: true)
        try fm.linkItem(atPath: file, toPath: layout.backup + "/Tablet/shared.dat")
        let deep = Policy(layout: layout, criteria: Criteria())
        let report = try FolderScanner(policy: deep, appFound: { _ in false }).run()
        XCTAssertEqual(report.items.filter { $0.kind == .backups }.map(\.size), [4096, 4096])
        XCTAssertEqual(report.space.total, 4096)
        XCTAssertFalse(report.items.contains(where: \.selectable))
    }

    func testHiddenActivityProtectsStaleGeneratedArtifactsAndBackupClassification() throws {
        let project = layout.derived + "/Example"
        let build = project + "/Build/Intermediates.noindex"
        try seed(build + "/old.o")
        try seed(layout.backup + "/ModuleCache Phone/state.dat")
        var inventory = Inventory(policy: Policy(layout: layout, criteria: Criteria()),
            device: try SafeFS.homeDevice(layout), appFound: { _ in false }, cancelled: { false }, progress: { _ in })
        inventory.busy = { false }
        func collect() throws -> [Entry] {
            for path in [build, project + "/Build", project] { try age(path) }
            var report = Report()
            return try inventory.collect(report: &report)
        }
        let idle = try collect()
        XCTAssertEqual(idle.filter { $0.kind == .generated }.map(\.name), ["old.o"])
        XCTAssertEqual(idle.filter { $0.kind == .backups }.map(\.name), ["ModuleCache Phone"])
        try seed(project + "/.activity", aged: false)
        XCTAssertFalse(try collect().contains { $0.kind == .generated })
        try age(project + "/.activity")
        try seed(build + "/.work/current.bin", aged: false)
        XCTAssertFalse(try collect().contains { $0.kind == .generated })
    }

    private func image(_ name: String, red: CGFloat) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
            bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: red, green: 0.3, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let cg = try XCTUnwrap(context.makeImage())
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
        let path = folder + "/" + name + ".png"
        try data.write(to: URL(fileURLWithPath: path))
        try age(path)
    }

    func testSimilarImageIsVerifiedAgainBeforeTrashHandoff() throws {
        try image("A", red: 0.95)
        try image("B", red: 0.92)
        try image("Other", red: 0.01)
        let rows = try scan().items
        let similar = try XCTUnwrap(rows.first { $0.kind == .similar && $0.selectable })
        let different = try XCTUnwrap(rows.first { $0.name == "Other.png" })
        var invalid = similar
        invalid.match = MatchLink(anchor: different.path, stamp: different.stamp, keep: false, exact: false)
        let trash = RecordingTrash()
        let cleanup = Cleanup(policy: policy, trash: trash)
        let rejected = try cleanup.perform(Plan(items: [invalid]), confirmed: true, personalApproved: true)
        XCTAssertEqual(rejected.failures.count, 1)
        XCTAssertTrue(trash.requests.isEmpty)
        let valid = try cleanup.perform(Plan(items: [similar]), confirmed: true, personalApproved: true)
        XCTAssertTrue(valid.failures.isEmpty)
        XCTAssertEqual(trash.requests, [similar.path])
    }

    func testMeasuredSummaryCannotOverrideAnExactComparison() throws {
        try seed(folder + "/short.dat", count: 1024)
        try seed(folder + "/long.dat", count: 4096)
        let rows = try scan().items
        let short = try XCTUnwrap(rows.first { $0.name == "short.dat" })
        let long = try XCTUnwrap(rows.first { $0.name == "long.dat" })
        let fakeCopy = Entry(path: long.path, kind: .duplicate, reason: "", stamp: long.stamp, parent: long.parent,
            measured: short.size, match: MatchLink(anchor: short.path, stamp: short.stamp, keep: false, exact: true))
        XCTAssertFalse(try CheckedRead.same(fakeCopy, path: short.path, stamp: short.stamp))
        let trash = RecordingTrash()
        let result = try Cleanup(policy: policy, trash: trash)
            .perform(Plan(items: [fakeCopy]), confirmed: true, personalApproved: true)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(trash.requests.isEmpty)
    }

    func testCancellationAtLastImageDoesNotPublishResultsOrDecodeInvalidImage() throws {
        try seed(folder + "/invalid.png")
        let file = try XCTUnwrap(try scan().items.first)
        var stopped = false
        var report = Report()
        let matcher = Matching(cancelled: { stopped }, progress: { _ in stopped = true })
        XCTAssertThrowsError(try matcher.evaluate([file], report: &report)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertTrue(stopped)
        XCTAssertEqual(report.problemCount, 0)
    }
}
