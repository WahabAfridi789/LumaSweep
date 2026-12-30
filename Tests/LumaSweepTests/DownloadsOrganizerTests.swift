import Darwin
import XCTest
@testable import LumaSweep

private final class DownloadTrashSpy: TrashMoving {
    var moved: [String] = []
    func move(_ url: URL) throws { moved.append(url.path) }
}

final class DownloadsOrganizerTests: XCTestCase {
    private let fm = FileManager.default
    private let spy = DownloadTrashSpy()
    private var root: String!
    private var home: String { root + "/Home" }
    private var downloads: String { home + "/Downloads" }
    private var engine: DownloadsOrganizer {
        DownloadsOrganizer(layout: HomeLayout(home: home), trash: spy, volumeID: { _ in "fixture" })
    }

    override func setUpWithError() throws {
        let dir = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(dir) }
        root = String(cString: dir) + "/DownloadsFixture-" + UUID().uuidString
        try fm.createDirectory(atPath: downloads, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root, (root as NSString).lastPathComponent.hasPrefix("DownloadsFixture-") {
            try fm.removeItem(atPath: root)
        }
    }

    @discardableResult
    private func add(_ name: String, _ text: String? = nil, days: Int = 10) throws -> String {
        let path = downloads + "/" + name
        try Data((text ?? name).utf8).write(to: URL(fileURLWithPath: path))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(days * 86400))], ofItemAtPath: path)
        return path
    }

    func testCategoriesAndPartialProtection() throws {
        try add("Setup.DMG")
        try add("Tool.pkg")
        try add("New.pkg", days: 3)
        try add("Notes.pdf")
        try add("Screenshot 2026-09-01.png")
        try add("Small.mov")
        let video = try add("Movie.mp4")
        XCTAssertEqual(truncate(video, 100_000_000), 0)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-300)], ofItemAtPath: video)
        try add("Archive.tar.gz")
        try add("In use.zip")
        try add("In use.zip.part")
        try add("Pending.crdownload")
        try fm.createDirectory(atPath: downloads + "/Portal.download", withIntermediateDirectories: false)
        try add("Fresh.txt", days: 0)
        let scan = try engine.scan()
        XCTAssertEqual(scan.issues, 0, "Exact comparisons must skip image decoding")
        XCTAssertEqual(scan.files.count, 9)
        XCTAssertEqual(Set(scan.files.map(\.category)), Set(DownloadCategory.allCases).subtracting([.duplicates]))
        XCTAssertEqual(scan.files.filter(\.locked).count, 3)
        for row in scan.files where row.locked {
            XCTAssertThrowsError(try engine.perform(.trash, on: row, confirmed: true))
            XCTAssertThrowsError(try engine.perform(.organize, on: row, confirmed: true))
        }
        XCTAssertTrue(spy.moved.isEmpty)
    }

    func testVerifiedMatchesKeepOneReferenceAcrossActions() throws {
        let original = try add("First.pdf", "Same bytes", days: 20)
        try add("Second.zip", "Same bytes")
        let third = try add("Third.xyz", "Same bytes")
        try add("Fourth.pdf", "Diff bytes")
        let items = try engine.scan().files
        let matches = items.filter { $0.category == .duplicates }
        XCTAssertEqual(matches.count, 3)
        XCTAssertEqual(matches.filter(\.locked).map(\.id), [original])
        let kept = try XCTUnwrap(matches.first(where: \.locked))
        let copy = try XCTUnwrap(matches.first { $0.file.name == "Second.zip" })
        let another = try XCTUnwrap(matches.first { $0.id == third })
        XCTAssertThrowsError(try engine.perform(.trash, on: kept, confirmed: true))
        XCTAssertThrowsError(try engine.perform(.organize, on: kept, confirmed: true))
        XCTAssertThrowsError(try engine.perform(.trash, on: copy, confirmed: false))
        XCTAssertNil(try engine.perform(.organize, on: copy, confirmed: true))
        XCTAssertTrue(fm.fileExists(atPath: copy.destination))
        XCTAssertNil(try engine.perform(.trash, on: another, confirmed: true))
        XCTAssertEqual(spy.moved, [third])
        try add("First.pdf", "New bytes!")
        XCTAssertThrowsError(try engine.perform(.trash, on: another, confirmed: true))
        XCTAssertThrowsError(try engine.perform(.organize, on: another, confirmed: true))
        XCTAssertEqual(spy.moved, [third])
    }

    func testHiddenLinkedProtectedAndExcludedFilesStayUntouched() throws {
        try add(".Hidden.pdf")
        try add("Secrets.pem.zip")
        try add("Backup.zip")
        let first = try add("HardLink.pdf")
        try fm.linkItem(atPath: first, toPath: downloads + "/HardLink2.pdf")
        try fm.createSymbolicLink(atPath: downloads + "/Link.pdf", withDestinationPath: first)
        let path = try add("Keep.pdf")
        var excluded = engine
        excluded.excluded = [path.lowercased()]
        XCTAssertTrue(try excluded.scan().files.isEmpty)
        let item = try XCTUnwrap(engine.scan().files.first)
        XCTAssertThrowsError(try excluded.perform(.trash, on: item, confirmed: true))
        try add("Keep.pdf.part")
        XCTAssertThrowsError(try engine.perform(.trash, on: item, confirmed: true))
        try fm.removeItem(atPath: path + ".part")
        try add("package.json")
        XCTAssertThrowsError(try engine.scan())
        XCTAssertThrowsError(try engine.perform(.trash, on: item, confirmed: true))
        XCTAssertTrue(spy.moved.isEmpty)
    }

    func testOrganizeRejectsCollisionsProjectAndLinkedDestination() throws {
        let path = try add("Plan.pdf")
        let item = try XCTUnwrap(engine.scan().files.first)
        let folder = downloads + "/Documents"
        try fm.createSymbolicLink(atPath: folder, withDestinationPath: home)
        XCTAssertThrowsError(try engine.perform(.organize, on: item, confirmed: true))
        try fm.removeItem(atPath: folder)
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: false)
        try add("Documents/.git")
        XCTAssertThrowsError(try engine.perform(.organize, on: item, confirmed: true))
        try fm.removeItem(atPath: folder + "/.git")
        let partial = try add("Documents/Plan.pdf.crdownload", "Active")
        XCTAssertThrowsError(try engine.perform(.organize, on: item, confirmed: true))
        XCTAssertTrue(fm.fileExists(atPath: path))
        try fm.removeItem(atPath: partial)
        try add("Documents/Plan.pdf", "Existing")
        XCTAssertThrowsError(try engine.perform(.organize, on: item, confirmed: true))
        XCTAssertEqual(fm.contents(atPath: item.destination), Data("Existing".utf8))
        XCTAssertTrue(fm.fileExists(atPath: path))
        try fm.removeItem(atPath: item.destination)
        try add("Plan.pdf", "Replacement")
        XCTAssertThrowsError(try engine.perform(.organize, on: item, confirmed: true))
        XCTAssertThrowsError(try engine.perform(.trash, on: item, confirmed: true))
        XCTAssertTrue(spy.moved.isEmpty)
    }

    func testExclusionAddedAfterReviewProtectsOriginalAndDestination() throws {
        let original = try add("Base.pdf", "Document", days: 15)
        try add("Copy.pdf", "Document")
        let item = try XCTUnwrap(engine.scan().files.first { !$0.locked })
        var blocked = engine
        blocked.excluded = [original]
        XCTAssertThrowsError(try blocked.perform(.trash, on: item, confirmed: true))
        XCTAssertThrowsError(try blocked.perform(.organize, on: item, confirmed: true))
        blocked.excluded = [item.destination.uppercased()]
        XCTAssertThrowsError(try blocked.perform(.organize, on: item, confirmed: true))
        XCTAssertTrue(fm.fileExists(atPath: item.id))
        XCTAssertFalse(fm.fileExists(atPath: item.destination))
        XCTAssertTrue(spy.moved.isEmpty)
    }

    func testVerifiedArchiveRequiresConsentAndPreservesOriginal() throws {
        let path = try add("Paper.pdf")
        let folder = root + "/Drive"
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: false)
        let item = try XCTUnwrap(engine.scan().files.first)
        XCTAssertThrowsError(try engine.perform(.archive(folder), on: item, confirmed: false))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: folder).isEmpty)
        let record = try XCTUnwrap(engine.perform(.archive(folder), on: item, confirmed: true))
        XCTAssertEqual(record.original, path)
        XCTAssertEqual(fm.contents(atPath: record.copy), Data("Paper.pdf".utf8))
        XCTAssertTrue(fm.fileExists(atPath: path))
        XCTAssertThrowsError(try engine.perform(.archive(folder), on: item, confirmed: true))
        XCTAssertTrue(spy.moved.isEmpty)
    }
}
