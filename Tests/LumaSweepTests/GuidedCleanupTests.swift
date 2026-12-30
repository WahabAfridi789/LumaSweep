import XCTest
import CryptoKit
@testable import LumaSweep

final class GuidedCleanupTests: XCTestCase {
    private let layout = HomeLayout(home: "/Users/demo")
    private let all = Set(Kind.allCases)
    private func entry(_ kind: Kind, _ name: String, _ mb: Int64, directory: Bool = false) -> Entry {
        var value = stat()
        value.st_size = mb * 1_000_000
        value.st_blocks = (value.st_size + 511) / 512
        value.st_mode = directory ? S_IFDIR : S_IFREG
        value.st_nlink = 1
        return Entry(path: layout.caches + "/" + name, kind: kind, reason: "", stamp: Fingerprint(value), parent: 1)
    }

    func testPlanStopsAtGoalAndProtectsPersonalFilesAndExclusions() throws {
        let chosen = entry(.installer, "old.pkg", 2)
        let excluded = entry(.temp, "skip", 10)
        let cache = entry(.cache, "cache", 6)
        let temp = entry(.temp, "tmp", 3)
        let files = [entry(.large, "project", 100), entry(.generated, "derived", 99), excluded,
                     entry(.cache, "folder", 7, directory: true), cache, cache, temp, chosen, entry(.logs, "log", 1)]
        let catalog = Catalog(Report(items: files), layout: layout)
        var picks = Selection(exclusions: [excluded.path])
        picks.toggle(chosen)
        let plan = try CleanupProposal(catalog: catalog, selection: picks, goal: 10_000_000, enabled: all)
        XCTAssertEqual(plan.groups.map(\.id), [.temp, .cache])
        XCTAssertEqual(plan.total, 11_000_000)
        XCTAssertEqual(plan.gap, 0)
        let result = try XCTUnwrap(plan.applying(to: catalog, selection: picks))
        XCTAssertEqual(result.selected, [chosen.path, temp.path, cache.path])
        XCTAssertEqual(picks.selected, [chosen.path])
        XCTAssertNil(try plan.applying(to: Catalog(catalog.report, layout: layout), selection: picks))
        picks.exclude(cache)
        XCTAssertNil(try plan.applying(to: catalog, selection: picks))
    }

    func testShortfallDisabledCategoryAndNoRepeatSelections() throws {
        let file = entry(.cache, "image", 1)
        let catalog = Catalog(Report(items: [file, file, entry(.temp, "tmp", 5)]), layout: layout)
        let plan = try CleanupProposal(catalog: catalog, selection: Selection(), goal: 2_000_000, enabled: [.cache])
        XCTAssertEqual(plan.gap, 1_000_000)
        let picks = try XCTUnwrap(plan.applying(to: catalog, selection: Selection()))
        let covered = try CleanupProposal(catalog: catalog, selection: picks, goal: 500_000, enabled: all)
        XCTAssertTrue(covered.groups.isEmpty)
        XCTAssertEqual(covered.total, 1_000_000)
        XCTAssertNil(try plan.applying(to: catalog, selection: picks))
    }

    func testProposalCancellation() async {
        let catalog = Catalog(Report(), layout: layout)
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try CleanupProposal(catalog: catalog, selection: Selection(), goal: 100, enabled: [])
        }
        do { _ = try await job.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError) }
    }

    @MainActor func testAssistantUsesGeneralIssuesWhileKeepingTheMap() {
        let store = Store(layout: layout)
        let scan = Catalog(Report(), layout: layout)
        store.publishGeneralScan(scan, settings: store.criteria)
        store.navigate(.space)
        let map = Catalog(Report(), layout: layout)
        store.showFolderMap(layout.home, catalog: map)
        store.showTool(.assistant)
        XCTAssertTrue(store.issueCatalog === scan)
        store.navigate(.space)
        XCTAssertTrue(store.issueCatalog === map)
    }

    @MainActor func testAssistantCanOnlyOpenExistingConfirmation() throws {
        let store = Store(layout: layout)
        let file = entry(.cache, "thumbnail", 1)
        let catalog = Catalog(Report(items: [file]), layout: layout)
        store.publishGeneralScan(catalog, settings: store.criteria)
        store.showTool(.assistant)
        store.selection.toggle(file)
        store.review()
        XCTAssertNil(store.panel)
        store.navigate(.home)
        store.review()
        XCTAssertEqual(store.panel, .confirm)
        XCTAssertEqual(store.pending.items, [file])
        XCTAssertFalse(store.moving)
    }
}

final class SignedUpdateTests: XCTestCase {
    private let version = "4.12.0"
    private let dmg = "LumaSweep-4.12.0-arm64.dmg"
    private func metadata(_ tag: String = "v4.12.0", draft: Bool = false, prerelease: Bool = false,
                          size: Int = 3, signature: Int = 64) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "draft": draft, "prerelease": prerelease, "body": "Release notes",
            "assets": [["name": dmg, "size": size, "browser_download_url": "https://example.com/invalid"],
                       ["name": dmg + ".sig", "size": signature]]
        ])
    }
    func testPinnedURLsAndStrictVersions() throws {
        let item = try AppRelease.decode(metadata())
        XCTAssertEqual(item.installer.absoluteString, AppRelease.repository + "/download/v4.12.0/" + dmg)
        XCTAssertTrue(try item.newer(than: "4.9.9"))
        XCTAssertFalse(try item.newer(than: version))
        XCTAssertFalse(try item.newer(than: "5.0.0"))
        XCTAssertThrowsError(try AppRelease.decode(metadata(draft: true)))
        XCTAssertThrowsError(try AppRelease.decode(metadata(prerelease: true)))
        for tag in ["4.12.0", "v4.12", "v4.12.0/../../evil", "v04.12.0", "v4.+12.0", "v4.12.0-beta"] {
            XCTAssertThrowsError(try AppRelease.decode(metadata(tag)))
        }
        XCTAssertEqual(try AppRelease.decode(metadata(size: AppRelease.maximum + 1)).size, 0)
        XCTAssertEqual(try AppRelease.decode(metadata(signature: 65)).size, 0)
    }
    func testVerifiedInstallerRejectsReplacementOrSymlinkBeforeOpening() throws {
        let fm = FileManager.default
        let folder = try UpdateTransport.stagingFolder()
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let url = folder.appendingPathComponent(dmg)
        let data = Data("sample".utf8)
        try data.write(to: url)
        let fd = try SafeFS.openPath(url.path, directory: false)
        defer { close(fd) }
        let verified = VerifiedInstaller(url: url, stamp: try SafeFS.info(fd))
        XCTAssertTrue(verified.isCurrent())
        let other = folder.appendingPathComponent("original.dmg")
        try fm.moveItem(at: url, to: other)
        try data.write(to: url)
        XCTAssertFalse(verified.isCurrent())
        try fm.removeItem(at: url)
        try fm.createSymbolicLink(at: url, withDestinationURL: other)
        XCTAssertFalse(verified.isCurrent())
    }

    func testBindsExactBytesArchitectureLengthAndVersion() throws {
        let item = try AppRelease.decode(metadata())
        let signer = Curve25519.Signing.PrivateKey()
        let key = signer.publicKey.rawRepresentation.base64EncodedString()
        let digest = SHA256.hash(data: Data("abc".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let sig = try signer.signature(for: Data("LumaSweep\n4.12.0\n\(dmg)\n3\n\(hex)\n".utf8))
        try item.verify(digest: digest, length: 3, signature: sig, key: key)
        XCTAssertThrowsError(try item.verify(digest: digest, length: 3, signature: sig))
        XCTAssertThrowsError(try item.verify(digest: digest, length: 2, signature: sig, key: key))
        XCTAssertThrowsError(try item.verify(digest: SHA256.hash(data: Data("def".utf8)), length: 3, signature: sig, key: key))
        let other = AppRelease(version: "4.12.1", notes: "", size: 3)
        XCTAssertThrowsError(try other.verify(digest: digest, length: 3, signature: sig, key: key))
        XCTAssertEqual(Data(base64Encoded: AppRelease.pinnedKey)?.count, 32)
    }

    @MainActor func testAutomaticChecksDefaultOffAndRespectPreviousAttempt() throws {
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let off = UpdateCenter(preferences: prefs, enabled: true)
        off.checkIfDue()
        XCTAssertFalse(off.automatic)
        XCTAssertNil(off.lastCheck)
        prefs.set(true, forKey: "checkForUpdates")
        prefs.set(Date(), forKey: "lastUpdateCheck")
        let recent = UpdateCenter(preferences: prefs, enabled: true)
        recent.checkIfDue()
        XCTAssertFalse(recent.busy)
        recent.automatic = false
        XCTAssertFalse(prefs.bool(forKey: "checkForUpdates"))
    }
}
