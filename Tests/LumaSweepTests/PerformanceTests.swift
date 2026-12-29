import XCTest
@testable import LumaSweep

final class PerformanceTests: XCTestCase {
    private let first = ProcessKey(pid: 545_501, start: 123)
    private let second = ProcessKey(pid: 545_502, start: 222)

    private func app(_ key: ProcessKey, mb: Int64, ticks: UInt64 = 40, name: String = "Studio",
                     bundle: String = "org.example.studio", path: String = "/Applications/Studio.app",
                     helpers: [ProcessKey: UInt64] = [:]) -> AppReading {
        var counters = helpers
        counters[key] = ticks
        return AppReading(id: key, name: name, bundle: bundle, path: path,
                          footprint: mb * 1_048_576, cpuTicks: counters)
    }

    private func sample(_ ticks: UInt64, _ apps: [AppReading], swap: Int64? = nil) -> PerformanceSample {
        PerformanceSample(time: Date(timeIntervalSince1970: Double(ticks)), ticks: ticks,
                          pressure: .normal, physical: 16 << 30, compressed: nil, swap: swap,
                          cpu: ProcessorTicks(user: UInt32(ticks), system: 0, idle: UInt32(ticks * 3), nice: 0),
                          apps: apps, unreadable: 0)
    }

    func testUnavailablePressureNeverImpliesNormal() {
        XCTAssertEqual(MemoryPressure(level: nil), .unknown)
        XCTAssertEqual(MemoryPressure(level: 0), .unknown)
        XCTAssertEqual(MemoryPressure(level: 3), .unknown)
        XCTAssertEqual(MemoryPressure(level: 1), .normal)
        XCTAssertEqual(MemoryPressure(level: 2), .warning)
        XCTAssertEqual(MemoryPressure(level: 4), .critical)
        XCTAssertNotEqual(MemoryPressure.normal.advice(cpu: 95), MemoryPressure.normal.advice(cpu: nil))
    }

    func testCPUUsesOnlySurvivingProcessesAndSupportsMoreThanOneCore() {
        let oldHelper = ProcessKey(pid: 60, start: 4)
        let newHelper = ProcessKey(pid: 60, start: 11)
        let a = app(first, mb: 12, ticks: 10, helpers: [second: 30, oldHelper: 120])
        let b = app(first, mb: 11, ticks: 90, helpers: [second: 85, newHelper: 340])
        XCTAssertEqual(b.cpu(since: a, elapsed: 100), 135)
        XCTAssertNil(b.cpu(since: a, elapsed: 0))
        XCTAssertFalse(a.matches(app(first, mb: 1, bundle: "org.example.other")))
        XCTAssertFalse(a.matches(app(first, mb: 1, path: "/Applications/Other.app")))
    }

    func testRelaunchedAppCannotInheritComparisonOrIdentity() {
        let restarted = ProcessKey(pid: first.pid, start: first.start + 1)
        var history = PerformanceHistory()
        history.add(sample(10, [app(first, mb: 120)]))
        history.add(sample(20, [app(restarted, mb: 5)]))
        XCTAssertNil(history.rows.first?.cpu)
        XCTAssertNil(history.rows.first?.growth)
        XCTAssertFalse(app(first, mb: 120).matches(app(restarted, mb: 5)))
        XCTAssertNil(history.swapChange)
    }

    func testGrowthAndSwapStayRelativeToChosenBaseline() {
        var history = PerformanceHistory()
        history.add(sample(10, [app(first, mb: 100)], swap: 200))
        history.add(sample(20, [app(first, mb: 150)], swap: 230))
        history.add(sample(30, [app(first, mb: 130)], swap: 215))
        XCTAssertEqual(history.rows[0].growth, 30 << 20)
        XCTAssertEqual(history.swapChange, 15)
        history.setBaseline()
        XCTAssertEqual(history.rows[0].growth, 0)
        XCTAssertEqual(history.swapChange, 0)
        history.add(sample(40, [app(first, mb: 90)], swap: 100))
        XCTAssertEqual(history.rows[0].growth, -(40 << 20))
        XCTAssertEqual(history.swapChange, -115)
    }

    func testSearchAndRankingKeepMissingSamplesLast() {
        var history = PerformanceHistory()
        let third = ProcessKey(pid: 545_503, start: 3)
        history.add(sample(10, [app(first, mb: 100), app(second, mb: 30)]))
        history.add(sample(20, [app(first, mb: 80, ticks: 52), app(second, mb: 40, ticks: 42, name: "Browser"),
                                app(third, mb: 300, name: "Fresh")]))
        XCTAssertEqual(history.sorted(.memory, search: "").map(\.id), [third, first, second])
        XCTAssertEqual(history.sorted(.growth, search: "").map(\.id), [second, first, third])
        XCTAssertEqual(history.sorted(.cpu, search: "").map(\.id), [first, second, third])
        XCTAssertEqual(history.sorted(.memory, search: "  ROWS ").map(\.id), [second])
        XCTAssertTrue(history.sorted(.growth, search: "missing").isEmpty)
    }

    func testBoundedHistoryAndWrappedCounters() {
        var history = PerformanceHistory()
        for index in 0..<125 { history.add(sample(UInt64(index), [])) }
        XCTAssertEqual(history.load.count, 60)
        XCTAssertEqual(history.load.last, 25)
        let before = ProcessorTicks(user: .max, system: 20, idle: 50, nice: 0)
        let after = ProcessorTicks(user: 0, system: 20, idle: 53, nice: 0)
        XCTAssertEqual(after.utilization(since: before), 25)
        XCTAssertNil(before.utilization(since: before))
    }

    func testOnlyInBundleHelpersQualify() {
        let root = "/Applications/Atlas.app"
        XCTAssertTrue(PerformanceReader.isHelper(path: root + "/Contents/Frameworks/Render.app/Contents/MacOS/Render", inside: root))
        XCTAssertFalse(PerformanceReader.isHelper(path: root + ".old/Contents/MacOS/Render", inside: root))
        XCTAssertFalse(PerformanceReader.isHelper(path: "/usr/bin/swift", inside: root))
        XCTAssertFalse(PerformanceReader.isHelper(path: "/Contents/helper", inside: ""))
    }

    func testProtectedAppsAndUnknownInstancesNeverOfferQuit() {
        XCTAssertTrue(app(first, mb: 1).canRequestQuit)
        for bundle in ["com.apple.finder", "com.apple.Terminal", "local.lumasweep.mac", ""] {
            XCTAssertFalse(app(first, mb: 1, bundle: bundle).canRequestQuit)
        }
        for path in ["/System/Applications/Test.app", "/Library/Example.app", ""] {
            XCTAssertFalse(app(first, mb: 1, path: path).canRequestQuit)
        }
        XCTAssertFalse(app(ProcessKey(pid: getpid(), start: 4), mb: 1).canRequestQuit)
        XCTAssertFalse(app(ProcessKey(pid: 42, start: 0), mb: 1).canRequestQuit)
    }

    @MainActor func testPerformanceIsIndependentOfFileScanningAndLoginSettings() {
        let store = Store(layout: HomeLayout(home: "/fixture"))
        store.navigate(.login)
        XCTAssertTrue(store.showingPerformance)
        store.scan()
        XCTAssertFalse(store.busy)
        store.navigate(.login, loginItems: true)
        XCTAssertFalse(store.showingPerformance)
        store.navigate(.home)
        store.navigate(.login)
        XCTAssertTrue(store.showingPerformance)
        store.performance.history.add(sample(10, [app(first, mb: 90)]))
        store.performance.clear()
        XCTAssertNil(store.performance.history.baseline)
        XCTAssertTrue(store.performance.history.rows.isEmpty)
    }

    @MainActor func testReleasingScanDataKeepsChosenFolderAndExclusions() {
        let layout = HomeLayout(home: "/fixture")
        let store = Store(layout: layout)
        let folder = "/fixture/Downloads"
        store.criteria.folder = folder
        store.selection = Selection(exclusions: [folder + "/keep.txt"])
        let cat = Catalog(Report(), layout: layout)
        store.publishGeneralScan(cat, settings: store.criteria)
        store.showFolderMap(folder, catalog: cat)
        store.navigate(.login)
        store.reset()
        XCTAssertNil(store.catalog)
        XCTAssertNil(store.folderCatalog)
        XCTAssertNil(store.mapRoot)
        XCTAssertTrue(store.comparison.points.isEmpty)
        XCTAssertEqual(store.criteria.folder, folder)
        XCTAssertTrue(store.selection.exclusions.contains(folder + "/keep.txt"))
    }
}
