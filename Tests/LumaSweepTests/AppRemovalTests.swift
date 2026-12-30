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

extension AppRemovalTests {
    private var registeredRemover: AppRemoval {
        var engine = remover
        let path = app
        let owner = identifier
        engine.registered = { id in id == owner ? [path] : [] }
        return engine
    }

    @discardableResult
    private func fixture(_ relative: String, age: Int = 14) throws -> String {
        let path = home + "/Library/" + relative
        let url = URL(fileURLWithPath: path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: url)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(age) * 86400)], ofItemAtPath: path)
        return path
    }

    func testExplicitRelatedReviewKeepsPersonalSharedAndNewFilesProtected() throws {
        let cache = try fixture("Caches/\(identifier)/assets/build.cache")
        let log = try fixture("Logs/\(identifier)/trace.log")
        let prefs = try fixture("Preferences/\(identifier).plist")
        let agent = try fixture("LaunchAgents/\(identifier).plist")
        try fixture("Application Support/\(identifier)/personal.cache")
        try fixture("Containers/\(identifier)/foo.cache")
        try fixture("Caches/\(identifier).helper/assets.cache")
        try fixture("Caches/\(identifier)/recent.cache", age: 1)
        try fixture("Caches/\(identifier)/work.pdf")
        try fixture("Caches/\(identifier)/photos.jpg")
        try fixture("Caches/\(identifier)/project/package.json")
        try fixture("Caches/\(identifier)/project/temp.cache")
        try fm.createSymbolicLink(atPath: home + "/Library/Caches/\(identifier)/linked.cache", withDestinationPath: prefs)
        let engine = registeredRemover
        let review = try engine.inspect(app)
        XCTAssertEqual(review.related.count, 6)
        XCTAssertTrue(review.related.contains { $0.path == agent })
        XCTAssertEqual(Set(review.candidates.map(\.path)), [cache, log])
        XCTAssertThrowsError(try engine.removeRelated(review, paths: [cache], confirmed: false))
        XCTAssertThrowsError(try engine.removeRelated(review, paths: [cache, prefs], confirmed: true))
        XCTAssertThrowsError(try engine.removeRelated(review, paths: [agent], confirmed: true))
        XCTAssertTrue(trash.calls.isEmpty)
        let result = try engine.removeRelated(review, paths: [cache], confirmed: true)
        XCTAssertEqual(result.moved.map(\.path), [cache])
        XCTAssertEqual(trash.calls, [cache])
    }

    func testMissingAndMultipleRegistrationsExclusionsAndChangesBlockRelatedCleanup() throws {
        let log = try fixture("Logs/\(identifier)/demo.log")
        var engine = registeredRemover
        let review = try engine.inspect(app)
        XCTAssertEqual(review.candidates.map(\.path), [log])
        let path = app
        for registrations in [[String](), [path, "/Other.app"], ["/Different.app"]] {
            engine.registered = { _ in registrations }
            XCTAssertTrue(try engine.inspect(app).candidates.isEmpty)
            XCTAssertThrowsError(try engine.removeRelated(review, paths: [log], confirmed: true))
        }
        engine = registeredRemover
        engine.exclusions = [home + "/Library/Logs"]
        XCTAssertTrue(try engine.inspect(app).candidates.isEmpty)
        XCTAssertThrowsError(try engine.removeRelated(review, paths: [log], confirmed: true))
        engine = registeredRemover
        engine.active = { _, _ in true }
        XCTAssertThrowsError(try engine.removeRelated(review, paths: [log], confirmed: true))
        try Data([9]).write(to: URL(fileURLWithPath: log))
        let result = try registeredRemover.removeRelated(review, paths: [log], confirmed: true)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testPossibleLeftoversAreBoundedAndReadOnly() throws {
        try fixture("Preferences/\(identifier).plist")
        try fixture("Preferences/com.apple.test.plist")
        try fixture("Preferences/group.shared.test.plist")
        let orphan = try fixture("Preferences/org.sample.Gone.plist")
        let agent = try fixture("LaunchAgents/net.example.Other.plist")
        var engine = registeredRemover
        let items = try engine.possibleLeftovers()
        XCTAssertEqual(Set(items.map(\.path)), [orphan, agent])
        XCTAssertTrue(items.allSatisfy(\.candidates.isEmpty))
        XCTAssertEqual(try engine.possibleLeftovers(limit: 1).count, 1)
        engine.exclusions = [orphan]
        XCTAssertEqual(try engine.possibleLeftovers().map(\.path), [agent])
        XCTAssertTrue(trash.calls.isEmpty)
    }
}

extension AppRemovalTests {
    func testCaseVariantDataAndLateFileReplacementStayProtected() throws {
        try fixture("Caches/\(identifier.lowercased())/preview.cache")
        let log = try fixture("Logs/\(identifier)/demo.log")
        var engine = registeredRemover
        let review = try engine.inspect(app)
        XCTAssertEqual(review.candidates.map(\.path), [log])
        var checks = 0
        let path = app
        engine.registered = { _ in
            checks += 1
            if checks == 2 {
                try? Data([0, 1]).write(to: URL(fileURLWithPath: log), options: .atomic)
            }
            return [path]
        }
        let outcome = try engine.removeRelated(review, paths: [log], confirmed: true)
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertTrue(trash.calls.isEmpty)
    }
}
