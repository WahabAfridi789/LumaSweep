import Darwin
import XCTest
@testable import LumaSweep

final class SettingsTests: XCTestCase {
    private let layout = HomeLayout(home: "/fixture")

    private func entry(_ kind: Kind, _ allocated: Int64) -> Entry {
        var st = stat()
        st.st_mode = S_IFREG | 0o600
        st.st_nlink = 1
        st.st_size = 5_000_000_000
        st.st_blocks = allocated / 512
        return Entry(path: layout.caches + "/" + kind.rawValue, kind: kind, reason: "Fixture",
                     stamp: Fingerprint(st), parent: 3)
    }

    func testSearchSupportsCommonNamesAndMultipleTerms() {
        XCTAssertEqual(SettingsSection.matching(" \n "), SettingsSection.allCases)
        XCTAssertEqual(SettingsSection.matching("  RAM   refresh "), [.performance])
        XCTAssertEqual(SettingsSection.matching("LOGIN"), [.general])
        XCTAssertEqual(SettingsSection.matching("treemap"), [.scans])
        XCTAssertEqual(SettingsSection.matching("duplicate"), [.files])
        XCTAssertEqual(SettingsSection.matching("duplicates"), [.files])
        XCTAssertEqual(SettingsSection.matching("saved paths"), [.privacy])
        XCTAssertEqual(SettingsSection.matching("keep free"), [.storage])
        XCTAssertTrue(SettingsSection.matching("unknown setting").isEmpty)
    }

    @MainActor func testSettingsDoesNotHideOutstandingConfirmationOrStartAScan() {
        let store = Store(layout: layout)
        let file = entry(.cache, 512)
        store.report = Report(items: [file])
        store.selection.toggle(file)
        store.review()
        store.openSettings()
        XCTAssertNil(store.settingsSection)
        XCTAssertEqual(store.panel, .confirm)
        store.panel = nil
        store.navigate(.cleanup)
        store.search = "notes"
        store.openSettings(.general)
        XCTAssertEqual(store.settingsSection, .general)
        XCTAssertTrue(store.compact)
        XCTAssertNil(store.panel)
        store.scan()
        XCTAssertFalse(store.busy)
        store.openSettings(.performance)
        store.sampleInterval = .relaxed
        store.closeSettings()
        XCTAssertEqual(store.page, .cleanup)
        XCTAssertEqual(store.search, "notes")
        XCTAssertEqual(store.plan.items, [file])
        for page in Page.navigation {
            store.openSettings()
            store.navigate(page)
            XCTAssertNil(store.settingsSection)
            XCTAssertEqual(store.page, page)
        }
    }

    @MainActor func testEscapeClearsSettingsSearchThenGoesBackWithoutTouchingResultsSearch() {
        let store = Store(layout: layout)
        store.navigate(.cleanup)
        store.search = "cache"
        store.openSettings(.files)
        store.settingsQuery = "duplicates"
        store.exitSettings()
        XCTAssertTrue(store.settingsQuery.isEmpty)
        XCTAssertEqual(store.settingsSection, .files)
        store.exitSettings()
        XCTAssertNil(store.settingsSection)
        XCTAssertEqual(store.page, .cleanup)
        XCTAssertEqual(store.search, "cache")
    }

    @MainActor func testCancelKeepsSelectionsAndApplyInvalidatesResults() throws {
        let store = Store(layout: layout)
        let file = entry(.temp, 4096)
        store.criteria.wideMap = true
        store.publishGeneralScan(Catalog(Report(items: [file]), layout: layout), settings: store.criteria)
        store.selection.toggle(file)
        store.openSettings(.scans)
        store.scanOption(\.deep).wrappedValue = false
        XCTAssertTrue(store.criteria.deep)
        XCTAssertFalse(store.canNavigate)
        store.pendingOptions = nil
        XCTAssertTrue(store.criteria.wideMap)
        XCTAssertEqual(store.plan.items, [file])
        store.scanOption(\.deep).wrappedValue = false
        store.criteria = try XCTUnwrap(store.pendingOptions)
        store.pendingOptions = nil
        XCTAssertFalse(store.criteria.wideMap)
        XCTAssertFalse(store.hasScanData)
        XCTAssertTrue(store.selection.selected.isEmpty)
        XCTAssertEqual(store.settingsSection, .scans)
    }

    @MainActor func testSettingsFolderCannotAccidentallySelectTheEntireHomeForMapping() {
        let store = Store(layout: layout)
        store.navigate(.space)
        store.openSettings(.files)
        store.selectFolder(layout.home)
        XCTAssertNotNil(store.error)
        XCTAssertFalse(store.checkingFolder)
        XCTAssertNil(store.criteria.folder)
        XCTAssertNil(store.mapRoot)
    }

    @MainActor func testRememberingOptionsIsOptInAndNeverIncludesFolderOrWiderMap() throws {
        let name = "LumaSweep.Options.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = Store(layout: layout, preferences: defaults)
        store.criteria = Criteria(folder: "/fixture/private", megabytes: 500, days: 90, compare: false, minimumKB: 0, wideMap: true)
        XCTAssertNil(defaults.object(forKey: "scanOptions"))
        store.rememberOptions = true
        store.criteria.days = 30
        store.volume = 0.56
        store.sound = false
        store.navigationSounds = true
        store.animations = false
        store.usageOrder = .cpu
        store.sampleInterval = .balanced
        store.reserveGB = 0
        store.projectSize = "32"
        let restored = Store(layout: layout, preferences: defaults)
        XCTAssertEqual(restored.criteria, Criteria(megabytes: 500, days: 30, compare: false, minimumKB: 0))
        XCTAssertTrue(restored.rememberOptions)
        XCTAssertEqual(restored.volume, 0.56, accuracy: 0.001)
        XCTAssertFalse(restored.sound)
        XCTAssertTrue(restored.navigationSounds)
        XCTAssertFalse(restored.animations)
        XCTAssertEqual(restored.usageOrder, .cpu)
        XCTAssertEqual(restored.sampleInterval, .balanced)
        XCTAssertEqual(restored.reserveGB, 0)
        XCTAssertTrue(restored.projectSize.isEmpty)
        XCTAssertFalse(String(describing: defaults.persistentDomain(forName: name)).contains("/fixture/private"))
        restored.rememberOptions = false
        XCTAssertEqual(Store(layout: layout, preferences: defaults).criteria, Criteria())
    }

    @MainActor func testInvalidPreferencesFallBackToSupportedValues() throws {
        let name = "LumaSweep.Invalid.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["size": Int.max, "age": -1, "minimum": Int.min], forKey: "scanOptions")
        defaults.set(-42, forKey: "performanceInterval")
        defaults.set("Unknown", forKey: "usageOrder")
        defaults.set(99, forKey: "reserveGB")
        defaults.set(4.0, forKey: "cueVolume")
        let store = Store(layout: layout, preferences: defaults)
        XCTAssertEqual(store.criteria, Criteria())
        XCTAssertEqual(store.volume, 0.32, accuracy: 0.001)
        XCTAssertEqual(store.sampleInterval, .fast)
        XCTAssertEqual(store.usageOrder, .memory)
        XCTAssertEqual(store.reserveGB, 10)
    }

    func testDecimalSizesRejectAmbiguousAndUnsafeInput() {
        XCTAssertEqual(SpacePlan.parseGB(" 0,01 "), 10_000_000)
        XCTAssertEqual(SpacePlan.parseGB("2.5"), 2_500_000_000)
        XCTAssertEqual(SpacePlan.parseGB("1000000"), 1_000_000_000_000_000)
        for value in ["", " \n", "0", "-1", "10,000", "1.2.3", ".", "+5", "12x", "1e10", "1 000", "1000000.01", "9223372036854775807"] {
            XCTAssertNil(SpacePlan.parseGB(value), value)
        }
    }

    func testPlanSeparatesMeasuredFreeSpaceFromEstimatesAndHandlesExactFits() throws {
        let gb: Int64 = 1_000_000_000
        let disk = Disk(total: 50 * gb, free: 24 * gb)
        let choice = Summary(count: 2, size: 10 * gb, estimate: 2 * gb)
        let plan = try XCTUnwrap(SpacePlan(disk: disk, size: "18", reserveGB: 10, selection: choice))
        XCTAssertEqual(plan.shortfall, 4 * gb)
        XCTAssertEqual(plan.remainingGap, 2 * gb)
        let exact = try XCTUnwrap(SpacePlan(disk: disk, size: "14", reserveGB: 10, selection: choice))
        XCTAssertEqual(exact.shortfall, 0)
        XCTAssertEqual(exact.surplus, 0)
        let covered = try XCTUnwrap(SpacePlan(disk: disk, size: "15", reserveGB: 10, selection: choice))
        XCTAssertEqual(covered.shortfall, gb)
        XCTAssertEqual(covered.remainingGap, 0)
        let tooLarge = try XCTUnwrap(SpacePlan(disk: disk, size: "49", reserveGB: 10,
                                              selection: Summary(estimate: .max)))
        XCTAssertFalse(tooLarge.fitsVolume)
        XCTAssertEqual(tooLarge.remainingGap, 9 * gb)
        XCTAssertNil(SpacePlan(disk: nil, size: "5", reserveGB: 0, selection: choice))
        XCTAssertNil(SpacePlan(disk: Disk(total: 1, free: 2), size: "5", reserveGB: 0, selection: choice))
        XCTAssertNil(SpacePlan(disk: disk, size: "5", reserveGB: .max, selection: choice))
    }

    @MainActor func testReviewLinksRespectExclusionsAndDoNotChangeSelection() {
        let store = Store(layout: layout)
        let items = [entry(.cache, 512), entry(.temp, 2048), entry(.logs, 1024), entry(.machineLog, 4096)]
        store.report = Report(items: items)
        store.selection.toggle(items[0])
        store.selection.exclude(items[1])
        store.navigate(.cleanup)
        store.search = "old query"
        store.openSettings(.storage)
        XCTAssertEqual(store.suggestedKinds, [.logs, .cache])
        store.reviewCategory(.temp)
        XCTAssertEqual(store.settingsSection, .storage)
        store.reviewCategory(.logs)
        XCTAssertEqual(store.page, .cleanup)
        XCTAssertNil(store.settingsSection)
        XCTAssertEqual(store.filter, .logs)
        XCTAssertTrue(store.search.isEmpty)
        XCTAssertEqual(store.selection.totals.estimate, 512)
        XCTAssertEqual(store.plan.items, [items[0]])
    }
}
