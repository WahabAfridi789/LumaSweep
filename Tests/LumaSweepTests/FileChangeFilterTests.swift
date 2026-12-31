import XCTest
@testable import LumaSweep

final class FileChangeFilterTests: XCTestCase {
    private let root = "/fixture/Home"

    private var rows: [FolderChanges.Change] {
        [
            .init(path: root + "/Downloads/movie.mp4", directory: false, previous: nil, current: 240),
            .init(path: root + "/Exports/movie.mp4", directory: false, previous: 200, current: nil),
            .init(path: root + "/build/cache", directory: false, previous: 0, current: 120),
            .init(path: root + "/cache", directory: false, previous: 90, current: 0)
        ]
    }

    func testNewAndMissingStaySeparateFromChangesToExistingFiles() {
        XCTAssertEqual(rows.map(FileChangeFilter.kind(of:)), [.new, .missing, .grew, .shrank])
        for (row, filter) in zip(rows, [FileChangeFilter.new, .missing, .grew, .shrank]) {
            XCTAssertEqual(filter.results(in: rows, root: root, matching: "").map(\.path), [row.path])
        }
    }

    func testRelativePathSearchPreservesRankingAndCombinesWithFilter() {
        let all = FileChangeFilter.all
        XCTAssertEqual(all.results(in: rows, root: root, matching: "MOVIE").map(\.path), rows.prefix(2).map(\.path))
        XCTAssertEqual(all.results(in: rows, root: root, matching: "exports/movie").map(\.path), [rows[1].path])
        XCTAssertTrue(all.results(in: rows, root: root, matching: "fixture").isEmpty)
        XCTAssertTrue(FileChangeFilter.new.results(in: rows, root: root, matching: "exports/movie").isEmpty)
        XCTAssertEqual(FileChangeFilter.shrank.results(in: rows, root: root, matching: "cache").map(\.path), [rows[3].path])
    }
}
