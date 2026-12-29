import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import LumaSweep

final class ClutterFilterTests: XCTestCase {
    private let layout = HomeLayout(home: "/Users/demo")

    private func file(_ name: String, _ kind: Kind, _ size: Int64, modified: Int = 0, primary: Kind? = nil) -> Entry {
        var value = stat()
        value.st_mode = S_IFREG | 0o600
        value.st_nlink = 1
        value.st_size = size
        value.st_blocks = (size + 511) / 512
        value.st_mtimespec.tv_sec = modified
        return Entry(path: layout.home + "/Downloads/" + name, kind: kind,
                     reason: "Review the original file before choosing a copy.",
                     stamp: Fingerprint(value), parent: 3, primary: primary)
    }

    private func query(_ type: ClutterType = .all, kind: Kind? = nil, text: String = "", order: Order = .size) -> FileQuery {
        FileQuery(page: .files, kind: kind, folder: nil, order: order, text: text,
                  largeOrOldOnly: kind == nil, fileType: type)
    }

    func testOnlyFinalExtensionIsUsed() {
        for (path, type) in [("a.MOV", ClutterType.video), ("🎹.m4a", .audio), ("photo.heIC", .image),
                             ("report.PDF", .document), ("backup.tar.GZ", .archive),
                             ("photo.jpg/memo", .other), ("package.zip.part", .other)] {
            XCTAssertEqual(ClutterType.classify(path), type, path)
        }
    }

    func testAllMatchesCountsOverlapsOnceAndLeavesOtherSectionsIndependent() throws {
        var keeper = file("A.mov", .duplicate, 400, modified: 1, primary: .old)
        keeper.match = MatchLink(anchor: keeper.path, stamp: keeper.stamp, keep: true, exact: true)
        let items = [file("Z.MP4", .both, 500, modified: 5), keeper, file("Book.pdf", .large, 300),
                     file("archive.zip", .old, 200), file("Similar.jpg", .similar, 100), file("App.dmg", .installer, 50)]
        let catalog = Catalog(Report(items: items), layout: layout)
        let all = catalog.base(query())
        XCTAssertEqual(all.indices, [0, 1, 2, 3])
        XCTAssertEqual(all.size, 1400)
        XCTAssertTrue(QueryKey(id: catalog.id, exclusions: 0, query: query()).instant)
        XCTAssertFalse(QueryKey(id: catalog.id, exclusions: 0, query: query(.video)).instant)
        XCTAssertEqual(try catalog.rows(query(.video, order: .age), excluding: []).indices, [1, 0])
        XCTAssertEqual(try catalog.rows(query(.video, order: .name), excluding: []).indices, [1, 0])
        XCTAssertEqual(try catalog.rows(query(.video, text: " z.mp4 "), excluding: []).indices, [0])
        XCTAssertEqual(try catalog.rows(query(.video, kind: .old), excluding: []).indices, [1])
        XCTAssertEqual(try catalog.rows(query(.video, kind: .installer), excluding: []).indices, [5])
        let remaining = try catalog.rows(query(.video), excluding: [keeper.id])
        XCTAssertEqual(remaining.indices, [0])
        XCTAssertEqual(remaining.size, 500)
        var selection = Selection()
        selection.bulk(items, include: true)
        XCTAssertTrue(selection.selected.isEmpty)
        selection.toggle(keeper)
        selection.toggle(items[0])
        XCTAssertEqual(catalog.plan(for: selection).items, [items[0]])
        XCTAssertEqual(catalog.plan(for: selection).personalCount, 1)
        selection.exclude(items[0])
        XCTAssertTrue(catalog.plan(for: selection).items.isEmpty)
    }

    func testExcludedKeeperStaysLockedOutsideSearchAndTotalsForBothKinds() throws {
        for kind in [Kind.duplicate, .similar] {
            var original = file("Keeper.jpg", kind, 500)
            var copy = file("Copy.jpg", kind, 500)
            original.match = MatchLink(anchor: original.id, stamp: original.stamp, keep: true, exact: kind == .duplicate)
            copy.match = MatchLink(anchor: original.id, stamp: original.stamp, keep: false, exact: kind == .duplicate)
            let cluster = Cluster(kind: kind, paths: [original.id, copy.id])
            let catalog = Catalog(Report(items: [original, copy], clusters: [cluster]), layout: layout)
            var selection = Selection()
            selection.toggle(copy)
            selection.exclude(original)
            let group = try XCTUnwrap(catalog.families(kind, excluding: selection.exclusions).first)
            XCTAssertEqual(group.files, [copy])
            XCTAssertEqual(group.excludedReference, original)
            XCTAssertEqual(group.excludedReference?.selectable, false)
            XCTAssertEqual(group.size, copy.size)
            XCTAssertEqual(group.selectableCount, 1)
            XCTAssertTrue(try catalog.families(kind, text: "Keeper", excluding: selection.exclusions).isEmpty)
            XCTAssertEqual(selection.byGroup[group.id], 1)
            XCTAssertEqual(catalog.plan(for: selection).items, [copy])
            XCTAssertEqual(selection.totals.size, group.size)
            selection.exclude(copy)
            XCTAssertTrue(try catalog.families(kind, excluding: selection.exclusions).isEmpty)
            selection.allow(original.id)
            XCTAssertTrue(try catalog.families(kind, excluding: selection.exclusions).isEmpty)
            XCTAssertEqual(selection.byGroup[group.id], 0)
            XCTAssertEqual(selection.totals, Summary())
            XCTAssertTrue(catalog.plan(for: selection).items.isEmpty)
            selection.allow(copy.id)
            let restored = try XCTUnwrap(catalog.families(kind, excluding: selection.exclusions).first)
            XCTAssertEqual(restored.files, [original, copy])
            XCTAssertEqual(restored.selectableCount, 1)
            XCTAssertNil(restored.excludedReference)
        }
    }

    func testRepeatedPathHasOneConsistentRecordForDisplayAndReview() {
        let shown = file("report.pdf", .large, 400)
        let stale = file("report.pdf", .old, 200)
        let catalog = Catalog(Report(items: [shown, stale]), layout: layout)
        XCTAssertEqual(catalog.entry(shown.path), shown)
        XCTAssertEqual(catalog.base(query()).indices, [0])
        XCTAssertEqual(catalog.stats.pages[.files]?.size, shown.size)
        var selection = Selection()
        selection.toggle(shown)
        XCTAssertEqual(catalog.plan(for: selection).items, [shown])
    }

    func testCancelledTypeQueryStopsBeforePublishingRows() async throws {
        let catalog = Catalog(Report(items: [file("Screen.mov", .large, 100)]), layout: layout)
        let filter = query(.video)
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try catalog.rows(filter, excluding: [])
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled filter must discard its rows")
        } catch is CancellationError {}
    }

    @MainActor func testClutterAtMinimumWindowSize() async throws {
        _ = NSApplication.shared
        let store = Store(layout: layout, loginHooks: LoginHooks(status: { .notRegistered }, change: { _ in XCTFail() }))
        store.criteria = Criteria(folder: layout.home + "/Downloads")
        let items = [file("Orchard walkthrough 4K.mp4", .large, 1_800_000_000),
                     file("Field recordings.m4a", .both, 520_000_000),
                     file("January.pdf", .old, 3_000_000)]
        var original = file("Sample.mov", .duplicate, 1_000_000_000)
        var copy = file("Copies/Sample.mov", .duplicate, 1_000_000_000)
        original.match = MatchLink(anchor: original.path, stamp: original.stamp, keep: true, exact: true)
        copy.match = MatchLink(anchor: original.path, stamp: original.stamp, keep: false, exact: true)
        store.report = Report(items: items + [original, copy],
                              clusters: [Cluster(kind: .duplicate, paths: [original.path, copy.path])])
        store.lastScan = store.criteria
        store.navigate(.files)
        let frame = NSRect(x: 0, y: 0, width: 1000, height: 625)
        let view = NSHostingView(rootView: RootView().environmentObject(store)
            .frame(width: frame.width, height: frame.height).environment(\.colorScheme, .dark))
        view.frame = frame
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        try await verify("clutter")
        store.filter = .duplicate
        try await verify("duplicates")
        store.selection.exclude(original)
        try await verify("excluded-reference")

        func verify(_ name: String) async throws {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.bounds.size, frame.size)
            XCTAssertTrue(store.selection.selected.isEmpty)
            if let directory = ProcessInfo.processInfo.environment["LUMA_REVIEW_TEST_CAPTURE"] {
                view.displayIfNeeded()
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let jpeg = try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.94]))
                try jpeg.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".jpg"), options: .atomic)
            }
        }
    }
}
