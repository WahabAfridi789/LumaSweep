import AppKit
import Darwin
import XCTest
@testable import LumaSweep

final class ExperienceTests: XCTestCase {
    private let layout = HomeLayout(home: "/fixture")
    private func file(_ size: Int64, name: String = "example.cache", kind: Kind = .cache) -> Entry {
        var st = stat()
        st.st_mode = S_IFREG | 0o600
        st.st_size = size
        st.st_nlink = 1
        st.st_blocks = (size + 511) / 512
        return Entry(path: layout.caches + "/" + name, kind: kind, reason: "Test fixture",
                     stamp: Fingerprint(st), parent: 3)
    }

    @MainActor private func publish(_ store: Store, _ files: [Entry], partial: Bool = false) {
        var report = Report(items: files)
        if partial { report.warn(layout.home, "Synthetic inaccessible location") }
        store.publishGeneralScan(Catalog(report, layout: layout), settings: store.criteria)
    }

    @MainActor func testExclusionsSurviveOnlyWhenRequestedAndNeverReselectOnAllow() throws {
        let suite = "LumaSweep.Exclusions.\(UUID())"
        let local = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { local.removePersistentDomain(forName: suite) }
        let fixture = [file(250), file(125, name: "second.dat")]
        let store = Store(layout: layout, exclusionDefaults: local)
        publish(store, fixture)
        store.selection.bulk(fixture, include: true)
        store.rememberExclusion(fixture[0])
        store.selection.exclude(fixture[1])
        XCTAssertTrue(store.plan.items.isEmpty)
        XCTAssertEqual(store.junk.count, 0)
        XCTAssertEqual(store.savedPaths, [fixture[0].path])
        XCTAssertTrue(store.comparison.points.isEmpty)
        store.reset()
        XCTAssertEqual(store.selection.exclusions.count, 2)
        let next = Store(layout: layout, exclusionDefaults: local)
        publish(next, fixture)
        next.navigate(.cleanup)
        XCTAssertFalse(QueryKey(id: try XCTUnwrap(next.catalog).id, exclusions: next.selection.exclusionVersion,
                                query: next.query()).instant)
        XCTAssertEqual(next.visibleItems, [fixture[1]])
        XCTAssertEqual(next.junk.size, 125)
        next.selection.bulk(fixture, include: true)
        XCTAssertEqual(next.plan.items, [fixture[1]])
        next.allowPath(fixture[0].path)
        XCTAssertEqual(next.plan.items, [fixture[1]])
        XCTAssertEqual(next.junk.size, 375)
        next.rememberExclusion(fixture[1])
        next.keepExclusion(fixture[1].path, saved: false)
        XCTAssertTrue(next.selection.exclusions.contains(fixture[1].path))
        XCTAssertTrue(Store(layout: layout, exclusionDefaults: local).selection.exclusions.isEmpty)
    }

    @MainActor func testStaleClickOrOpenConfirmationCannotRememberExclusion() {
        let store = Store(layout: layout)
        publish(store, [file(2)])
        store.rememberExclusion(file(1))
        store.keepExclusion("/outside", saved: true)
        store.selection.toggle(file(2))
        store.review()
        XCTAssertEqual(store.panel, .confirm)
        store.rememberExclusion(file(2))
        store.navigate(.space)
        XCTAssertTrue(store.savedPaths.isEmpty)
        XCTAssertEqual(store.page, .home)
        XCTAssertEqual(store.plan.items.count, 1)
    }

    @MainActor func testThresholdChangeInvalidatesImmediately() {
        let store = Store(layout: layout)
        store.criteria.folder = layout.home + "/Downloads"
        store.criteria.wideMap = true
        publish(store, [file(80)])
        store.navigate(.files)
        store.selection.toggle(file(80))
        XCTAssertTrue(store.folderIsCurrent)
        store.criteria.days = 365
        XCTAssertNil(store.lastScan)
        XCTAssertNil(store.report)
        XCTAssertTrue(store.selection.selected.isEmpty)
        XCTAssertTrue(store.comparison.points.isEmpty)
        publish(store, [file(85)])
        store.criteria.megabytes = 10
        XCTAssertNil(store.report)
        store.criteria.deep = false
        XCTAssertFalse(store.criteria.wideMap)
    }

    @MainActor func testComparisonIncludesEligibleBytesOnlyAndDistinguishesZeroFromTotal() {
        let store = Store(layout: layout)
        publish(store, [file(99), file(500, name: "Locked", kind: .backups), file(200, name: "Large", kind: .large)])
        XCTAssertEqual(store.stats.cleanupSize(for: nil), 99)
        XCTAssertEqual(store.stats.cleanupSize(for: .cache), 99)
        XCTAssertEqual(store.stats.cleanupSize(for: .logs), 0)
        XCTAssertNil(store.comparison.change)
        publish(store, [file(70)], partial: true)
        XCTAssertEqual(store.comparison.change, -29)
        XCTAssertNil(store.comparison.headlineChange)
        publish(store, [file(100)])
        XCTAssertNil(store.comparison.headlineChange)
        store.showFolderMap(layout.home, catalog: Catalog(Report(), layout: layout))
        XCTAssertEqual(store.comparison.points.count, 3)
        for n in 0..<12 { publish(store, [file(Int64(n))]) }
        XCTAssertEqual(store.comparison.points.count, 8)
        XCTAssertEqual(store.comparison.points.first?.junk.size, 4)
        XCTAssertEqual(store.comparison.headlineChange, 1)
        store.criteria.compare.toggle()
        publish(store, [file(17)])
        XCTAssertNil(store.comparison.change)
        XCTAssertEqual(store.comparison.points.count, 1)
    }

    @MainActor func testNavigationUsesSidebarOrderAndRespectsConfirmation() {
        XCTAssertEqual(Page.navigation, [.home, .cleanup, .login, .apps, .files, .space, .excluded, .activity])
        XCTAssertEqual(Set(Page.navigation), Set(Page.allCases))
        let store = Store(layout: layout)
        store.startOver = true
        store.navigate(.cleanup)
        store.scan()
        XCTAssertFalse(store.busy)
        XCTAssertEqual(store.page, .home)
        store.startOver = false
        store.approval = true
        store.navigate(.login)
        XCTAssertEqual(store.page, .home)
    }

    @MainActor func testFeedbackSamplesDecodeWithoutPlaybackOrClipping() throws {
        var voices = Set<Data>()
        for event in FeedbackEvent.allCases {
            let wave = FeedbackSample.render(event)
            let count = Int(event.duration * Double(FeedbackSample.rate))
            XCTAssertEqual(wave.count, 44 + count * 2)
            XCTAssertEqual(String(decoding: wave.prefix(4), as: UTF8.self), "RIFF")
            func word(_ offset: Int) -> UInt32 {
                wave.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
            }
            XCTAssertEqual(word(4), UInt32(wave.count - 8))
            XCTAssertEqual(word(24), 44_100)
            XCTAssertEqual(word(40), UInt32(count * 2))
            let samples = stride(from: 44, to: wave.count, by: 2).map { i -> Int in
                abs(Int(Int16(bitPattern: UInt16(wave[i]) | (UInt16(wave[i+1]) << 8))))
            }
            XCTAssertEqual(samples.first, 0)
            XCTAssertEqual(samples.last, 0)
            XCTAssertTrue((1000..<30000).contains(try XCTUnwrap(samples.max())))
            XCTAssertTrue(voices.insert(wave).inserted)
            let sound = try XCTUnwrap(NSSound(data: wave))
            XCTAssertEqual(sound.duration, event.duration, accuracy: 0.005)
        }
    }
}
