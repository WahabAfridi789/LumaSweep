import XCTest
import Darwin
@testable import LumaSweep

final class StorageTimelineTests: XCTestCase {
    private let id = UUID()
    private let now = Date()
    private let gb: Int64 = 1_000_000_000

    private func point(_ hoursAgo: Int, free: Int64 = 50, size: Int64? = nil) -> TimelinePoint {
        TimelinePoint(date: now.addingTimeInterval(-Double(hoursAgo) * 3600), free: free * gb,
                      sizes: size.map { [id: $0 * gb] } ?? [:])
    }

    func testRetentionHonorsDateBoundaryAndStorageCap() {
        var h = TimelineHistory(retention: 1, points: [point(25), point(24), point(1), point(0), point(-1)])
        h.prune(now: now)
        XCTAssertEqual(h.points.map(\.date), [point(24), point(1), point(0)].map(\.date))
        h.points = (0..<1200).map { TimelinePoint(date: now.addingTimeInterval(Double($0 - 1200)), free: 10, sizes: [:]) }
        h.prune(now: now)
        XCTAssertEqual(h.points.count, 900)
        XCTAssertEqual(h.points.first?.date, now.addingTimeInterval(-900))
    }

    func testForecastNeedsSeveralDeclinesOverTimeAndLimitsHorizon() {
        let readings = [point(24, free: 38), point(16, free: 36), point(8, free: 34), point(0, free: 32)]
        XCTAssertEqual(TimelineHistory.daysLeft(readings), 6)
        XCTAssertNil(TimelineHistory.daysLeft([]))
        XCTAssertNil(TimelineHistory.daysLeft([point(3, free: 16), point(2, free: 15), point(1, free: 14), point(0, free: 12)]))
        XCTAssertNil(TimelineHistory.daysLeft([point(24), point(16), point(8), point(0, free: 12)]))
        XCTAssertNil(TimelineHistory.daysLeft([point(24, free: 710), point(18, free: 709), point(8, free: 708), point(0, free: 707)]))
    }

    func testNoFalseGrowthForMissingReadingsOrNewFolders() {
        var history = TimelineHistory(points: [point(2, size: 4), point(1), point(0, size: 6)])
        XCTAssertNil(history.alert)
        XCTAssertFalse(TimelineHistory.change(history.points, id: id).regrew)
        history.points.removeLast()
        XCTAssertNil(TimelineHistory.change(history.points, id: id).delta)
        XCTAssertNil(history.alert)
        history.points = [point(0, size: 7)]
        XCTAssertNil(TimelineHistory.change(history.points, id: id).delta)
        XCTAssertNil(history.alert)
    }

    func testMeasuredRefillAndLowSpaceAlerts() {
        var history = TimelineHistory(points: [point(2, size: 5), point(1, size: 2), point(0, size: 4)])
        let change = TimelineHistory.change(history.points, id: id)
        XCTAssertTrue(change.regrew)
        XCTAssertEqual(change.delta, -gb)
        XCTAssertTrue(history.alert?.contains("grew") == true)
        history.points.append(point(0, free: 9))
        XCTAssertTrue(history.alert?.contains("10 GB") == true)
        history.points = [point(0, free: 10)]
        XCTAssertNil(history.alert)
    }

    @MainActor func testConsentRetentionAndErasureAcrossLaunches() throws {
        let suite = "StorageTimelineTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let off = StorageTimeline(preferences: defaults)
        off.start()
        off.refresh()
        XCTAssertFalse(off.enabled)
        XCTAssertFalse(off.measuring)
        XCTAssertNil(defaults.object(forKey: StorageTimeline.key))

        let folder = TimelineFolder(id: id, path: "/fictional/Tracked", inode: 2, device: 1)
        let data = TimelineHistory(folders: [folder], points: [point(33, size: 2), point(0, size: 5)])
        defaults.set(try JSONEncoder().encode(data), forKey: StorageTimeline.key)
        let controller = StorageTimeline(preferences: defaults)
        XCTAssertTrue(controller.enabled)
        XCTAssertFalse(controller.measuring)
        controller.setRetention(1)
        XCTAssertEqual(controller.history?.points.count, 1)
        controller.remove(id)
        let reopened = StorageTimeline(preferences: defaults)
        XCTAssertEqual(reopened.history?.folders, [])
        XCTAssertEqual(reopened.history?.points.last?.sizes, [:])
        reopened.disable()
        XCTAssertNil(defaults.object(forKey: StorageTimeline.key))
        XCTAssertFalse(StorageTimeline(preferences: defaults).enabled)
    }

    func testFolderSizeHonorsHomeBoundaryHardLinksSymlinksAndEntryBudget() throws {
        let manager = FileManager.default
        let resolved = try XCTUnwrap(realpath(manager.temporaryDirectory.path, nil))
        defer { free(resolved) }
        let base = URL(fileURLWithPath: String(cString: resolved)).appendingPathComponent("Timeline-\(UUID())")
        let layout = HomeLayout(home: base.path)
        let watched = base.appendingPathComponent("watched")
        let child = watched.appendingPathComponent("local")
        try manager.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: base) }
        let file = child.appendingPathComponent("data.bin")
        try Data(repeating: 17, count: 65536).write(to: file)
        let outside = base.appendingPathComponent("not-tracked")
        try Data(repeating: 42, count: 131072).write(to: outside)
        try manager.linkItem(at: file, to: watched.appendingPathComponent("copy.bin"))
        try manager.createSymbolicLink(at: watched.appendingPathComponent("jump"), withDestinationURL: outside)
        try manager.createSymbolicLink(at: base.appendingPathComponent("link"), withDestinationURL: watched)
        XCTAssertThrowsError(try TimelineFolder.validate(base.path, layout: layout))
        XCTAssertThrowsError(try TimelineFolder.validate(base.path + "/link", layout: layout))
        XCTAssertThrowsError(try TimelineFolder.validate(base.path + "/watched/../watched", layout: layout))
        let folder = try TimelineFolder.validate(watched.path, layout: layout)
        let fd = try SafeFS.openPath(file.path, directory: false)
        defer { close(fd) }
        XCTAssertEqual(try folder.measure(layout: layout), try SafeFS.info(fd).allocated)
        XCTAssertThrowsError(try folder.measure(layout: layout, limit: 1))
        try manager.moveItem(at: watched, to: base.appendingPathComponent("moved"))
        try manager.createDirectory(at: watched, withIntermediateDirectories: false)
        XCTAssertThrowsError(try folder.measure(layout: layout))
    }
}

extension StorageTimelineTests {
    private func reading(_ hours: Int, _ size: Int64, inode: ino_t = 2) -> TimelinePoint {
        var sample = point(hours)
        sample.sources = [GuardianSource.npm.rawValue: .init(device: 1, inode: inode, bytes: gb * size)]
        return sample
    }

    func testGuardianFindsCumulativeGrowthAndResetsAtGapsOrReplacements() throws {
        var history = TimelineHistory(points: [reading(24, 1), reading(12, 2), reading(0, 3)], guardian: true)
        let trend = try XCTUnwrap(history.sourceTrends.first)
        XCTAssertEqual(trend.source, .npm)
        XCTAssertEqual(trend.growth, 2 * gb)
        XCTAssertTrue(trend.unusual)
        XCTAssertNotNil(history.alert)
        XCTAssertFalse(history.alert?.contains("npm") == true)
        for middle in [reading(1, 1, inode: 8), point(1)] {
            history.points = [reading(2, 1), middle, reading(0, 8)]
            XCTAssertNil(history.sourceTrends.first?.growth)
            XCTAssertNil(history.alert)
        }
        history.points = [reading(25, 1), reading(0, 8)]
        XCTAssertNil(history.alert)
        history.guardian = false
        XCTAssertTrue(history.sourceTrends.isEmpty)
    }

    @MainActor func testGuardianConsentAndSeparateErasure() throws {
        let suite = "GuardianTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = TimelineHistory(points: [point(2)])
        defaults.set(try JSONEncoder().encode(legacy), forKey: StorageTimeline.key)
        let old = StorageTimeline(preferences: defaults)
        XCTAssertTrue(old.enabled)
        XCTAssertNil(old.history?.guardian)
        let history = TimelineHistory(points: [reading(2, 2), reading(0, 5)], guardian: true)
        defaults.set(try JSONEncoder().encode(history), forKey: StorageTimeline.key)
        let controller = StorageTimeline(preferences: defaults)
        XCTAssertTrue(controller.history?.guardian == true)
        controller.setGuardian(false)
        let saved = try XCTUnwrap(StorageTimeline(preferences: defaults).history)
        XCTAssertEqual(saved.points.count, 2)
        XCTAssertTrue(saved.points.allSatisfy { $0.sources == nil })
        XCTAssertFalse(saved.guardian == true)
        XCTAssertNil(saved.alert)
    }

    func testGuardianSkipsIncompleteReadingsReusesTrackedFoldersAndKeepsNamesPrivate() throws {
        let manager = FileManager.default
        let resolved = try XCTUnwrap(realpath(manager.temporaryDirectory.path, nil))
        defer { free(resolved) }
        let layout = HomeLayout(home: String(cString: resolved) + "/Guardian-\(UUID())")
        let path = GuardianSource.downloads.path(layout)
        try manager.createDirectory(atPath: path, withIntermediateDirectories: true)
        defer { try? manager.removeItem(atPath: layout.home) }
        try Data([1, 2]).write(to: URL(fileURLWithPath: path + "/PrivateName.txt"))
        let folder = try TimelineFolder.validate(path, layout: layout)
        let sample = try GuardianSource.measure(layout, watched: [], sizes: [:])
        XCTAssertEqual(sample["downloads"]?.bytes, try folder.measure(layout: layout))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(sample), as: UTF8.self).contains("PrivateName"))
        XCTAssertTrue(try GuardianSource.measure(layout, watched: [], sizes: [:], limit: 0).isEmpty)
        XCTAssertTrue(try GuardianSource.measure(layout, watched: [], sizes: [:], deadline: .now).isEmpty)
        let cached = try GuardianSource.measure(layout, watched: [folder], sizes: [folder.id: 1337], limit: 0)
        XCTAssertEqual(cached["downloads"]?.bytes, 1337)
    }
}
