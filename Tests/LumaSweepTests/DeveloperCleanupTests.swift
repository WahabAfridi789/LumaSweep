import XCTest
import Darwin
@testable import LumaSweep

private final class DeveloperTrashSpy: TrashMoving {
    var calls = [String]()
    func move(_ url: URL) throws { calls.append(url.path) }
}

final class DeveloperCleanupTests: XCTestCase {
    private let fm = FileManager.default
    private var home = ""
    private var workspace: String { home + "/dev" }
    private let trash = DeveloperTrashSpy()
    private var engine: DeveloperSweep {
        DeveloperSweep(layout: HomeLayout(home: home), now: Date().addingTimeInterval(3600), trash: trash)
    }
    override func setUpWithError() throws {
        let temp = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(temp) }
        home = String(cString: temp) + "/DeveloperReview-" + UUID().uuidString
        try fm.createDirectory(atPath: workspace, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        guard (home as NSString).lastPathComponent.hasPrefix("DeveloperReview-") else { return }
        try fm.removeItem(atPath: home)
    }
    private func file(_ name: String) throws {
        let url = URL(fileURLWithPath: workspace + "/" + name)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: url)
    }
    private func jsProject() throws {
        try ["app/package.json", "app/package-lock.json", "app/node_modules/.package-lock.json",
             "app/node_modules/pkg/index.js", "app/.next/dev/build-manifest.json"].forEach(file)
    }
    func testGeneratedFoldersAreMeasuredOnceAndConfirmedIndividually() throws {
        try jsProject()
        try file("app/node_modules/pkg/.next/build-manifest.json")
        try file("app/node_modules/pkg/package.json")
        try fm.createSymbolicLink(atPath: workspace + "/app/node_modules/.bin", withDestinationPath: "../pkg")
        let rows = try engine.scan(root: workspace).rows
        XCTAssertEqual(Set(rows.map(\.name)), ["node_modules", ".next"])
        XCTAssertTrue(rows.allSatisfy(\.selectable))
        XCTAssertThrowsError(try engine.move(rows, root: workspace, confirmed: false))
        XCTAssertThrowsError(try engine.move(rows + rows, root: workspace, confirmed: true))
        XCTAssertTrue(trash.calls.isEmpty)
        let receipt = try engine.move(rows, root: workspace, confirmed: true)
        XCTAssertEqual(receipt.moved, rows.map(\.path))
        XCTAssertEqual(trash.calls, rows.map(\.path))
    }
    func testLoneNamesAndAmbiguousOutputsNeverMove() throws {
        try ["other/node_modules/.package-lock.json", "web/package.json", "web/.next/cache/photos.jpg",
             "web/node_modules/private.txt", "web/dist/site.html", "p/__pycache__/readme.md",
             "rust/Cargo.toml", "rust/target/src/source.rs"].forEach(file)
        let rows = try engine.scan(root: workspace).rows
        XCTAssertEqual(rows.count, 5)
        XCTAssertFalse(rows.contains(where: \.selectable))
        XCTAssertEqual(try engine.move(rows, root: workspace, confirmed: true).failures.count, 5)
        XCTAssertTrue(trash.calls.isEmpty)
    }
    func testProjectDiscoverySpansToolsAndSkipsRepositoriesInsideBuilds() throws {
        try ["a/service/pyproject.toml", "a/service/.pytest_cache/CACHEDIR.TAG", "a/lib/x.py", "a/lib/__pycache__/x.cpython-312.pyc",
             "b/Cargo.toml", "b/target/.rustc_info.json", "c/Package.swift", "c/.build/debug.yaml",
             "c/.build/build.db", "d/pom.xml", "d/target/maven-status/output", "e/lib.csproj",
             "e/obj/project.assets.json", "f/pubspec.yaml", "f/.dart_tool/package_config.json",
             "web/package.json", "web/pnpm-lock.yaml", "web/node_modules/.modules.yaml"].forEach(file)
        let rows = try engine.scan(root: workspace).rows
        XCTAssertEqual(rows.count, 8)
        XCTAssertTrue(rows.allSatisfy(\.selectable))
        try file("c/.build/checkouts/local/.git/HEAD")
        let result = try engine.move(rows.filter { $0.name == ".build" }, root: workspace, confirmed: true)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(trash.calls.isEmpty)
    }
    func testChangedNestedFileAndNewExclusionsBlockMoves() throws {
        try jsProject()
        let rows = try engine.scan(root: workspace).rows
        try Data("changed".utf8).write(to: URL(fileURLWithPath: workspace + "/app/node_modules/pkg/index.js"))
        var changed = engine
        changed.exclusions.insert(workspace + "/APP/.next/dev/build-manifest.json")
        XCTAssertEqual(try changed.move(rows, root: workspace, confirmed: true).failures.count, 2)
        XCTAssertTrue(trash.calls.isEmpty)
    }
    func testNoSymlinkTraversalOrManifestReplacement() throws {
        try jsProject()
        let rows = try engine.scan(root: workspace).rows
        try fm.moveItem(atPath: workspace + "/app/package.json", toPath: workspace + "/app/original.json")
        try fm.createSymbolicLink(atPath: workspace + "/app/package.json", withDestinationPath: "original.json")
        try fm.createSymbolicLink(atPath: workspace + "/link", withDestinationPath: "app")
        XCTAssertThrowsError(try engine.scan(root: workspace + "/link"))
        XCTAssertThrowsError(try engine.scan(root: workspace + "/../dev"))
        XCTAssertTrue(try engine.scan(root: workspace).rows.isEmpty)
        XCTAssertEqual(try engine.move(rows, root: workspace, confirmed: true).failures.count, 2)
        XCTAssertTrue(trash.calls.isEmpty)
    }
    func testProtectsSourcelessBytecodeAndLooseDataAlongsideDependencies() throws {
        try jsProject()
        try ["app/node_modules/notes.txt", "app/.next/local.sql", "python/__pycache__/module.cpython-313.pyc"].forEach(file)
        let rows = try engine.scan(root: workspace).rows
        XCTAssertEqual(rows.count, 3)
        XCTAssertFalse(rows.contains(where: \.selectable))
        XCTAssertEqual(try engine.move(rows, root: workspace, confirmed: true).failures.count, 3)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testRecentBuildsSecretsAndCancellation() throws {
        try jsProject()
        var active = engine
        active.now = Date()
        XCTAssertTrue(try active.scan(root: workspace).rows.allSatisfy { !$0.selectable })
        try file("app/node_modules/pkg/.env.local")
        try file("app/.next/dev/lock")
        let protected = try engine.scan(root: workspace).rows
        XCTAssertEqual(protected.count, 2)
        XCTAssertFalse(protected.contains(where: \.selectable))
        active.cancelled = { true }
        XCTAssertThrowsError(try active.scan(root: workspace))
        XCTAssertTrue(try active.move(protected, root: workspace, confirmed: true).stopped)
        XCTAssertTrue(trash.calls.isEmpty)
    }
}
