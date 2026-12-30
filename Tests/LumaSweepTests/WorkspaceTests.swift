import Combine
import Darwin
import XCTest
import IOKit.ps
@testable import LumaSweep

final class WorkspaceTests: XCTestCase {
    func testNetworkRatesDoNotMergeNewInterfacesOrTreatCounterResetAsTraffic() {
        let start = ["en0": LinkCounters(received: 500, sent: 700)]
        let end = ["en0": LinkCounters(received: 900, sent: 800)]
        XCTAssertEqual(TrafficRate.measure(from: start, to: end, seconds: 2), .init(down: 200, up: 50))
        XCTAssertNil(TrafficRate.measure(from: end, to: start, seconds: 2))
        XCTAssertNil(TrafficRate.measure(from: [:], to: end, seconds: 2))
        XCTAssertNil(TrafficRate.measure(from: start, to: end, seconds: 500))
        XCTAssertNil(TrafficRate.measure(from: start, to: end, seconds: 0))
        XCTAssertNil(TrafficRate.measure(from: start, to: end, seconds: .nan))
    }

    func testBatteryReportsOnlyInternalPowerSourcesAndValidCapacity() throws {
        var source: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsChargingKey: true,
                                    kIOPSMaxCapacityKey: 200, kIOPSCurrentCapacityKey: 140, kIOPSBatteryHealthKey: "Good"]
        let battery = try XCTUnwrap(BatteryReading.parse(source))
        XCTAssertEqual(battery.level, 70)
        XCTAssertEqual(battery.health, "Good")
        XCTAssertEqual(battery.power, "Charging")
        source[kIOPSMaxCapacityKey] = 0
        XCTAssertNil(BatteryReading.parse(source)?.level)
        source[kIOPSTypeKey] = "UPS"
        XCTAssertNil(BatteryReading.parse(source))
    }

    func testAdviceNeedsMeasuredSymptomsAndSustainedHighUsage() {
        var history = PerformanceHistory()
        func advice() -> [HealthAdvice.Action] {
            HealthAdvice.suggestions(disk: nil, history: history, battery: nil, thermal: .nominal, estimate: 0).map(\.action)
        }
        XCTAssertEqual(advice(), [.timeline])
        for i in 0...3 {
            history.add(.init(time: Date(), ticks: UInt64(i), pressure: .normal, physical: nil,
                              compressed: nil, swap: nil, cpu: ProcessorTicks(user: 99 * UInt32(i),
                              system: 0, idle: UInt32(i), nice: 0), apps: [], unreadable: 0))
            XCTAssertEqual(advice().contains(.cpu), i == 3)
        }
        let reported = HealthAdvice.suggestions(disk: .init(total: 40_000_000_000, free: 5_000_000_000),
            history: history, battery: .init(level: 9, power: "On battery", health: nil), thermal: .critical, estimate: 500)
        XCTAssertEqual(reported.map(\.action), [.space, .cpu, .battery, .cleanup, .timeline])
    }

    @MainActor func testMenuBarVisibilityWritebacksOnlyPublishChanges() throws {
        let suite = "LumaSweep.MenuBar." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = Store(layout: HomeLayout(home: "/fixture"), preferences: defaults)
        var changes = 0
        let observation = store.objectWillChange.sink { changes += 1 }
        defer { observation.cancel() }

        for _ in 0..<20 { store.menuBarEnabled = false }
        XCTAssertEqual(changes, 0)
        XCTAssertNil(defaults.object(forKey: "menuBarMonitor"))
        store.menuBarEnabled = true
        for _ in 0..<20 { store.menuBarEnabled = true }
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(defaults.bool(forKey: "menuBarMonitor"))
        store.menuBarEnabled = false
        XCTAssertEqual(changes, 2)
        XCTAssertFalse(defaults.bool(forKey: "menuBarMonitor"))
    }

    @MainActor func testToolsRespectLocksAndPreservePageAndPreferences() throws {
        let suite = "LumaSweep.Workspace." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let layout = HomeLayout(home: "/fixture")
        let store = Store(layout: layout, preferences: defaults)
        XCTAssertFalse(store.menuBarEnabled)
        XCTAssertFalse(store.timeline.enabled)
        store.navigate(.login)
        for tool in MacTool.allCases {
            store.showTool(tool)
            XCTAssertEqual(store.activeTool, tool)
            XCTAssertTrue(store.compact)
            XCTAssertFalse(store.showingPerformance)
            store.openSettings()
            store.closeSettings()
            XCTAssertEqual(store.activeTool, tool)
            store.scan()
            XCTAssertFalse(store.busy)
        }
        store.toolBusy = true
        store.navigate(.space)
        store.openSettings()
        store.showTool(.archive)
        XCTAssertNil(store.settingsSection)
        XCTAssertEqual(store.activeTool, .health)
        XCTAssertEqual(store.page, .login)
        store.toolBusy = false
        store.navigate(.login)
        XCTAssertNil(store.activeTool)
        XCTAssertTrue(store.showingPerformance)
        store.menuBarEnabled = true
        let reopened = Store(layout: layout, preferences: defaults)
        XCTAssertTrue(reopened.menuBarEnabled)
        XCTAssertFalse(reopened.timeline.enabled)
        XCTAssertEqual(SettingsSection.matching("menu bar"), [.general])
    }

    @MainActor func testACompletedMoveClearsStaleResultsButKeepsTheCurrentTool() {
        let store = Store(layout: HomeLayout(home: "/fixture"))
        store.report = Report()
        store.showTool(.developer)
        store.toolBusy = true
        store.reconcileToolChange()
        XCTAssertNil(store.report)
        XCTAssertFalse(store.hasScanData)
        XCTAssertEqual(store.activeTool, .developer)
        XCTAssertTrue(store.toolBusy)
    }

    func testSharedStorageOnlyMeasuresKnownLocationsAndSkipsLinks() throws {
        let fm = FileManager.default
        let resolved = try XCTUnwrap(realpath(fm.temporaryDirectory.path, nil))
        defer { free(resolved) }
        let url = URL(fileURLWithPath: String(cString: resolved), isDirectory: true).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: url) }
        let cache = url.appendingPathComponent(".npm/_cacache")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 32768).write(to: cache.appendingPathComponent("test"))
        try fm.createSymbolicLink(at: url.appendingPathComponent(".gradle"), withDestinationURL: cache)
        let rows = try SharedToolStorage.inventory(layout: HomeLayout(home: url.path))
        XCTAssertEqual(rows.map(\.title), ["npm"])
        XCTAssertNotNil(rows.first?.allocated)
    }
}
