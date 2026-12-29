import SwiftUI
import XCTest
@testable import LumaSweep

final class TreemapTests: XCTestCase {
    private let viewport = CGSize(width: 540, height: 260)

    private func item(_ name: String, size: Int64, flags: MapFlags = []) -> SpaceNode {
        SpaceNode(path: "/Sample/\(name)", directory: true, size: size, files: 1,
                  logical: size, flags: flags)
    }

    func testAreaProportionsAndViewportCoverageAcrossPageSizes() {
        for count in 1...14 {
            let nodes = (1...count).map { item("Folder \($0)", size: Int64($0 * $0 * $0)) }.reversed()
            for size in [viewport, CGSize(width: 255, height: 490), CGSize(width: 1440, height: 847)] {
                let page = TreemapPage(Array(nodes), in: size)
                let viewport = CGRect(origin: .zero, size: size)
                let area = size.width * size.height
                XCTAssertEqual(page.tiles.count, count)
                XCTAssertEqual(page.tiles.map(\.id), nodes.map(\.path))
                XCTAssertEqual(page.listOnly, 0)
                XCTAssertFalse(page.partial)
                XCTAssertEqual(page.total, nodes.map(\.size).reduce(0,+))
                var covered: CGFloat = 0
                for (index, tile) in page.tiles.enumerated() {
                    let frame = tile.bounds
                    let drawn = frame.width * frame.height
                    XCTAssertTrue(viewport.insetBy(dx: -0.001, dy: -0.001).contains(frame))
                    XCTAssertEqual(drawn / area, CGFloat(tile.node.size) / CGFloat(page.total), accuracy: 1e-10)
                    for prior in page.tiles.prefix(index) {
                        let overlap = prior.bounds.intersection(frame)
                        XCTAssertLessThan(overlap.width * overlap.height, 0.00001)
                    }
                    covered += drawn
                }
                XCTAssertEqual(covered, area, accuracy: 0.00001)
            }
        }
    }

    func testUnknownLinkedAndZeroEntriesStayListOnly() {
        let missing = [
            item("Unreadable", size: 4096, flags: [.unavailable, .partial]),
            item("Hard link", size: 400, flags: .countedElsewhere),
            item("Empty", size: 0)
        ]
        let page = TreemapPage(missing + [item("Partial", size: 123, flags: .partial)], in: viewport)
        XCTAssertEqual(page.total, 123)
        XCTAssertTrue(page.partial)
        XCTAssertEqual(page.listOnly, 3)
        XCTAssertEqual(page.tiles.map(\.node.name), ["Partial"])
        XCTAssertEqual(page.tiles.first?.bounds.size, viewport)
        let empty = TreemapPage(missing, in: viewport)
        XCTAssertTrue(empty.tiles.isEmpty)
        XCTAssertEqual(empty.total, 0)
        XCTAssertEqual(empty.listOnly, 3)
    }

    func testExtremeWeightsAndEmptyViewports() {
        let nodes = [item("A", size: .max), item("B", size: .max), item("small", size: 1)]
        let page = TreemapPage(nodes, in: viewport)
        XCTAssertTrue(page.partial)
        XCTAssertEqual(page.total, Int64.max)
        XCTAssertTrue(page.tiles.allSatisfy { $0.bounds.width.isFinite && $0.bounds.height.isFinite })
        XCTAssertEqual(page.tiles[0].bounds.width, viewport.width / 2, accuracy: 0.001)
        XCTAssertTrue(TreemapPage(nodes, in: .zero).tiles.isEmpty)
        XCTAssertTrue(TreemapPage([], in: viewport).tiles.isEmpty)
    }

    @MainActor func testTileHoverAndLateExitEvents() async {
        let hover = LensHover()
        hover.tile("first", inside: true)
        hover.row("first", inside: false)
        XCTAssertEqual(hover.target, .tile("first"))
        hover.tile("second", inside: true)
        hover.tile("first", inside: false)
        XCTAssertEqual(hover.target, .tile("second"))
        hover.row("second", inside: true)
        hover.tile("second", inside: false)
        XCTAssertEqual(hover.target, .row("second"))
        hover.tile("third", inside: true)
        hover.tile("third", inside: false)
        XCTAssertNil(hover.path)
    }

    func testJumpRestoresSearchAndKeepsForwardHistory() {
        var history = LensHistory()
        history.search("root search")
        history.current.offset = 28
        for id in 1...4 { history.enter(item("Folder \(id)", size: 100)) }
        history.jump(to: 99)
        XCTAssertEqual(history.current.folder?.name, "Folder 4")
        history.jump(to: 1)
        XCTAssertEqual(history.current.folder?.name, "Folder 1")
        history.jump(to: 0)
        XCTAssertFalse(history.canGoBack)
        XCTAssertEqual(history.current.offset, 28)
        XCTAssertEqual(history.current.query, "root search")
        for id in 1...4 {
            history.forward()
            XCTAssertEqual(history.current.folder?.name, "Folder \(id)")
        }
        XCTAssertFalse(history.canGoForward)
    }
}
