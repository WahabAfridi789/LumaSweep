import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import LumaSweep

// Keep text crisp when generating the gallery on a non-Retina display.
private final class GalleryWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

/// Render the actual app views with entirely synthetic, in-memory reports.
/// LUMA_GALLERY_DIR="$PWD/Docs/Images" swift test --filter GalleryTests
final class GalleryTests: XCTestCase {
    private let layout = HomeLayout(home: "/Users/demo")

    @MainActor func testGallery() async throws {
        guard let path = ProcessInfo.processInfo.environment["LUMA_GALLERY_DIR"], !path.isEmpty else {
            throw XCTSkip("Set LUMA_GALLERY_DIR to generate the README screenshots.")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let store = Store(layout: layout, loginHooks: LoginHooks(status: { .notRegistered }, change: { _ in XCTFail() }))
        if ProcessInfo.processInfo.environment["LUMA_DETECTIVE_ONLY"] == "1" {
            store.galleryPreview = true
            store.animations = false
            store.disk = Disk(total: 500_000_000_000, free: 148_000_000_000)
            try await capture("welcome", store: store, in: directory)
            store.showTool(.detective)
            try await capture("intro", store: store, in: directory)
            try await detectiveGallery(store: store, directory: directory)
            return
        }
        let previousLayout = UserDefaults.standard.object(forKey: "lensLayout")
        defer {
            UserDefaults.standard.set(previousLayout, forKey: "lensLayout")
        }
        UserDefaults.standard.set("bubbles", forKey: "lensLayout")
        store.animations = ProcessInfo.processInfo.environment["LUMA_MINIMUM_SIZE"] == "1"
        store.disk = Disk(total: 500_000_000_000, free: 148_000_000_000)
        try await capture("welcome", store: store, in: directory)
        store.login = .notRegistered
        for section in SettingsSection.allCases {
            store.openSettings(section)
            try await capture(section == .general ? "settings" : "settings-\(section.symbol)", store: store, in: directory)
        }
        store.closeSettings()
        store.criteria = Criteria(folder: layout.home + "/Downloads")
        let report = sampleReport(store.criteria)
        var prior = report
        prior.items.removeFirst()
        prior.completed = report.completed.addingTimeInterval(-7200)
        store.publishGeneralScan(Catalog(prior, layout: layout), settings: store.criteria)
        store.publishGeneralScan(Catalog(report, layout: layout), settings: store.criteria)
        try await capture("smart-care", store: store, in: directory)

        store.navigate(.login)
        store.performance.history = samplePerformance()
        try await capture("performance", store: store, in: directory)
        store.navigate(.login, loginItems: true)
        try await capture("login", store: store, in: directory)
        store.navigate(.cleanup)
        store.selection.bulk(Array(report.items.prefix(2)), include: true)
        store.projectSize = "140"
        try await capture("cleanup", store: store, in: directory)
        store.openSettings(.storage)
        try await capture("planner", store: store, in: directory)
        store.closeSettings()
        store.projectSize = ""

        store.selection.clear()
        store.navigate(.files)
        try await capture("large-files", store: store, in: directory)
        store.filter = .duplicate
        store.selection.toggle(try XCTUnwrap(report.items.first { $0.match?.keep == false }))
        try await capture("duplicates", store: store, in: directory)

        store.selection.clear()
        store.rememberExclusion(report.items[0])
        store.selection.exclude(report.items[2])
        store.navigate(.excluded)
        try await capture("exclusions", store: store, in: directory)

        store.animations = true
        store.navigate(.space)
        store.showFolderMap(layout.home, catalog: try sampleMap())
        try await capture("space-lens", store: store, in: directory, hover: layout.home + "/Projects")
        UserDefaults.standard.set("treemap", forKey: "lensLayout")
        try await capture("treemap", store: store, in: directory, hover: layout.home + "/Pictures", treemap: true)
        let baseline = try sampleMap(growth: -1800)
        let current = try sampleMap()
        let changes = try XCTUnwrap(FolderChanges.compare(baseline.report, current.report, root: layout.home))
        store.showFolderMap(layout.home, catalog: current, changes: changes, openChanges: true)
        try await capture("folder-changes", store: store, in: directory)

        store.galleryPreview = true
        store.performance.history = samplePerformance()
        try await detectiveGallery(store: store, directory: directory)
        for tool in MacTool.allCases where tool != .detective {
            store.showTool(tool)
            try await capture("tool-" + String(describing: tool), store: store, in: directory)
        }
    }

    @MainActor private func detectiveGallery(store: Store, directory: URL) async throws {
        let before = try sampleMap(growth: -1800, detective: true)
        let after = try sampleMap(detective: true)
        let changes = try FolderChanges.compare(before.report, after.report, root: layout.home, includeDeep: true)
        func analysis(_ catalog: Catalog, free: Int64) throws -> SpaceDetective {
            let report = try XCTUnwrap(SpaceDetective.analyze(catalog.report, home: layout.home, free: free))
            var sizes: [String: Int64] = [:]
            for item in report.findings {
                if let source = item.source { sizes[source.rawValue] = item.node.size }
            }
            let reading = DetectiveReading(date: report.date, device: 1, inode: 1, free: free, sizes: sizes)
            return SpaceDetective(date: report.date, findings: report.findings, reading: reading,
                                  partial: false, measured: report.measured, locations: report.locations)
        }
        store.showFolderMap(layout.home, catalog: before, detective: try analysis(before, free: 150_100_000_000))
        store.showFolderMap(layout.home, catalog: after, changes: changes, detective: try analysis(after, free: 148_000_000_000))
        store.showTool(.detective)
        try await capture("tool-detective", store: store, in: directory)
        store.inspectInLens(changes: true)
        try await capture("nested-changes", store: store, in: directory)
    }

    private func samplePerformance() -> PerformanceHistory {
        var history = PerformanceHistory()
        let names = ["Studio", "Atlas Browser", "Canvas", "Mail", "Reader", "Sketchbook"]
        let sizes: [Int64] = [3430, 2530, 1570, 740, 388, 302]
        let changes: [Int64] = [5, 12, -2, 0, -1, 2]
        let activity: [UInt64] = [74, 22, 5, 1, 2, 12]
        var busy: UInt32 = 0
        for t in 0...60 {
            busy += UInt32(32 + 12 * sin(Double(t) / 4)) + UInt32((t * 13) % 21)
            var apps = [AppReading]()
            for i in names.indices {
                let key = ProcessKey(pid: Int32(1000 + i), start: 1)
                var ticks = [key: activity[i] * UInt64(t)]
                if i == 1 {
                    for k in 1...8 { ticks[ProcessKey(pid: Int32(5000 + k), start: 2)] = 0 }
                }
                let mb = sizes[i] + changes[i] * Int64(t)
                apps.append(AppReading(id: key, name: names[i], bundle: "org.example.app", path: "/Applications/Sample.app",
                                       footprint: mb * 1048576, cpuTicks: ticks))
            }
            let sample = PerformanceSample(time: Date(timeIntervalSince1970: 1_790_611_200 + Double(t * 2)),
                                           ticks: UInt64(t * 100), pressure: .normal, physical: 16 << 30,
                                           compressed: 1_300_000_000, swap: 288 << 20,
                                           cpu: ProcessorTicks(user: busy, system: 0, idle: UInt32(t + 1) * 100 - busy, nice: 0),
                                           apps: apps, unreadable: 0)
            history.add(sample)
        }
        return history
    }

    private func sampleReport(_ criteria: Criteria) -> Report {
        let policy = Policy(layout: layout, criteria: criteria)
        var report = Report()
        report.completed = Date(timeIntervalSince1970: 1_790_611_200)
        report.visited = 28_413
        func sample(_ path: String, _ kind: Kind, _ mb: Int64) -> Entry {
            var value = stat()
            value.st_mode = S_IFREG | 0o600
            value.st_nlink = 1
            value.st_ino = ino_t(report.items.count + 100)
            value.st_size = mb * 1_000_000
            value.st_blocks = (value.st_size + 511) / 512
            value.st_mtimespec.tv_sec = 1_764_028_800
            return Entry(path: path, kind: kind, reason: policy.explanation(kind), stamp: Fingerprint(value), parent: 3)
        }
        let files: [(Kind, String, Int64)] = [
            (.cache, "Library/Caches/Canvas/Previews.cache", 1_240),
            (.cache, "Library/Caches/Studio/Render.cache", 860),
            (.cache, "Library/Caches/Atlas/Map Tiles.cache", 648),
            (.cache, "Library/Caches/Canvas/Thumbnails.cache", 452),
            (.cache, "Library/Caches/Reader/Artwork.cache", 315),
            (.cache, "Library/Caches/Studio/Waveforms.cache", 242),
            (.temp, "Library/Caches/Studio/Preview.tmp", 104),
            (.logs, "Library/Logs/Canvas/Diagnostics.log", 42),
            (.machineCache, "FixtureSystem/Library/Caches/Studio", 640),
            (.machineLog, "FixtureSystem/Library/Logs/Studio", 18),
            (.languages, "FixtureSystem/Applications/Atlas.app/Contents/Resources/fr.lproj", 12),
            (.builds, "Library/Developer/Xcode/DerivedData/Sketchbook", 3_156),
            (.backups, "Library/Application Support/MobileSync/Backup/Device", 8_312),
            (.agent, "Library/LaunchAgents/com.example.atlas.plist", 1),
            (.leftover, "Library/Preferences/com.example.sketchbook.plist", 2),
            (.support, "Library/Application Support/com.example.sketchbook", 426),
            (.both, "Downloads/Concert.mov", 1_820),
            (.large, "Downloads/Voice Over.wav", 342),
            (.large, "Downloads/Design Assets.zip", 138),
            (.old, "Downloads/Field Guide.pdf", 36),
            (.old, "Downloads/Coastline.jpg", 16),
            (.installer, "Downloads/Studio.dmg", 640)
        ]
        for (kind, suffix, mb) in files {
            report.items.append(sample(layout.home + "/" + suffix, kind, mb))
        }
        let groups: [(String, Int64)] = [
            ("Coastline.mov", 922), ("Portfolio.zip", 512), ("Overture.wav", 186),
            ("Field Notes.pdf", 42), ("Patterns.zip", 37), ("Workshop.pdf", 18)
        ]
        for (name, mb) in groups {
            let path = layout.home + "/Downloads/"
            let first = sample(path + name, .duplicate, mb)
            let paths = [first.path, path + "Copies/" + name]
            report.clusters.append(Cluster(kind: .duplicate, paths: paths))
            for file in paths {
                var item = sample(file, .duplicate, mb)
                item.match = MatchLink(anchor: first.path, stamp: first.stamp, keep: file == first.path, exact: true)
                report.items.append(item)
            }
        }
        return report
    }

    private func sampleMap(growth: Int64 = 0, detective: Bool = false) throws -> Catalog {
        let folders: [(String, Int64)] = [
            ("Documents", detective ? 18_240 : 48_240), ("Library", 35_160), ("Pictures", 19_860), ("Downloads", 10_450),
            ("Movies", 8_400), ("Music", 6_750), ("Projects", 5_300), ("Desktop", 3_170),
            ("Applications", 2_381), (".cache", 942), ("Fonts", 760), ("Books", 633),
            ("Public", 518), ("Artwork", 325)
        ]
        var map = StorageMap()
        var home = try map.makeRecord(layout.home)
        home.flags = .directory
        var children: [StorageMap.Record] = []
        for (name, mb) in folders {
            var folder = try map.makeRecord(name)
            folder.flags = name.hasPrefix(".") ? [.directory, .hidden] : .directory
            let filenames = ["Downloads": "Coastline.mov", "Music": "Session mix.wav", "Projects": "Render cache.bin"]
            var data = try map.makeRecord(detective ? (filenames[name] ?? "Sample.dat") : "Sample.dat")
            data.allocated = (mb + (name == "Downloads" ? growth : name == "Projects" ? growth / 2 : name == "Music" ? -growth / 3 : 0)) * 1_000_000
            data.logical = mb * 1_040_000
            var leaves = [data]
            if detective && name == "Library" {
                leaves = try [("Caches", 24100), ("Application Support", 13200), ("Developer", 4400)].map { title, mb in
                    var item = try map.makeRecord(title)
                    item.flags = .directory
                    item.allocated = Int64(mb) * 1_000_000
                    item.logical = item.allocated
                    return item
                }
            }
            if detective && name == "Downloads" {
                for (title, mb) in [("Field recording.wav", 6010), ("Textures.zip", 4750), ("Design library.dmg", 3310)] {
                    var item = try map.makeRecord(title)
                    item.allocated = Int64(mb) * 1_000_000
                    item.logical = item.allocated
                    leaves.append(item)
                }
            }
            try map.put(&leaves, into: &folder)
            folder.allocated = leaves.reduce(0) { $0 + $1.allocated }
            folder.logical = leaves.reduce(0) { $0 + $1.logical }
            home.allocated += folder.allocated
            home.logical += folder.logical
            children.append(folder)
        }
        try map.put(&children, into: &home)
        var roots = [home]
        try map.finish(&roots, files: folders.count)
        var report = Report()
        report.completed = Date(timeIntervalSince1970: growth == 0 ? 1_790_613_000 : 1_790_611_200)
        report.space.storage = map
        report.space.total = home.logical
        return Catalog(report, layout: layout)
    }

    @MainActor private func capture(_ name: String, store: Store, in directory: URL, hover: String? = nil, treemap: Bool = false) async throws {
        let minimum = ProcessInfo.processInfo.environment["LUMA_MINIMUM_SIZE"] == "1"
        let frame = NSRect(x: 0, y: 0, width: minimum ? 1000 : 1080, height: minimum ? 625 : (hover == nil ? 700 : 760))
        let view = NSHostingView(rootView: RootView().environmentObject(store)
            .frame(width: frame.width, height: frame.height)
            .environment(\.colorScheme, .dark).environment(\.displayScale, 2))
        view.frame = frame
        let window = GalleryWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        if let hover {
            store.lensHover.set(treemap ? .tile(hover) : .bubble(hover))
            try await Task.sleep(for: .milliseconds(400))
        }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(frame.width * 2), pixelsHigh: Int(frame.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let jpeg = try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.94]))
        try jpeg.write(to: directory.appendingPathComponent(name + ".jpg"), options: .atomic)
    }
}
