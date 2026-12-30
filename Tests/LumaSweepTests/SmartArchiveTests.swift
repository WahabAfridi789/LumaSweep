import Darwin
import XCTest
@testable import LumaSweep

private final class ArchiveTrashSpy: TrashMoving {
    var moved: [String] = []
    func move(_ url: URL) throws { moved.append(url.path) }
}

final class SmartArchiveTests: XCTestCase {
    private let fm = FileManager.default
    private var root: String!
    private var folder: String { root + "/External" }
    private var home: String { root + "/Home" }
    private var file: String { home + "/Movies/Clip.mov" }
    private var destination: String { folder + "/Clip.mov" }
    private let payload = Data(repeating: 12, count: 1_100_000)
    private let trash = ArchiveTrashSpy()
    private var engine: SmartArchive {
        SmartArchive(layout: HomeLayout(home: home), trash: trash, volumeID: { _ in "fixture-volume" })
    }

    override func setUpWithError() throws {
        let directory = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(directory) }
        root = String(cString: directory) + "/ArchiveTest-" + UUID().uuidString
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: home + "/Movies", withIntermediateDirectories: true)
        try payload.write(to: URL(fileURLWithPath: file))
    }
    override func tearDownWithError() throws {
        if let root, (root as NSString).lastPathComponent.hasPrefix("ArchiveTest-") {
            try fm.removeItem(atPath: root)
        }
    }

    func testVerifiedCopyRequiresConfirmationAndRestoresWithoutClobbering() throws {
        let receipt = try engine.archive(engine.prepare(file), folder: folder)
        XCTAssertEqual(fm.contents(atPath: destination), payload)
        XCTAssertThrowsError(try engine.trashOriginal(receipt, confirmed: false))
        XCTAssertTrue(trash.moved.isEmpty)
        try engine.trashOriginal(receipt, confirmed: true)
        XCTAssertEqual(trash.moved, [file])
        XCTAssertThrowsError(try engine.restore(receipt.record))
        try fm.moveItem(atPath: file, toPath: root + "/Saved")
        try engine.restore(receipt.record)
        XCTAssertEqual(fm.contents(atPath: file), payload)
        XCTAssertTrue(fm.fileExists(atPath: destination))
        XCTAssertThrowsError(try engine.trashOriginal(receipt, confirmed: true))
        XCTAssertEqual(trash.moved.count, 1)
    }

    func testCorruptArchiveCannotBeRestoredOrAuthorizeRemoval() throws {
        let receipt = try engine.archive(engine.prepare(file), folder: folder)
        try Data(repeating: 19, count: payload.count).write(to: URL(fileURLWithPath: destination))
        XCTAssertThrowsError(try engine.trashOriginal(receipt, confirmed: true))
        XCTAssertTrue(trash.moved.isEmpty)
        try fm.moveItem(atPath: file, toPath: root + "/Saved")
        XCTAssertThrowsError(try engine.restore(receipt.record))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home + "/Movies"), [])
    }

    func testLinksReplacementsExclusionsAndInternalDestinationBlocked() throws {
        let prepared = try engine.prepare(file)
        XCTAssertThrowsError(try SmartArchive.externalVolume(folder))
        try fm.createSymbolicLink(atPath: destination, withDestinationPath: file)
        XCTAssertThrowsError(try engine.archive(prepared, folder: folder))
        try fm.removeItem(atPath: destination)
        try fm.createSymbolicLink(atPath: root + "/Link", withDestinationPath: folder)
        XCTAssertThrowsError(try engine.archive(prepared, folder: root + "/Link"))
        var blocked = engine
        blocked.excluded = [file.uppercased()]
        XCTAssertThrowsError(try blocked.archive(prepared, folder: folder))
        try payload.write(to: URL(fileURLWithPath: file), options: .atomic)
        XCTAssertThrowsError(try engine.archive(prepared, folder: folder))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder), [])
    }

    func testWrongDriveOrNewProjectCannotAuthorizeRemoval() throws {
        let receipt = try engine.archive(engine.prepare(file), folder: folder)
        var replacement = engine
        replacement.volumeID = { _ in "other-drive" }
        XCTAssertThrowsError(try replacement.trashOriginal(receipt, confirmed: true))
        try Data().write(to: URL(fileURLWithPath: home + "/Movies/package.json"))
        XCTAssertThrowsError(try engine.trashOriginal(receipt, confirmed: true))
        XCTAssertTrue(trash.moved.isEmpty)
    }

    func testIndexPersistsAndCanBeForgottenIndependentlyOfFiles() throws {
        let id = "ArchiveTest." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { preferences.removePersistentDomain(forName: id) }
        let receipt = try engine.archive(engine.prepare(file), folder: folder)
        try ArchiveRecord.save([receipt.record], to: preferences)
        XCTAssertEqual(ArchiveRecord.load(from: preferences), [receipt.record])
        try ArchiveRecord.save([], to: preferences)
        XCTAssertTrue(ArchiveRecord.load(from: preferences).isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: file))
        XCTAssertTrue(fm.fileExists(atPath: destination))
    }
}
