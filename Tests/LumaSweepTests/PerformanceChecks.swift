import XCTest
import Darwin
import SwiftUI
@testable import LumaSweep

final class PerformanceChecks: XCTestCase {
    @MainActor func testLargeReportInteraction() async throws {
        let heavy = ProcessInfo.processInfo.environment["LUMA_BENCH_UI"] == "1"
        let n = heavy ? 50_000 : 1_000
        let layout = HomeLayout(home:"/fixture")
        let store = Store(layout:layout)
        var report = Report()
        var value = stat()
        value.st_mode = S_IFREG | 0o600
        value.st_size = 8192
        value.st_blocks = 16
        let stamp = Fingerprint(value)
        for i in 0..<n {
            let path = layout.caches + "/Big/file-\(i)"
            report.items.append(Entry(path:path,kind:.cache,reason:"old",stamp:stamp,parent:3))
            report.space.add(path,size:8192,root:layout.caches)
        }
        let begin = DispatchTime.now().uptimeNanoseconds
        store.report = report
        let prepared = try XCTUnwrap(store.catalog)
        print("BENCH prepare \(n) results \(Double(DispatchTime.now().uptimeNanoseconds - begin)/1e6)ms")
        store.page = .cleanup
        let first = report.items[0]
        var check = 0
        func benchmark(_ name:String, repeatCount:Int, _ run:()->Int) {
            var samples = [Double]()
            for _ in 0..<repeatCount {
                let start = DispatchTime.now().uptimeNanoseconds
                check += run()
                samples.append(Double(DispatchTime.now().uptimeNanoseconds - start)/1e6)
            }
            samples.sort()
            print("BENCH \(name) n=\(samples.count) median=\(samples[samples.count/2])ms p95=\(samples[Int(Double(samples.count)*0.95)])ms")
        }
        benchmark("selection+footer+sidebar",repeatCount:20) {
            store.selection.toggle(first)
            let count = Int(store.selection.totals.estimate)
            var dots = 0
            for page in Page.allCases where !store.selection.selected.isEmpty {
                if store.hasSelection(page) { dots += 1 }
            }
            return count + dots
        }
        let path = layout.caches + "/Big"
        benchmark("map-first-14+lookup",repeatCount:20) {
            let nodes = prepared.children(path).prefix(14).compactMap { prepared.report.space.nodes[$0] }
            return nodes.count + (prepared.entry(path+"/file-\(n-1)") == nil ? 0 : 1)
        }
        benchmark("summary+folder+first-page",repeatCount:12) {
            let rows = prepared.base(store.query(.cache))
            let firstPage = rows.indices.prefix(100).map { prepared.report.items[$0] }
            return store.summary(.cleanup).count + rows.folders.count + firstPage.count
        }
        XCTAssertEqual(check,81930+300+(n+101)*12)
        let search = FileQuery(page:.cleanup,kind:.cache,folder:path,order:.name,text:"file-72")
        let filtered = try prepared.rows(search,excluding:[path+"/file-72"])
        XCTAssertEqual(filtered.indices.count, heavy ? 110 : 10)
        XCTAssertTrue(filtered.indices.allSatisfy { prepared.report.items[$0].name.hasPrefix("file-72") })
        XCTAssertEqual(filtered.folders.first?.value,Int64(n-1) * 8192)
        guard heavy else { return }
        try await hosted(store, report)
    }

    @MainActor private func hosted(_ store:Store, _ report:Report) async throws {
        _ = NSApplication.shared
        let view = NSHostingView(rootView:RootView().environmentObject(store).frame(width:1040,height:670))
        let frame = NSRect(x:0,y:0,width:1040,height:670)
        view.frame = frame
        let window = NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(750))
        var updates = [Double]()
        for i in 0..<40 {
            let start = DispatchTime.now().uptimeNanoseconds
            store.selection.toggle(report.items[i % 10])
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            updates.append(Double(DispatchTime.now().uptimeNanoseconds - start)/1e6)
            try await Task.sleep(for:.milliseconds(18))
        }
        updates.sort()
        print("BENCH hosted-toggle-layout n=40 median=\(updates[20])ms p95=\(updates[38])ms max=\(updates[39])ms")
        XCTAssertEqual(store.selection.totals.count,0)
        for i in 0..<10 {
            store.navigate([.home,.files,.space,.cleanup,.apps][i%5])
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(56))
        }
        store.navigate(.cleanup)
        for key in ["file","file-","file-7","file-72"] {
            store.search = key
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(30))
        }
        try await Task.sleep(for:.milliseconds(500))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(store.search,"file-72")
        if let dir = ProcessInfo.processInfo.environment["LUMA_RENDER_DIR"] {
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds))
            view.cacheDisplay(in:view.bounds,to:bitmap)
            let data = try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
            try data.write(to:URL(fileURLWithPath:dir).appendingPathComponent("native-stress.png"))
        }
    }

    func testMapPacingChargesOnlyUncoveredWorkerTime() {
        XCTAssertEqual(MapPacing.delayMicros(used:6_400_000, elapsed:8_000_000, oversleep:0), 12_000)
        XCTAssertEqual(MapPacing.delayMicros(used:6_400_000, elapsed:8_000_000, oversleep:4_000_000), 8_000)
        XCTAssertEqual(MapPacing.delayMicros(used:6_000_000, elapsed:80_000_000, oversleep:0), 0)
        XCTAssertEqual(MapPacing.delayMicros(used:30_000_000, elapsed:30_000_000, oversleep:0), 18_000)
        XCTAssertEqual(MapPacing.delayMicros(used:9_600_000, elapsed:10_000_000, oversleep:.max), 2_000)
    }

    func testProgressGateAndCarryForward() {
        let gate = ProgressGate()
        XCTAssertTrue(gate.ready(now:1))
        XCTAssertFalse(gate.ready(now:99_999_999))
        XCTAssertTrue(gate.ready(now:100_000_001))
        let another = ProgressGate()
        XCTAssertEqual(another.accept(ProgressUpdate(label:"Caches",visited:42,routineBytes:9876))?.routineBytes,9876)
    }

    func testRapidPhaseChangesAlwaysReachTheScanReadout() {
        let gate = ProgressGate()
        let scan = ProgressUpdate(label:"Measuring storage", visited:42)
        XCTAssertEqual(gate.accept(scan, now:1), scan)
        XCTAssertNil(gate.accept(scan, now:2))
        let prepare = ProgressUpdate(label:"Preparing results", visited:42)
        let compare = ProgressUpdate(label:"Comparing files", visited:42)
        XCTAssertEqual(gate.accept(prepare, now:3), prepare)
        XCTAssertEqual(gate.accept(compare, now:4), compare)
        XCTAssertNil(gate.accept(compare, now:100_000_003))
        XCTAssertEqual(gate.accept(compare, now:100_000_004), compare)
    }
}

extension PerformanceChecks {
    func testWiderMapSkippedPathDoesNotSubtractUnrelatedBytes() {
        let layout = HomeLayout(home:"/fixture")
        var report = Report()
        var value = stat()
        value.st_mode = S_IFREG | 0o600
        value.st_size = 700
        let path = layout.caches + "/Safari/old.bin"
        let item = Entry(path:path,kind:.cache,reason:"test",stamp:Fingerprint(value),parent:1)
        report.items = [item]
        report.space.add(layout.caches+"/Counted/cache",size:999,root:layout.home)
        let policy = Policy(layout:layout,criteria:Criteria(wideMap:true))
        let next = report.afterMoving([item],policy:policy)
        XCTAssertTrue(next.items.isEmpty)
        XCTAssertEqual(next.space.total,999)
        XCTAssertEqual(next.space.nodes[layout.home]?.size,999)
    }
}
