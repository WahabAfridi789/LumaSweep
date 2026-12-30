import Darwin
import Foundation
import XCTest
@testable import LumaSweep

/// Run in a fresh test process for each build. The old report stays live until
/// the next one is complete, just as it does for cancellable rescans in the app.
final class MemoryChecks: XCTestCase {
    private let layout = HomeLayout(home: "/fixture/Example")
    private func sample(_ phase: String) {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        XCTAssertEqual(status, KERN_SUCCESS)
        print("MEM \(phase) liveHeap=\(statistics.size_in_use) footprint=\(info.phys_footprint) peakRSS=\(usage.ru_maxrss)")
    }

    func testJoiningAPathPreservesUnicodeBytes() {
        let directory = "/fixture/📁/folder with spaces"
        for name in ["a", "Cafe\u{301}", "Café", "旅行.png", String(repeating: "x", count: 255)] {
            XCTAssertEqual(Array(SafeFS.childPath(name, in: directory).utf8), Array((directory + "/" + name).utf8))
        }
    }

    func testCompactOverviewKeepsOrderingTotalsAndSelections() throws {
        let folder = layout.caches + "/Browser"
        var report = Report()
        var map = ScanMap()
        for (name, bytes) in [("c", 2), ("b", 8), ("a", 8)] {
            var st = stat()
            st.st_mode = S_IFREG | 0o600
            st.st_size = Int64(bytes)
            let path = folder + "/" + name
            map.add(path, in: folder, size: st.st_size, root: layout.caches)
            report.items.append(Entry(path: path, kind: .cache, reason: "", stamp: Fingerprint(st), parent: 1))
        }
        report.space = map.finish()
        let snapshot = Catalog(report, layout: layout)
        XCTAssertEqual(snapshot.children(folder), ["a", "b", "c"].map { folder + "/" + $0 })
        let query = FileQuery(page: .cleanup, kind: .cache, folder: folder, order: .name, text: "")
        let rows = try snapshot.rows(query, excluding: [folder + "/a"])
        XCTAssertEqual(rows.indices, [1, 0])
        XCTAssertEqual(rows.size, 10)
        XCTAssertEqual(rows.folders.first?.value, 10)
        let revised = snapshot.report.afterMoving([report.items[1]], policy: Policy(layout: layout, criteria: Criteria()))
        XCTAssertEqual(revised.space.displayNode(folder)?.files, 2)
        XCTAssertEqual(revised.space.total, 10)
        XCTAssertEqual(revised.space.children[folder], [folder + "/a", folder + "/c"])
        XCTAssertEqual(snapshot.report.space.total, 18)
    }

    func testMatchReferencesStillCompareByFingerprintAndRole() {
        var st = stat()
        st.st_ino = 1
        func link(_ stamp: Fingerprint, keep: Bool = false, exact: Bool = true) -> MatchLink {
            MatchLink(anchor: "/original", stamp: stamp, keep: keep, exact: exact)
        }
        let stamp = Fingerprint(st)
        let copy = link(stamp)
        XCTAssertEqual(copy, link(stamp))
        XCTAssertNotEqual(copy, link(stamp, keep: true))
        XCTAssertNotEqual(copy, link(stamp, exact: false))
        st.st_ino = 2
        XCTAssertNotEqual(copy, link(Fingerprint(st)))
    }

    private func prepare() -> Catalog {
        var report = Report()
        var map = ScanMap()
        var st = stat()
        st.st_mode = S_IFREG | 0o600
        st.st_size = 4096
        st.st_blocks = 8
        let root = layout.caches
        for folder in 0..<180 {
            let parent = root + "/Browser/Profile/LocalStore/Cache/Chunk-\(folder)"
            for i in 0..<1000 {
                let name = SafeFS.childPath("item-\(i).cache", in: parent)
                map.add(name, in: parent, size: st.st_size, root: root)
                if folder < 50 {
                    st.st_ino = ino_t(folder * 1000 + i + 1)
                    report.items.append(Entry(path: name, kind: .cache, reason: "Old cache",
                                              stamp: Fingerprint(st), parent: ino_t(folder + 1)))
                }
            }
        }
        report.space = map.finish()
        return Catalog(report, layout: layout)
    }

    @MainActor func testRepeatedLargeScans() async throws {
        guard ProcessInfo.processInfo.environment["LUMA_BENCH_MEMORY"] == "1" else { return }
        let store = Store(layout: layout)
        let folder = layout.caches + "/Browser/Profile/LocalStore/Cache/Chunk-0"
        print("MEM entryStride=\(MemoryLayout<Entry>.stride) stampStride=\(MemoryLayout<Fingerprint>.stride)")
        sample("idle")
        for i in 1...3 {
            weak var previous = store.catalog
            let next = autoreleasepool { prepare() }
            sample("overlap-\(i)")
            store.publishGeneralScan(next, settings: store.criteria)
            XCTAssertEqual(next.report.space.total, 180_000 * 4096)
            XCTAssertEqual(next.report.space.nodes[layout.caches]?.files, 180_000)
            XCTAssertEqual(next.children(folder).count, 1_000)
            XCTAssertEqual(next.stats.kinds[.cache]?.count, 50_000)
            XCTAssertEqual(next.base(store.query(.cache)).folders.first?.value, 50_000 * 4096)
            for page in [Page.cleanup, .space, .files, .home] { store.navigate(page) }
            for _ in 0..<100 where previous != nil { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertNil(previous)
            try await Task.sleep(for: .milliseconds(400))
            sample("retained-\(i)")
        }
        weak var last = store.catalog
        store.reset()
        for _ in 0..<100 where last != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(last)
        try await Task.sleep(for: .milliseconds(400))
        sample("cleared")
    }
}
