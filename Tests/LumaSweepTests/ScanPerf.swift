import Foundation
import Darwin
import XCTest
@testable import LumaSweep

final class ScanPerf: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var layout: HomeLayout { HomeLayout(home:root.path) }

    private var temporaryPath: String? {
        guard let p = realpath(fm.temporaryDirectory.path,nil) else { return nil }
        defer { free(p) }
        return String(cString:p)
    }

    override func setUpWithError() throws {
        let directory = URL(fileURLWithPath:try XCTUnwrap(temporaryPath),isDirectory:true)
        root = directory.appendingPathComponent("LumaScanPerf-\(UUID())",isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
    }

    override func tearDownWithError() throws {
        guard let root, root.lastPathComponent.hasPrefix("LumaScanPerf-"),
              root.deletingLastPathComponent().path == temporaryPath else { return }
        try fm.removeItem(at:root)
    }

    private func makeFiles(_ path: String, count: Int, size: Int, ext: String = "cache") throws {
        try fm.createDirectory(atPath:path,withIntermediateDirectories:true)
        let bytes = Data(repeating:42,count:size)
        for i in 0..<count {
            let name = path + "/item-\(i).\(ext)"
            let fd = open(name,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC,0o600)
            guard fd >= 0 else { throw SafeFS.failure() }
            defer { close(fd) }
            guard bytes.withUnsafeBytes({write(fd,$0.baseAddress,size)}) == size else { throw SafeFS.failure() }
        }
    }

    // Opt in to the larger release-mode benchmark with LUMA_BENCH_SCAN=1.
    func testScanThroughput() throws {
        let benchmark = ProcessInfo.processInfo.environment["LUMA_BENCH_SCAN"] == "1"
        let groups = benchmark ? 100 : 3
        let count = benchmark ? 100 : 8
        let generated = groups * count
        for i in 0..<groups {
            try makeFiles(layout.caches + "/DemoBrowser/Profile/LocalStore/Cache/Chunk-\(i)",count:count*2,size:128)
            try makeFiles(layout.derived + "/Demo/Build/Intermediates.noindex/Test/Products/Cache-\(i)",count:count,size:64,ext:"o")
        }
        // Reuse the same temporary tree to cover both the dedicated map and
        // general scan. Every small leaf must appear in the compact index.
        let mapStart = DispatchTime.now().uptimeNanoseconds
        let map = try Inventory.folderMap(layout.home,layout:layout)
        let catalog = Catalog(map,layout:layout)
        let mapTime = Double(DispatchTime.now().uptimeNanoseconds-mapStart) / 1_000_000
        XCTAssertEqual(map.space.total,Int64(generated*320))
        let storage = try XCTUnwrap(map.space.storage)
        XCTAssertEqual(storage.root.files,generated*3)
        let home = try XCTUnwrap(storage.find(layout.home))
        let rows = LensRows(catalog,parent:home)
        XCTAssertEqual(rows.node(0)?.path,layout.home+"/Library")
        XCTAssertEqual(storage.find(layout.caches+"/DemoBrowser/Profile/LocalStore/Cache/Chunk-0")?.range.count,count*2)
        XCTAssertTrue(map.items.isEmpty)
        if benchmark { print("MAP_BENCH 30000 files including index",mapTime,"ms") }
        let policy = Policy(layout:layout,criteria:Criteria(),now:Date().addingTimeInterval(14*86400))
        var elapsed = [Double]()
        for _ in 0..<(benchmark ? 5 : 1) {
            let start = DispatchTime.now().uptimeNanoseconds
            var split = start
            var events = 0
            let scanner = FolderScanner(policy:policy,appFound:{_ in false},progress:{ update in
                events += 1
                if update.label == "Logs" { split = DispatchTime.now().uptimeNanoseconds }
            })
            let result = try scanner.run()
            let finish = DispatchTime.now().uptimeNanoseconds
            let ms = Double(finish-start) / 1_000_000
            elapsed.append(ms)
            XCTAssertEqual(result.items.filter(\.kind.routine).count,generated*2)
            XCTAssertEqual(result.space.total,Int64(generated*320))
            XCTAssertEqual(result.space.nodes[layout.derived]?.files,generated)
            XCTAssertEqual(result.space.nodes[layout.caches]?.files,generated*2)
            XCTAssertEqual(result.problemCount,0)
            guard benchmark else { return }
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            print("SCAN_BENCH 30000 files, \(ms) ms, caches \(Double(split-start)/1_000_000) ms, updates \(events), process peak RSS \(usage.ru_maxrss) bytes")
        }
        print("SCAN_BENCH median \(elapsed.sorted()[elapsed.count / 2]) ms")
    }
}

extension ScanPerf {
    func testRunningBytesIncludeBothKindsOfEvictionAndSkipProtectedItems() throws {
        try makeFiles(layout.caches + "/Tiny",count:32,size:57)
        try makeFiles(layout.logs + "/Medium",count:8,size:213,ext:"log")
        try makeFiles(layout.logs + "/Ignored",count:4,size:8192,ext:"txt")
        try makeFiles(layout.backup + "/DEVICE",count:3,size:4096)
        let policy = Policy(layout:layout,criteria:Criteria(),now:Date().addingTimeInterval(8*86400))
        var readings: [Int64] = []
        var scanner = FolderScanner(policy:policy,limit:3,progress:{ update in
            if let bytes = update.routineBytes { readings.append(bytes) }
        })
        let report = try scanner.run()
        let sum: Int64 = 32*57 + 8*213
        XCTAssertEqual(readings.last,sum)
        XCTAssertEqual(readings,readings.sorted())
        XCTAssertEqual(report.omittedRoutineCount,37)
        XCTAssertEqual(report.omittedRoutineBytes,sum - 3*213)
        XCTAssertEqual(report.omittedRoutineEstimate,sum - 3*213)
        XCTAssertEqual(report.items.filter(\.kind.routine).reduce(report.omittedRoutineBytes) { $0 + $1.size },sum)
        XCTAssertGreaterThan(report.space.total,sum)
        var checks = 0
        scanner.cancelled = { checks += 1; return checks > 12 }
        XCTAssertThrowsError(try scanner.run()) { XCTAssertTrue($0 is CancellationError) }
    }

    func testBatchedMapCountsChildrenAfterDetailLimit() {
        var initial = SpaceIndex()
        initial.limit = 4
        var map = ScanMap(initial)
        map.add("/home/A/one",in:"/home/A",size:7,root:"/home")
        map.add("/home/A/one",in:"/home/A",size:7,root:"/home")
        map.add("/home/A/B/two",in:"/home/A/B",size:11,root:"/home")
        map.add("/home/A/three",in:"/home/A",size:13,root:"/home")
        map.add("/home/C/four",in:"/home/C",size:17,root:"/home")
        map.add("/other/five",in:"/other",size:19,root:"/other")
        let result = map.finish()
        XCTAssertTrue(result.limited)
        XCTAssertEqual(result.total,67)
        XCTAssertEqual(result.nodes["/home"]?.size,48)
        XCTAssertEqual(result.nodes["/home"]?.files,4)
        XCTAssertEqual(result.nodes["/home/A"]?.size,31)
        XCTAssertEqual(result.nodes["/home/A/B"]?.size,11)
        XCTAssertEqual(result.nodes["/other"]?.size,19)
        XCTAssertNil(result.nodes["/home/C"])
        XCTAssertEqual(result.nodes["/home/A/one"]?.parent,"/home/A")
    }

    func testEqualPrefixIsInsufficientAndLargeReadsAreCancellable() throws {
        let folder = layout.home + "/Downloads"
        try makeFiles(folder,count:3,size:1_200_000,ext:"bin")
        let third = URL(fileURLWithPath:folder + "/item-2.bin")
        let handle = try FileHandle(forWritingTo:third)
        try handle.seek(toOffset:1_199_999)
        try handle.write(contentsOf:Data([31]))
        try handle.close()
        let policy = Policy(layout:layout,criteria:Criteria(folder:folder,megabytes:1,deep:false,minimumKB:0))
        let report = try FolderScanner(policy:policy).run()
        XCTAssertEqual(report.clusters.count,1)
        XCTAssertEqual(report.clusters.first?.paths.count,2)
        XCTAssertEqual(report.items.first { $0.path == third.path }?.kind,.large)
        let match = try XCTUnwrap(report.items.first { $0.kind == .duplicate && $0.selectable })
        let link = try XCTUnwrap(match.match)
        var checks = 0
        let cancel = { checks += 1; return checks > 1 }
        XCTAssertThrowsError(try CheckedRead.digest(match,cancelled:cancel)) { XCTAssertTrue($0 is CancellationError) }
        checks = 0
        XCTAssertThrowsError(try CheckedRead.same(match,path:link.anchor,stamp:link.stamp,cancelled:cancel)) { XCTAssertTrue($0 is CancellationError) }
    }
}

extension ScanPerf {
    // Exercise record and UTF-8 name page boundaries well beyond 3.1’s
    // 180k index threshold without creating 200k real files.
    func testSpaceLensLargeCompactIndexRetainsEveryEntry() throws {
        var map = StorageMap()
        var children = [StorageMap.Record]()
        let n = 200_013
        for i in 0..<n {
            var child = try map.makeRecord(".sample-📁-\(i)")
            child.logical = Int64(i)
            child.allocated = Int64(i / 10) * 4096
            children.append(child)
        }
        var home = try map.makeRecord("/fixture")
        home.flags = .directory
        home.allocated = children.reduce(0) { $0 + $1.allocated }
        home.logical = children.reduce(0) { $0 + $1.logical }
        try map.put(&children,into:&home)
        var roots = [home]
        try map.finish(&roots,files:n)
        let folder = try XCTUnwrap(map.child(0,of:map.root))
        XCTAssertEqual(folder.range.count,n)
        XCTAssertEqual(folder.logical,Int64(n*(n-1)/2))
        for i in [0,1,16383,16384,32768,66000,179999,180000,n-2,n-1] {
            XCTAssertEqual(map.child(i,of:folder)?.path,"/fixture/.sample-📁-\(n-1-i)")
        }
        XCTAssertNil(map.child(n,of:folder))
    }
}
