import Darwin
import XCTest
@testable import LumaSweep

private final class AppTrashSpy: TrashMoving {
    var calls = [String]()
    func move(_ url: URL) throws { calls.append(url.path) }
}

final class AppRemovalTests: XCTestCase {
    private let fm = FileManager.default
    private var home: String!
    private var app: String { home + "/Applications/Demo.app" }
    private let identifier = "org.test.Demo"
    private let trash = AppTrashSpy()
    private var remover: AppRemoval {
        AppRemoval(layout: HomeLayout(home: home), trash: trash, active: { _,_ in false })
    }

    override func setUpWithError() throws {
        let directory = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(directory) }
        home = String(cString: directory) + "/RemovalTest-" + UUID().uuidString
        try fm.createDirectory(atPath: app + "/Contents/MacOS", withIntermediateDirectories: true)
        try writeMetadata(identifier)
        let binary = app + "/Contents/MacOS/Test"
        try Data([1]).write(to: URL(fileURLWithPath: binary))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary)
    }

    override func tearDownWithError() throws {
        if let home, (home as NSString).lastPathComponent.hasPrefix("RemovalTest-") {
            try fm.removeItem(atPath: home)
        }
    }

    private func writeMetadata(_ id: String) throws {
        let fields = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "Test"]
        let info = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        try info.write(to: URL(fileURLWithPath: app + "/Contents/Info.plist"))
    }

    func testOnlyTheAppCanMoveAndMatchingDataIsInventoryOnly() throws {
        let caches = home + "/Library/Caches/" + identifier
        try fm.createDirectory(atPath: caches, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: caches + ".helper", withIntermediateDirectories: false)
        let review = try remover.inspect(app)
        XCTAssertEqual(review.related.map(\.path), [caches])
        XCTAssertNil(review.locked)
        XCTAssertThrowsError(try remover.remove(review, confirmed: false))
        XCTAssertTrue(trash.calls.isEmpty)
        try remover.remove(review, confirmed: true)
        XCTAssertEqual(trash.calls, [app])
    }

    func testChangedContentsRunningAppsAndExclusionsBlockAMove() throws {
        let review = try remover.inspect(app)
        var modified = remover
        modified.active = { _,_ in true }
        XCTAssertThrowsError(try modified.remove(review, confirmed: true))
        modified.active = { _,_ in false }
        modified.exclusions = [app + "/Contents/MacOS/Test"]
        XCTAssertThrowsError(try modified.remove(review, confirmed: true))
        try Data([99, 1]).write(to: URL(fileURLWithPath: app + "/Contents/MacOS/Test"))
        XCTAssertThrowsError(try remover.remove(review, confirmed: true))
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testInvalidIDsSystemAppsLinkedBundlesAndIndirectParentsAreRefused() throws {
        for id in ["../../Settings", "com.apple.Mail", "local.lumasweep.mac", "net.valid\n"] {
            try writeMetadata(id)
            XCTAssertThrowsError(try remover.inspect(app))
        }
        try writeMetadata(identifier)
        let link = home + "/Applications/Alias.app"
        try fm.createSymbolicLink(atPath: link, withDestinationPath: app)
        XCTAssertThrowsError(try remover.inspect(link))
        try fm.moveItem(atPath: app, toPath: home + "/Demo.app")
        XCTAssertThrowsError(try remover.inspect(home + "/Demo.app"))
        XCTAssertTrue(trash.calls.isEmpty)
    }
}
