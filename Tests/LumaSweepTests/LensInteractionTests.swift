import XCTest
import SwiftUI
@testable import LumaSweep

final class LensInteractionTests: XCTestCase {
    private func node(_ name: String, size: Int64 = 100) -> SpaceNode {
        SpaceNode(path: "/Sample/\(name)", directory: true, size: size, files: 1, logical: size)
    }

    @MainActor func testHoverHandoffAndStationaryPointer() async {
        let hover = LensHover()
        let frames = [PackedBubble(point: CGPoint(x: 50, y: 50), radius: 20)]
        let nodes = [node("Music")]
        let path = nodes[0].path
        var changes = 0
        let listener = hover.objectWillChange.sink { changes += 1 }
        hover.row(path, inside: true)
        hover.track(frames[0].point, frames: frames, nodes: nodes)
        hover.row(path, inside: false)
        XCTAssertEqual(hover.target, .bubble(path))
        for _ in 0..<1_000 { hover.track(frames[0].point, frames: frames, nodes: nodes) }
        XCTAssertEqual(changes, 2)
        hover.row(path, inside: true)
        hover.track(nil, frames: frames, nodes: nodes)
        XCTAssertEqual(hover.target, .row(path))
        hover.row(path, inside: false)
        XCTAssertNil(hover.path)
        withExtendedLifetime(listener) {}
    }

    @MainActor func testOnlyCircleIsActiveAndEmptySpaceClearsPreview() async {
        let hover = LensHover()
        let frame = PackedBubble(point: CGPoint(x: 50, y: 50), radius: 20)
        let nodes = [node("Music")]
        hover.track(CGPoint(x:70, y:50), frames:[frame], nodes:nodes)
        XCTAssertEqual(hover.path, nodes[0].path)
        hover.track(CGPoint(x:69, y:69), frames:[frame], nodes:nodes)
        XCTAssertNil(hover.path)
        hover.track(frame.point, frames:[frame], nodes:[])
        XCTAssertNil(hover.path)
    }

    func testTooltipStaysInsideMapAtEachEdge() {
        for size in [CGSize(width:160,height:150),CGSize(width:530,height:310),CGSize(width:1090,height:560)] {
            let bounds = CGRect(origin: .zero, size: size)
            for x in [22, size.width/2, size.width-22] {
                for y in [22, size.height/2, size.height-22] {
                    let bubble = PackedBubble(point:CGPoint(x:x,y:y), radius:20)
                    let preview = bubble.previewFrame(in:size)
                    XCTAssertTrue(bounds.contains(preview))
                    XCTAssertFalse(preview.contains(bubble.point))
                }
            }
        }
    }

    func testPageAndSearchRestoredByNavigation() {
        var history = LensHistory()
        history.search("archive")
        history.current.offset = 42
        history.enter(node("Archive"))
        XCTAssertEqual(history.current.offset, 0)
        history.search("photos")
        history.current.offset = 14
        history.back()
        XCTAssertNil(history.current.folder)
        XCTAssertEqual(history.current.offset, 42)
        XCTAssertEqual(history.current.query, "archive")
        history.forward()
        XCTAssertEqual(history.current.query, "photos")
        XCTAssertEqual(history.current.offset, 14)
        history.back()
        history.search("other")
        XCTAssertEqual(history.current.offset, 0)
        history.enter(node("Other"))
        XCTAssertFalse(history.canGoForward)
    }

    func testPartialAndBlockedTotalsAreNeverPresentedAsComplete() {
        var item = node("Library", size: 4096)
        item.flags = [.partial]
        XCTAssertTrue(item.sizeLabel.hasPrefix("≥"))
        XCTAssertTrue(item.measurement(category:nil).contains("≥"))
        item.flags.insert(.unavailable)
        XCTAssertEqual(item.sizeLabel, "Unknown")
        XCTAssertEqual(item.previewSize, "Unknown")
        XCTAssertEqual(item.size, 4096)
        item.flags = [.countedElsewhere]
        XCTAssertEqual(item.previewSize, "Linked")
    }

    @MainActor func testHostedHoverAcrossFourteenFolders() async throws {
        guard ProcessInfo.processInfo.environment["LUMA_BENCH_UI"] == "1" else { return }
        let before = UserDefaults.standard.object(forKey: "lensLayout")
        defer { UserDefaults.standard.set(before, forKey: "lensLayout") }
        for layout in LensLayout.allCases {
            UserDefaults.standard.set(layout.rawValue, forKey: "lensLayout")
            try await measureHover(layout)
        }
    }

    @MainActor private func measureHover(_ layout: LensLayout) async throws {
        _ = NSApplication.shared
        let store = Store(layout: HomeLayout(home:"/Sample"))
        var report = Report()
        var map = StorageMap()
        var folders: [StorageMap.Record] = []
        for i in 0..<14 {
            var child = try map.makeRecord("/Sample/Folder-\(i)")
            child.allocated = Int64(15-i) * 1024
            child.logical = child.allocated
            child.flags = [.directory]
            folders.append(child)
        }
        try map.finish(&folders, files: 14)
        report.space.storage = map
        store.report = report
        store.navigate(.space)
        let view = NSHostingView(rootView:RootView().environmentObject(store).frame(width:1040,height:670))
        let frame = NSRect(x:0,y:0,width:1040,height:670)
        view.frame = frame
        let window = NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = view
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(450))
        let rows = LensRows(try XCTUnwrap(store.catalog),parent:map.root)
        let nodes = (0..<14).compactMap { rows.node($0) }
        XCTAssertEqual(nodes.count,14)
        let frames = PackedBubble.arrange(nodes,in:CGSize(width:580,height:390))
        var timings: [Double] = []
        var layoutTimes: [Double] = []
        for i in 0..<56 {
            let index = i % 14
            let start = DispatchTime.now().uptimeNanoseconds
            switch layout {
            case .bubbles: store.lensHover.track(frames[index].point, frames:frames, nodes:nodes)
            case .treemap: store.lensHover.tile(nodes[index].path, inside: true)
            }
            view.layoutSubtreeIfNeeded()
            layoutTimes.append(Double(DispatchTime.now().uptimeNanoseconds - start)/1e6)
            view.displayIfNeeded()
            timings.append(Double(DispatchTime.now().uptimeNanoseconds - start)/1e6)
            XCTAssertEqual(store.lensHover.path,nodes[index].path)
            try await Task.sleep(for:.milliseconds(18))
        }
        timings.sort()
        layoutTimes.sort()
        print("BENCH hosted \(layout.rawValue) hover layout n=56 median=\(layoutTimes[28])ms p95=\(layoutTimes[53])ms")
        print("BENCH hosted \(layout.rawValue) hover layout+forced display n=56 median=\(timings[28])ms p95=\(timings[53])ms max=\(timings[55])ms")
        XCTAssertTrue(store.selection.selected.isEmpty)
    }
}
