import XCTest
import SwiftUI
import ServiceManagement
@testable import LumaSweep

private final class FixtureTrash: TrashMoving {
    let root: String
    var calls: [String] = []
    var fail = false
    init(_ root: String) { self.root = root }
    func move(_ url: URL) throws {
        guard url.path.hasPrefix(root + "/") else { throw SweepError("Outside fixture!") }
        calls.append(url.path)
        if fail { throw POSIXError(.EACCES) }
        try FileManager.default.moveItem(atPath: url.path, toPath: root + "/Bin/" + UUID().uuidString)
    }
}

final class Flows: XCTestCase {
    private let fm = FileManager.default
    private var base: String!
    private var trash: FixtureTrash!
    private var layout: HomeLayout { HomeLayout(home:base) }
    private var folder: String { base + "/Downloads" }
    private var criteria: Criteria { Criteria(folder:folder,megabytes:10,days:90,deep:false,compare:false) }
    private var policy: Policy { Policy(layout:layout,criteria:criteria) }
    private var scan: FolderScanner { FolderScanner(policy:policy, appFound: { $0 == "org.example.installed" }) }
    private var cleanup: Cleanup { Cleanup(policy:policy,trash:trash) }

    private var temporary: String {
        let ptr = realpath(fm.temporaryDirectory.path, nil)!
        defer { free(ptr) }
        return String(cString:ptr)
    }

    override func setUpWithError() throws {
        base = temporary + "/LumaFixture-\(UUID())"
        for path in [layout.caches, layout.logs, layout.preferences, layout.agents, folder, base + "/Bin"] {
            try fm.createDirectory(atPath:path,withIntermediateDirectories:true)
        }
        trash = FixtureTrash(base)
    }
    override func tearDownWithError() throws {
        guard let base, base.hasPrefix(temporary + "/LumaFixture-") else { return }
        try fm.removeItem(atPath:base)
    }

    @discardableResult private func file(_ path: String, age: Int = 10, size: Int = 120) throws -> String {
        try fm.createDirectory(atPath:(path as NSString).deletingLastPathComponent,withIntermediateDirectories:true)
        XCTAssertTrue(fm.createFile(atPath:path,contents:Data(repeating:42,count:size)))
        try fm.setAttributes([.modificationDate:Date().addingTimeInterval(-Double(age)*86400)],ofItemAtPath:path)
        return path
    }
    private func seed() throws {
        try file(layout.caches + "/Orbit/Thumbnails/preview.cache",size:8192)
        try file(layout.caches + "/Orbit/chunk.tmp",age:3,size:4096)
        try file(layout.logs + "/Editor/Render.log",size:6600)
        try file(layout.preferences + "/org.example.installed.plist")
        try file(layout.preferences + "/org.example.removed.plist")
        try file(layout.agents + "/org.example.sync.plist")
        try file(folder + "/Archive Notes.pdf",age:120)
        try file(folder + "/App.dmg")
        try file(folder + "/Fresh.mov",age:1,size:10_000_000)
        try file(folder + "/Old.mov",age:100,size:10_000_001)
    }

    func testAllCategoriesAndReadOnlyScan() throws {
        try seed()
        let before = try fm.subpathsOfDirectory(atPath:base).sorted()
        let report = try scan.run()
        XCTAssertEqual(report.problemCount,0,"\(report.issues)")
        XCTAssertEqual(Set(report.items.map(\.kind)),Set([.cache,.logs,.temp,.agent,.leftover,.installer,.old,.large,.both]))
        XCTAssertEqual(report.items.count,9)
        XCTAssertTrue(report.items.allSatisfy { !$0.reason.isEmpty && fm.fileExists(atPath:$0.path) && $0.size > 0 })
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath:base).sorted(),before)
        for item in report.items {
            let attrs = try fm.attributesOfItem(atPath:item.path)
            XCTAssertEqual((attrs[.size] as? NSNumber)?.int64Value,item.size)
            XCTAssertEqual(try Data(contentsOf:URL(fileURLWithPath:item.path)),Data(repeating:42,count:Int(item.size)))
        }
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testFolderIsOptIn() throws {
        try file(folder + "/Archive.pdf",age:300)
        let report = try FolderScanner(policy:Policy(layout:layout,criteria:Criteria())).run()
        XCTAssertTrue(report.items.isEmpty)
        XCTAssertFalse(policy.validFolder(layout.home))
        XCTAssertFalse(policy.validFolder(layout.home + "2/Fake"))
        XCTAssertFalse(policy.validFolder(layout.home + "/lIBrAry/Caches"))
        XCTAssertFalse(policy.validFolder(layout.home + "/Downloads/../Library"))
        XCTAssertFalse(policy.validFolder("/System/Library"))
    }

    func testProtectedFilesAndLinks() throws {
        for name in [".hidden", "Archive.app/blob", "com.apple.demo/abc","id_rsa","Locked.keychain-db","old.sqlite","photo.jpeg","a.db-wal","a.pdf","Vault.photoslibrary/image", "keys.pem"] {
            try file(layout.caches + "/" + name)
        }
        try file(layout.logs + "/unrelated.txt")
        try file(layout.caches + "/active.cache",age:0)
        try file(layout.caches + "/notyet.tmp",age:1)
        try file(folder + "/Keys.p12",age:120)
        try file(folder + "/sync.icloud",age:120)
        try file(folder + "/.ssh/secret",age:120)
        try file(folder + "/Library/secret",age:120)
        try file(folder + "/backup.sparsebundle/secret",age:120)
        try file(layout.caches + "/blank",size:0)
        let exe = try file(layout.caches + "/executable")
        try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:exe)
        let target = try file(base + "/personal/important")
        try fm.createSymbolicLink(atPath:layout.caches + "/link",withDestinationPath:target)
        try fm.createSymbolicLink(atPath:layout.logs + "/dir",withDestinationPath:base + "/personal")
        try fm.linkItem(atPath:target,toPath:layout.caches + "/hard")
        let result = try scan.run()
        XCTAssertTrue(result.items.isEmpty,"\(result.items.map(\.path))")
        XCTAssertEqual(try Data(contentsOf:URL(fileURLWithPath:target)).count,120)
    }

    func testExclusionSelectionAndEstimate() throws {
        try seed()
        let files = try scan.run().items
        var selection = Selection()
        XCTAssertTrue(selection.plan(files).items.isEmpty)
        selection.bulk(files,include:true)
        XCTAssertEqual(selection.selected.count,3)
        let cache = try XCTUnwrap(files.first { $0.kind == .cache })
        selection.exclude(cache)
        selection.toggle(cache)
        selection.bulk(files,include:true)
        for item in files where item.kind.locked { selection.toggle(item) }
        let plan = selection.plan(files)
        XCTAssertEqual(plan.items.count,2)
        XCTAssertEqual(plan.estimate,plan.items.reduce(0){$0 + min($1.size,$1.stamp.allocated)})
        selection.clear()
        XCTAssertTrue(selection.exclusions.contains(cache.id))
        selection.allow(cache.id)
        selection.toggle(cache)
        XCTAssertEqual(selection.plan(files).items,[cache])
    }

    func testExplicitApprovalAndFixtureMove() throws {
        let a = try file(layout.caches + "/Example/entry.bin")
        let b = try file(folder + "/Manual.pdf",age:100)
        let plan = Plan(items:try scan.run().items)
        XCTAssertEqual(plan.items.count,2)
        XCTAssertThrowsError(try cleanup.perform(plan,confirmed:false,personalApproved:true))
        XCTAssertThrowsError(try cleanup.perform(plan,confirmed:true,personalApproved:false))
        XCTAssertThrowsError(try cleanup.perform(Plan(items:plan.items + plan.items),confirmed:true,personalApproved:true))
        XCTAssertThrowsError(try cleanup.perform(Plan(items:[]),confirmed:true,personalApproved:true))
        XCTAssertTrue(trash.calls.isEmpty)
        let result = try cleanup.perform(plan,confirmed:true,personalApproved:true)
        XCTAssertTrue(result.failures.isEmpty,"\(result.failures)")
        XCTAssertEqual(Set(trash.calls),[a,b])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath:base + "/Bin").count,2)
    }

    func testChangedReplacedAndMissingAreRejected() throws {
        let a = try file(layout.logs + "/app.log")
        let b = try file(layout.caches + "/old")
        let c = try file(layout.caches + "/gone")
        let plan = Plan(items:try scan.run().items)
        try Data("changed".utf8).write(to:URL(fileURLWithPath:a))
        try fm.moveItem(atPath:b,toPath:base + "/original")
        try file(b)
        try fm.removeItem(atPath:c)
        let result = try cleanup.perform(plan,confirmed:true,personalApproved:false)
        XCTAssertEqual(result.failures.count,3)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testSymlinkParentSubstitutionIsRejected() throws {
        let dir = layout.caches + "/Example"
        let filePath = try file(dir + "/preview")
        let plan = Plan(items:try scan.run().items)
        try fm.moveItem(atPath:dir,toPath:base + "/substitute")
        try fm.createSymbolicLink(atPath:dir,withDestinationPath:base + "/substitute")
        let result = try cleanup.perform(plan,confirmed:true,personalApproved:false)
        XCTAssertEqual(result.failures.count,1)
        XCTAssertTrue(fm.fileExists(atPath:filePath))
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testRootRedirectAndSymlinkInSelectionAreRejected() throws {
        let elsewhere = base + "/other"
        try file(elsewhere + "/data")
        try fm.removeItem(atPath:layout.caches)
        try fm.createSymbolicLink(atPath:layout.caches,withDestinationPath:elsewhere)
        try fm.createSymbolicLink(atPath:folder + "/shortcut",withDestinationPath:elsewhere)
        let report = try scan.run()
        XCTAssertTrue(report.items.isEmpty)
        XCTAssertGreaterThan(report.problemCount,0)
        XCTAssertThrowsError(try SafeFS.checkFolder(folder + "/shortcut",policy:policy, device:SafeFS.homeDevice(layout)))
    }

    func testNoDeletionFallbackAndPartialSuccess() throws {
        let path = try file(layout.logs + "/App.log")
        let plan = Plan(items:try scan.run().items)
        trash.fail = true
        let result = try cleanup.perform(plan,confirmed:true,personalApproved:false)
        XCTAssertEqual(trash.calls,[path])
        XCTAssertEqual(result.failures.count,1)
        XCTAssertTrue(fm.fileExists(atPath:path))
        trash.fail = false
        let other = try file(layout.logs + "/Other.log")
        let both = Plan(items:try scan.run().items)
        try fm.removeItem(atPath:other)
        let partial = try cleanup.perform(both,confirmed:true,personalApproved:false)
        XCTAssertEqual(partial.moved.count,1)
        XCTAssertEqual(partial.failures.count,1)
    }

    func testProtectedAndForgedCategoryRejected() throws {
        try file(layout.preferences + "/org.test.example.plist")
        try file(layout.agents + "/org.test.agent.plist")
        let entries = try scan.run().items
        let one = try XCTUnwrap(entries.first)
        let fake = Entry(path:one.path,kind:.cache,reason:"",stamp:one.stamp,parent:one.parent)
        XCTAssertEqual(try cleanup.perform(Plan(items:entries),confirmed:true,personalApproved:true).failures.count,2)
        XCTAssertEqual(try cleanup.perform(Plan(items:[fake]),confirmed:true,personalApproved:true).failures.count,1)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testCancellationResultLimitAndStorage() throws {
        for i in 1...18 { try file(layout.caches + "/file\(i)",size:i) }
        var scanner = scan
        scanner.limit = 3
        let report = try scanner.run()
        XCTAssertEqual(report.items.map(\.size),[18,17,16])
        XCTAssertEqual(report.omitted,15)
        scanner.cancelled = { true }
        XCTAssertThrowsError(try scanner.run()) { XCTAssertTrue($0 is CancellationError) }
        var operation = cleanup
        operation.cancelled = { true }
        XCTAssertTrue(try operation.perform(Plan(items:report.items),confirmed:true,personalApproved:false).stopped)
        XCTAssertTrue(trash.calls.isEmpty)
        let disk = try Disk.read(home:base)
        XCTAssertGreaterThan(disk.total,0)
        XCTAssertTrue((0...1).contains(disk.fraction))
    }

    @MainActor func testReviewModelAndScreens() async throws {
        try seed()
        let store = Store(layout:layout,mover:trash, loginHooks:LoginHooks(status:{ .notRegistered },change:{_ in XCTFail()}))
        store.disk = Disk(total:500_000_000_000,free:90_000_000_000)
        try await capture("home",store)
        store.criteria = criteria
        store.report = try scan.run()
        store.lastScan = criteria
        try await capture("results",store)
        store.navigate(.cleanup)
        XCTAssertEqual(store.visibleItems.count,3)
        store.search = "render"
        XCTAssertEqual(store.visibleItems.count,1)
        store.selection.bulk(store.visibleItems,include:true)
        store.search = ""
        try await capture("review",store)
        store.navigate(.apps)
        XCTAssertEqual(store.visibleItems.count,1)
        store.navigate(.login, loginItems: true)
        XCTAssertEqual(store.visibleItems.count,1)
        XCTAssertTrue(store.visibleItems.allSatisfy { !$0.selectable })
        try await capture("login",store)
        store.navigate(.files)
        store.filter = .installer
        XCTAssertEqual(store.visibleItems.count,1)
        store.selection.toggle(try XCTUnwrap(store.visibleItems.first))
        store.review()
        XCTAssertEqual(store.panel,.confirm)
        XCTAssertEqual(store.pending.personalCount,1)
        XCTAssertEqual(store.pending.items.count,2)
        store.confirm(personal:false)
        XCTAssertFalse(store.busy)
        store.panel = nil
        try await capture("files",store)
        store.invalidatePersonal()
        XCTAssertFalse(store.folderIsCurrent)
        XCTAssertTrue(store.plan.items.isEmpty)
        XCTAssertTrue(store.visibleItems.isEmpty)
    }

    @MainActor func testFullScanReviewCancelConfirmAndRefresh() async throws {
        try file(layout.caches + "/Grove/chunk.cache", size:8192)
        try file(layout.logs + "/Grove/App.log", size:9000)
        let important = try file(folder + "/Important.pdf",age:190)
        let store = Store(layout:layout, mover:trash, loginHooks:LoginHooks(status:{ .notRegistered },change:{_ in XCTFail()}))
        store.criteria = criteria
        store.scan()
        XCTAssertTrue(store.busy)
        for _ in 0..<300 where store.busy { try await Task.sleep(nanoseconds:10_000_000) }
        XCTAssertFalse(store.busy)
        XCTAssertNil(store.error)
        XCTAssertEqual(store.report?.items.count,3)
        XCTAssertTrue(store.plan.items.isEmpty)
        store.navigate(.cleanup)
        XCTAssertEqual(store.groups.count,2)
        store.group = store.groups.first?.key
        XCTAssertEqual(store.visibleItems.count,1)
        store.selection.bulk(store.visibleItems,include:true)
        store.navigate(.files)
        let personal = try XCTUnwrap(store.visibleItems.first)
        store.selection.toggle(personal)
        store.review()
        XCTAssertEqual(store.pending.items.count,2)
        store.panel = nil
        store.confirm(personal:true)
        XCTAssertTrue(trash.calls.isEmpty)
        store.review()
        store.selection.exclude(personal)
        store.confirm(personal:true)
        XCTAssertFalse(store.busy, "A changed selection must invalidate the old confirmation.")
        store.panel = nil
        store.review()
        store.confirm(personal:false)
        for _ in 0..<300 where store.busy { try await Task.sleep(nanoseconds:10_000_000) }
        XCTAssertFalse(store.busy)
        XCTAssertEqual(store.outcome?.moved.count,1)
        XCTAssertEqual(store.outcome?.failures.count,0)
        XCTAssertEqual(store.panel,.receipt)
        XCTAssertEqual(store.report?.items.count,2)
        XCTAssertTrue(store.plan.items.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath:important))
        XCTAssertTrue(store.selection.exclusions.contains(important))
    }

    @MainActor func testLoginConfirmationAndFailureWithStub() async throws {
        var enabled = false
        var calls: [Bool] = []
        let hooks = LoginHooks(status:{ enabled ? .enabled : .notRegistered },change:{ value in
            calls.append(value)
            if !value { throw POSIXError(.EPERM) }
            enabled = value
        })
        let store = Store(layout:layout,mover:trash,loginHooks:hooks)
        store.refresh()
        XCTAssertEqual(store.loginText,"Off")
        store.approval = true
        store.approval = nil
        XCTAssertTrue(calls.isEmpty)
        store.approval = true
        store.setLogin(true)
        XCTAssertEqual(store.loginText,"On")
        XCTAssertNil(store.approval)
        store.approval = false
        store.setLogin(false)
        XCTAssertEqual(calls,[true,false])
        XCTAssertNotNil(store.error)
        XCTAssertEqual(store.loginText,"On")
    }

    func testNewHardLinkAfterScanIsRejected() throws {
        let source = try file(layout.caches + "/Orbit/object")
        let plan = Plan(items:try scan.run().items)
        try fm.linkItem(atPath:source,toPath:base + "/additional-name")
        let result = try cleanup.perform(plan,confirmed:true,personalApproved:false)
        XCTAssertEqual(result.failures.count,1)
        XCTAssertTrue(trash.calls.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath:source))
    }

    @MainActor private func capture(_ name: String, _ store: Store) async throws {
        guard let path = ProcessInfo.processInfo.environment["LUMA_RENDER_DIR"] else { return }
        _ = NSApplication.shared
        let view = NSHostingView(rootView:RootView().environmentObject(store).frame(width:1080,height:700).environment(\.colorScheme,.dark))
        view.frame = NSRect(x:0,y:0,width:1080,height:700)
        let win = NSWindow(contentRect:view.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        win.contentView = view
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:650_000_000)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds))
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let data = try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
        try data.write(to:URL(fileURLWithPath:path).appendingPathComponent("native-" + name + ".png"))
    }
}

extension Flows {
    private func withDeep(compare: Bool = true) -> Policy {
        Policy(layout:layout,criteria:Criteria(folder:folder,megabytes:10,days:90,deep:true,compare:compare,minimumKB:0))
    }

    func testDeepInventoryAndProtectedRoots() throws {
        let roots = [
            (layout.machine + "/Library/Caches/Shared/data", Kind.machineCache),
            (layout.machine + "/Library/Logs/legacy/report", .machineLog),
            (layout.machine + "/private/var/log/app.log", .machineLog),
            (layout.machine + "/System/Library/Caches/Assets/asset", .machineCache),
            (layout.machine + "/Applications/Sample.app/Contents/Resources/zz.lproj/ui.strings", .languages),
            (layout.support + "/net.sample.absent/important", .support),
            (layout.developer + "/Archives/2024-01-02/First.xcarchive/symbol", .archives),
            (layout.backup + "/DEVICEA/content",.backups),
            (layout.derived + "/Active/Build/Intermediates.noindex/temp.o", .builds),
            (layout.xcache + "/Index/Part", .modules),
            (layout.preferences + "/net.sample.invalid.plist", .broken),
            (layout.agents + "/org.test.missing.plist", .damagedAgent)
        ]
        for (path,_) in roots { try file(path,age:1,size:900) }
        try file(layout.machine + "/Applications/Sample.app/Contents/Resources/Base.lproj/ui.strings")
        try file(layout.machine + "/Applications/Sample.app/Contents/Resources/en.lproj/ui.strings")
        try file(layout.machine + "/Applications/Sample.app/Contents/Resources/fr.lproj/ui.strings")
        let policy = withDeep()
        let report = try FolderScanner(policy:policy,appFound:{ _ in false }).run()
        XCTAssertTrue(report.issues.isEmpty,"\(report.issues)")
        for (path,kind) in roots {
            let row = try XCTUnwrap(report.items.first { $0.kind == kind && path.hasPrefix($0.path) },path)
            XCTAssertEqual(row.size,900)
            XCTAssertFalse(row.selectable)
            XCTAssertFalse(row.reason.isEmpty)
        }
        XCTAssertFalse(report.items.contains { $0.path.contains("Base.lproj") || $0.path.contains("en.lproj") })
        XCTAssertFalse(report.items.contains { $0.kind == .generated })
        var selection = Selection()
        report.items.forEach { selection.toggle($0) }
        XCTAssertTrue(selection.plan(report.items).items.isEmpty)
        let bad = Plan(items:report.items)
        let outcome = try Cleanup(policy:policy,trash:trash).perform(bad,confirmed:true,personalApproved:true)
        XCTAssertEqual(outcome.failures.count,bad.items.count)
        XCTAssertTrue(trash.calls.isEmpty)
        XCTAssertTrue(report.space.nodes[layout.backup + "/DEVICEA"]?.size == 900)
    }

    func testCompilerProtectionOnFreshWorkAndDuringBuild() throws {
        let p = withDeep()
        let root = layout.derived + "/Example"
        let build = root + "/Build/Intermediates.noindex"
        let cache = try file(build + "/file.o", age:60)
        try file(build + "/source.swift",age:60)
        for directory in [root,root + "/Build",build] {
            try fm.setAttributes([.modificationDate:Date().addingTimeInterval(-60*86400)],ofItemAtPath:directory)
        }
        var inventory = Inventory(policy:p,device:try SafeFS.homeDevice(layout),appFound:{ _ in false },cancelled:{false},progress:{_ in})
        inventory.busy = { false }
        var report = Report()
        let found = try inventory.collect(report:&report)
        let eligible = found.filter { $0.kind == .generated }
        XCTAssertEqual(eligible.map(\.path),[cache])
        XCTAssertFalse(eligible[0].kind.routine)
        inventory.busy = { true }
        var busyReport = Report()
        XCTAssertFalse(try inventory.collect(report:&busyReport).contains { $0.kind == .generated })
        try file(build + "/latest.o",age:0)
        let outcome = try Cleanup(policy:p,trash:trash).perform(Plan(items:eligible),confirmed:true,personalApproved:false)
        XCTAssertEqual(outcome.failures.count,1)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testExactCopiesProtectKeeperAndHandleChangedReference() throws {
        let p = withDeep()
        let a = try file(folder+"/original.dat",age:120,size:280000)
        let b = try file(folder+"/other.dat",age:7,size:280000)
        let c = try file(folder+"/unrelated.dat",age:7,size:280000)
        try Data(repeating:88,count:280000).write(to:URL(fileURLWithPath:c))
        let report = try FolderScanner(policy:p).run()
        XCTAssertEqual(report.clusters.count,1)
        XCTAssertEqual(report.clusters.first?.paths,[a,b])
        XCTAssertEqual(report.items.count,2)
        XCTAssertEqual(Set(report.items.map(\.path)).count,2)
        let keep = try XCTUnwrap(report.items.first { $0.path == a })
        XCTAssertFalse(keep.selectable)
        XCTAssertEqual(keep.primary,.old)
        let move = try XCTUnwrap(report.items.first { $0.path == b })
        XCTAssertEqual(move.kind,.duplicate)
        let plan = Plan(items:[move])
        XCTAssertThrowsError(try Cleanup(policy:p,trash:trash).perform(plan,confirmed:true,personalApproved:false))
        try fm.removeItem(atPath:a)
        let outcome = try Cleanup(policy:p,trash:trash).perform(plan,confirmed:true,personalApproved:true)
        XCTAssertEqual(outcome.failures.count,1)
        XCTAssertTrue(fm.fileExists(atPath:b))
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testTrashingOnlyAnExtraCopyInFixtures() throws {
        let p = withDeep()
        let anchor = try file(folder+"/A",age:7,size:1048577)
        let other = try file(folder+"/B",age:2,size:1048577)
        let report = try FolderScanner(policy:p).run()
        var selection = Selection()
        for row in report.items { selection.toggle(row) }
        XCTAssertEqual(selection.selected,[other])
        let outcome = try Cleanup(policy:p,trash:trash).perform(selection.plan(report.items),confirmed:true,personalApproved:true)
        XCTAssertEqual(outcome.moved.map(\.path),[other])
        XCTAssertTrue(fm.fileExists(atPath:anchor))
        XCTAssertFalse(fm.fileExists(atPath:other))
    }

    func testMarkedProjectAndLaterProjectCreation() throws {
        let p = withDeep()
        let real = try file(folder + "/Unmarked/Service.swift",age:100)
        try file(folder + "/Git/.git/HEAD")
        try file(folder + "/Git/Important.swift",age:100)
        try file(folder + "/App/Test.xcodeproj/project.pbxproj")
        try file(folder + "/App/Important.swift",age:100)
        try file(folder + "/Website/package.json")
        try file(folder + "/Website/file",age:100)
        let report = try FolderScanner(policy:p).run()
        XCTAssertEqual(report.items.map(\.path),[real])
        try file(folder + "/Unmarked/.git/HEAD")
        let outcome = try Cleanup(policy:p,trash:trash).perform(Plan(items:report.items),confirmed:true,personalApproved:true)
        XCTAssertEqual(outcome.failures.count,1)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    private func photo(_ name:String, value:CGFloat, alternate:Bool = false) throws {
        let cg = try XCTUnwrap(CGContext(data:nil,width:400,height:300,bitsPerComponent:8,bytesPerRow:1600,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.setFillColor(red:value,green:0.3,blue:0.15,alpha:1)
        cg.fill(CGRect(x:0,y:0,width:400,height:300))
        cg.setFillColor(red:0.2,green:0.7,blue:0.9,alpha:1)
        cg.fillEllipse(in:CGRect(x:alternate ? 7 : 98,y:36,width:alternate ? 34 : 190,height:210))
        let image = try XCTUnwrap(cg.makeImage())
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]))
        try data.write(to:URL(fileURLWithPath:folder + "/" + name + ".png"))
    }

    @MainActor func testImageSimilarityPreviewsMapAndOptOut() async throws {
        try photo("Lake",value:0.8)
        try photo("Lake Two",value:0.83)
        try photo("Other",value:0.1,alternate:true)
        try file(folder + "/Novel/Book.rtf",age:4,size:12345)
        try file(folder + "/Copy/Book.rtf",age:8,size:12345)
        try file(layout.logs + "/App/log.log",age:45,size:2000)
        try file(layout.caches + "/App/preview.bin",age:15,size:5000)
        try file(layout.machine + "/Library/Caches/App/preview.bin",age:15,size:4500)
        let p = withDeep()
        let report = try FolderScanner(policy:p).run()
        let similar = try XCTUnwrap(report.clusters.first { $0.kind == .similar })
        XCTAssertEqual(Set(similar.paths),[folder+"/Lake.png",folder+"/Lake Two.png"])
        XCTAssertEqual(report.items.filter { $0.kind == .similar && $0.selectable }.count,1)
        XCTAssertEqual(report.clusters.filter { $0.kind == .duplicate }.count,1)
        let files = report.items.filter { $0.kind == .similar }
        let first = try XCTUnwrap(files.first)
        XCTAssertLessThanOrEqual(try CheckedRead.preview(first,pixels:64).width,64)
        let pool = ThumbnailPool()
        let preview = await pool.load(first, pixels: 64)
        let original = try XCTUnwrap(preview)
        await pool.clear()
        let reloaded = await pool.load(first, pixels: 64)
        let regenerated = try XCTUnwrap(reloaded)
        XCTAssertFalse(original === regenerated)
        XCTAssertEqual(original.width, regenerated.width)
        XCTAssertEqual(original.height, regenerated.height)
        let optedOut = try FolderScanner(policy:withDeep(compare:false)).run()
        XCTAssertTrue(optedOut.clusters.isEmpty)
        XCTAssertTrue(optedOut.items.allSatisfy{!$0.kind.personal})
        let store = Store(layout:layout,mover:trash)
        store.report = report
        store.lastScan = p.criteria
        store.criteria = p.criteria
        store.disk = Disk(total:500_000_000_000,free:80_000_000_000)
        store.navigate(.space)
        try await capture("space",store)
        store.navigate(.files)
        store.filter = .similar
        try await capture("similar",store)
        store.filter = .duplicate
        try await capture("copies",store)
        store.reset()
        store.navigate(.cleanup)
        try await capture("intro",store)
    }

    func testMapRollupsOrderingAndPacking() throws {
        var space = SpaceIndex()
        for i in 1...14 { space.add("/home/F\(i)/file",size:Int64(i),root:"/home") }
        XCTAssertEqual(space.total,105)
        XCTAssertEqual(space.list("").first?.size,105)
        let nodes = space.list("/home")
        XCTAssertEqual(nodes.count,14)
        XCTAssertEqual(nodes.first?.name,"F14")
        let circles = PackedBubble.arrange(nodes,in:CGSize(width:520,height:330))
        for i in 0..<circles.count {
            for j in 0..<i {
                XCTAssertGreaterThanOrEqual(hypot(circles[i].point.x-circles[j].point.x,circles[i].point.y-circles[j].point.y),circles[i].radius+circles[j].radius)
            }
        }
        space.remove("/home/F14/file")
        XCTAssertEqual(space.total,91)
        XCTAssertNil(space.nodes["/home/F14"])
    }
}

extension Flows {
    func testWideMapDoesNotAuthorizeOtherFiles() throws {
        let file1 = try file(base + "/Personal/project/notes.pdf",age:360,size:4567)
        let file2 = try file(layout.machine + "/opt/SystemData/thing.dat",age:360,size:12348)
        let copy = try file(layout.caches + "/net.test/cache",age:10,size:140)
        var options = criteria
        options.deep = true
        options.wideMap = true
        let p = Policy(layout:layout,criteria:options)
        let report = try FolderScanner(policy:p).run()
        XCTAssertEqual(report.items.map(\.path),[copy])
        let measured = try XCTUnwrap(report.space.storage)
        XCTAssertEqual(measured.find(file1)?.logical,4567)
        XCTAssertEqual(measured.find(file2)?.logical,12348)
        XCTAssertEqual(measured.find(file1)?.directory,false)
        XCTAssertEqual(measured.find(file2)?.path,layout.machine + "/opt/SystemData/thing.dat")
        XCTAssertEqual(measured.find(copy)?.logical,140)
        let refreshed = report.afterMoving(report.items,policy:p)
        XCTAssertTrue(refreshed.space.needsRemap)
        XCTAssertNil(refreshed.space.storage)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    func testPreferenceAndLocalizationChecks() throws {
        let p = withDeep()
        let path = layout.preferences + "/com.luma.present.plist"
        let data = try PropertyListSerialization.data(fromPropertyList:["key":"demo"],format:.binary,options:0)
        try data.write(to:URL(fileURLWithPath:path))
        let agent = layout.agents + "/com.luma.job.plist"
        try PropertyListSerialization.data(fromPropertyList:["Label":"com.luma.job","Program":"/Applications/Gone.app/Contents/MacOS/Gone"],format:.xml,options:0)
            .write(to:URL(fileURLWithPath:agent))
        try file(layout.machine + "/Applications/Tool.app/Contents/Resources/fr.lproj/a")
        try file(layout.machine + "/Applications/Tool.app/Contents/Resources/it.lproj/a")
        var report = Report()
        var inventory = Inventory(policy:p,device:try SafeFS.homeDevice(layout),appFound:{ _ in false },cancelled:{false},progress:{_ in})
        inventory.preferred = ["fr-CA","en-US"]
        let found = try inventory.collect(report:&report)
        XCTAssertEqual(found.filter { $0.kind == .languages }.map(\.name),["it.lproj"])
        let complete = try FolderScanner(policy:p,appFound:{_ in true}).run()
        XCTAssertFalse(complete.items.contains { $0.path == path })
        XCTAssertEqual(complete.items.first { $0.path == agent }?.kind,.damagedAgent)
    }
}

// Regression coverage for the Space Lens home picker. Use a nested account so
// both an unrelated sibling and a link pointing outside the account are local fixtures.
extension Flows {
    private func mapFixture() throws -> HomeLayout {
        let home = base + "/SampleHome"
        try file(home + "/Downloads/A.zip",size:1100)
        try file(home + "/Downloads/B.zip",size:1100)
        let doc = try file(home + "/Documents/Important.pdf",size:300)
        try fm.linkItem(atPath:doc,toPath:home + "/Documents/Hardlink.pdf")
        try file(home + "/Library/Caches/Kit/old.cache",age:365,size:440)
        try file(home + "/Projects/Sample/Data",size:95)
        try file(home + "/Projects/Sample/.git/config")
        try file(home + "/.hidden/key")
        try file(home + "/Library/CloudStorage/online")
        try file(home + "/Library/Messages/sensitive")
        try file(home + "/OneDrive - Company/remote")
        try file(base + "/Outside/secret")
        try fm.createSymbolicLink(atPath:home + "/Link",withDestinationPath:base + "/Outside")
        return HomeLayout(home:home)
    }

    @MainActor private func settleMap(_ store: Store) async throws {
        for _ in 0..<400 {
            if !store.busy { return }
            try await Task.sleep(for:.milliseconds(10))
        }
        XCTFail("Timed out waiting for Space Lens")
        store.stop()
    }

    func testSpaceLensHomeCountsUniqueBytesWithoutCleanup() throws {
        let account = try mapFixture()
        let home = account.home
        let before = try fm.subpathsOfDirectory(atPath:home).sorted()
        let map = try Inventory.folderMap(home,layout:account)
        XCTAssertEqual(map.space.total,3635)
        let storage = try XCTUnwrap(map.space.storage)
        XCTAssertEqual(storage.root.files,10)
        let node = try XCTUnwrap(storage.find(home))
        XCTAssertEqual(node.size,try allocatedBytes(home))
        XCTAssertEqual(Set(storage.list(node).map(\.name)),Set(["Downloads","Library","Documents","Projects",".hidden","Link","OneDrive - Company"]))
        XCTAssertEqual(storage.find(home+"/Projects/Sample")?.logical,215)
        XCTAssertEqual(storage.find(home+"/.hidden/key")?.logical,120)
        XCTAssertEqual(storage.find(home+"/Library/Messages/sensitive")?.logical,120)
        XCTAssertEqual(storage.find(home+"/Library/CloudStorage/online")?.logical,120)
        XCTAssertEqual(storage.find(home+"/Link")?.flags.contains(.link),true)
        XCTAssertNil(storage.find(home+"/Link/secret"))
        XCTAssertTrue(map.items.isEmpty)
        XCTAssertTrue(map.clusters.isEmpty)
        XCTAssertEqual(map.problemCount,0)
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath:home).sorted(),before)
        XCTAssertEqual(try Data(contentsOf:URL(fileURLWithPath:account.caches+"/Kit/old.cache")),Data(repeating:42,count:440))
        let sub = try Inventory.folderMap(home+"/Downloads",layout:account)
        XCTAssertEqual(sub.space.total,2200)
        let scoped = try XCTUnwrap(sub.space.storage)
        XCTAssertEqual(scoped.root.range.count,1)
        XCTAssertEqual(scoped.find(home+"/Downloads")?.range.count,2)
        XCTAssertNil(scoped.find(home+"/Documents"))
        XCTAssertTrue(sub.items.isEmpty)
    }

    func testSpaceLensRootExceptionNeverExtendsCleanup() throws {
        let account = try mapFixture()
        let home = account.home
        let policy = Policy(layout:account,criteria:Criteria(folder:home))
        XCTAssertFalse(policy.validFolder(home))
        let device = try SafeFS.checkMapFolder(home,policy:policy)
        XCTAssertThrowsError(try SafeFS.checkFolder(home,policy:policy,device:device))
        for suffix in ["/.hidden","/Library","/Projects/Sample","/OneDrive - Company"] {
            let path = home + suffix
            let map = try Inventory.folderMap(path,layout:account)
            XCTAssertTrue(map.items.isEmpty)
            XCTAssertGreaterThan(map.space.total,0)
            XCTAssertThrowsError(try SafeFS.checkFolder(path,policy:policy,device:device))
        }
        let blocked = ["/../Outside","/Link","/Link/secret","/Downloads/A.zip","/./Library","//Library","/Downloads/..","/Library\0"]
        let paths: [String] = [base + "/Outside"] + blocked.map { home + $0 }
        for path in paths {
            XCTAssertThrowsError(try Inventory.folderMap(path,layout:account),path)
        }
        var cancel = false
        XCTAssertThrowsError(try Inventory.folderMap(home,layout:account,cancelled:{cancel},progress:{ _ in cancel = true })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    @MainActor func testSpaceLensHomeSelectionBeforeAnyCleanupScan() async throws {
        let account = try mapFixture()
        let store = Store(layout:account,mover:trash,loginHooks:LoginHooks(status:{.notRegistered},change:{_ in XCTFail()}))
        store.navigate(.space)
        try await capture("picker",store)
        store.selectFolder(account.home)
        try await settleMap(store)
        XCTAssertNil(store.error)
        XCTAssertEqual(store.mapRoot,account.home)
        XCTAssertNil(store.criteria.folder)
        XCTAssertNil(store.lensCatalog)
        XCTAssertFalse(store.compact)
        try await capture("selected-home",store)
        store.scan()
        try await settleMap(store)
        XCTAssertNil(store.error)
        XCTAssertTrue(store.compact)
        XCTAssertEqual(store.lensCatalog?.report.space.storage?.find(account.home)?.range.count,7)
        XCTAssertEqual(store.lensCatalog?.report.space.total,3635)
        XCTAssertTrue(store.issueReport?.items.isEmpty == true)
        XCTAssertNil(store.report)
        XCTAssertNil(store.lastScan)
        XCTAssertEqual(store.junk,Summary())
        try await capture("mapped-home",store)
        store.navigate(.home)
        XCTAssertFalse(store.compact)
        XCTAssertFalse(store.mappingFolder)
        store.navigate(.space)
        XCTAssertTrue(store.mappingFolder)
        store.closeFolderMap()
        XCTAssertNil(store.lensCatalog)
        XCTAssertNil(store.mapRoot)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    @MainActor func testSpaceLensPreservesReviewAndSupportsRescanCancellation() async throws {
        let account = try mapFixture()
        let store = Store(layout:account,mover:trash,loginHooks:LoginHooks(status:{.notRegistered},change:{_ in XCTFail()}))
        let options = Criteria(folder:account.home+"/Downloads",deep:false,compare:true,minimumKB:0)
        store.criteria = options
        store.scan()
        try await settleMap(store)
        let original = try XCTUnwrap(store.catalog)
        let cache = try XCTUnwrap(original.entry(account.caches+"/Kit/old.cache"))
        store.selection.toggle(cache)
        let priorPlan = store.plan
        XCTAssertEqual(priorPlan.items.count,1)
        store.navigate(.space)
        store.selectFolder(account.home)
        try await settleMap(store)
        XCTAssertFalse(store.compact)
        store.scan()
        try await settleMap(store)
        let mapped = try XCTUnwrap(store.lensCatalog)
        XCTAssertNotEqual(mapped.id,original.id)
        XCTAssertTrue(mapped.report.items.isEmpty)
        XCTAssertEqual(store.criteria,options)
        XCTAssertEqual(store.lastScan,options)
        XCTAssertEqual(store.catalog?.id,original.id)
        XCTAssertEqual(store.junk.size,440)
        XCTAssertEqual(store.plan.items,priorPlan.items)
        store.review()
        XCTAssertNil(store.panel)
        store.scan()
        store.stop()
        XCTAssertFalse(store.busy)
        try await Task.sleep(for:.milliseconds(50))
        try await settleMap(store)
        XCTAssertNil(store.error)
        XCTAssertEqual(store.lensCatalog?.id,mapped.id)
        store.closeFolderMap()
        XCTAssertEqual(store.lensCatalog?.id,original.id)
        store.navigate(.files)
        store.selectFolder(account.home)
        XCTAssertTrue(store.error?.contains("Space Lens") == true)
        XCTAssertEqual(store.criteria,options)
        XCTAssertEqual(store.plan.items,priorPlan.items)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    @MainActor func testSpaceLensUnreadableChildKeepsAccessibleTotals() async throws {
        let account = try mapFixture()
        let restricted = account.home + "/Restricted"
        try file(restricted + "/unavailable")
        // Only the owner of this temporary fixture changes its permissions.
        try fm.setAttributes([.posixPermissions:0],ofItemAtPath:restricted)
        defer { try? fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:restricted) }
        let store = Store(layout:account,mover:trash,loginHooks:LoginHooks(status:{.notRegistered},change:{_ in XCTFail()}))
        store.navigate(.space)
        store.selectFolder(account.home)
        try await settleMap(store)
        store.scan()
        try await settleMap(store)
        XCTAssertNil(store.error)
        XCTAssertEqual(store.issueReport?.space.total,3635)
        XCTAssertEqual(store.issueReport?.problemCount,1)
        XCTAssertEqual(store.issueReport?.issues.first?.path,restricted)
        XCTAssertEqual(store.issueReport?.space.storage?.find(restricted)?.flags.contains(.unavailable),true)
        XCTAssertEqual(store.issueReport?.space.storage?.find(account.home)?.flags.contains(.partial),true)
        try await capture("partial-map",store)
        XCTAssertNil(store.report)
        XCTAssertTrue(trash.calls.isEmpty)
    }

    @MainActor func testSpaceLensRechecksSelectedFolderAtScanTime() async throws {
        let account = try mapFixture()
        let store = Store(layout:account,mover:trash,loginHooks:LoginHooks(status:{.notRegistered},change:{_ in XCTFail()}))
        store.navigate(.space)
        let selected = account.home + "/Downloads"
        store.selectFolder(selected)
        try await settleMap(store)
        XCTAssertEqual(store.mapRoot,selected)
        try fm.moveItem(atPath:selected,toPath:account.home+"/Saved")
        try fm.createSymbolicLink(atPath:selected,withDestinationPath:base+"/Outside")
        store.scan()
        try await settleMap(store)
        XCTAssertNotNil(store.error)
        XCTAssertNil(store.lensCatalog)
        XCTAssertNil(store.report)
        XCTAssertTrue(trash.calls.isEmpty)
    }
}

extension StorageMap {
    func list(_ parent: SpaceNode) -> [SpaceNode] {
        (0..<parent.range.count).compactMap { child($0,of:parent) }
    }
    func find(_ path: String) -> SpaceNode? {
        var here = root
        while let next = list(here).first(where:{ path == $0.path || path.hasPrefix($0.path+"/") }) {
            if next.path == path { return next }
            here = next
        }
        return nil
    }
}

extension Flows {
    // Independent count of allocated blocks on a small fixture. The system
    // utility handles links and directories itself and never follows symlinks.
    private func allocatedBytes(_ path: String) throws -> Int64 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath:"/usr/bin/du")
        task.arguments = ["-P","-x","-s","-k",path]
        let pipe = Pipe()
        task.standardOutput = pipe
        try task.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus,0)
        let value = String(decoding:output,as:UTF8.self).split(separator:"\t").first
        return try XCTUnwrap(value.flatMap { Int64($0) }) * 1024
    }

    func testSpaceLensDiskBlocksSparseAndHiddenPackagesMatchDu() throws {
        let account = try mapFixture()
        let home = account.home
        let library = home + "/Library"
        var values = URLResourceValues()
        values.isHidden = true
        var url = URL(fileURLWithPath:library,isDirectory:true)
        try url.setResourceValues(values)
        let package = home + "/Test.app/Contents/Resources/file"
        try file(package,size:9001)
        try file(home+"/.cache/empty",size:0)
        let nested = home + "/Deep" + String(repeating:"/d",count:75)
        try file(nested+"/file",size:12345)
        let sparse = try file(home + "/Documents/Sparse",size:1)
        let handle = try FileHandle(forWritingTo:URL(fileURLWithPath:sparse))
        try handle.truncate(atOffset:1_000_000_000)
        try handle.close()
        let result = try Inventory.folderMap(home,layout:account)
        let map = try XCTUnwrap(result.space.storage)
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.problemCount,0)
        XCTAssertEqual(map.root.size,try allocatedBytes(home))
        XCTAssertEqual(map.find(library)?.size,try allocatedBytes(library))
        XCTAssertEqual(map.find(library)?.flags.contains(.hidden),true)
        XCTAssertEqual(map.find(sparse)?.logical,1_000_000_000)
        XCTAssertLessThan(try XCTUnwrap(map.find(sparse)?.size),1_000_000_000)
        XCTAssertEqual(map.find(nested+"/file")?.logical,12345)
        XCTAssertEqual(map.find(package)?.logical,9001)
        XCTAssertEqual(map.find(home+"/.cache/empty")?.size,0)
        XCTAssertEqual(map.root.logical,1_000_024_981)
        let folder = try XCTUnwrap(map.find(home+"/Documents"))
        let children = map.list(folder)
        XCTAssertEqual(children.filter { $0.flags.contains(.countedElsewhere) }.count,1)
        XCTAssertEqual(children.reduce(Int64(0)) { $0 + $1.size },folder.size)
    }

    func testSpaceLensPagesIncludeSmallAndZeroFiles() throws {
        let root = folder
        for i in 0..<250 { try file(root + "/tiny-\(i)",size:i) }
        let result = try Inventory.folderMap(root,layout:layout)
        let storage = try XCTUnwrap(result.space.storage)
        let parent = try XCTUnwrap(storage.find(root))
        let rows = LensRows(Catalog(result,layout:layout),parent:parent)
        XCTAssertEqual(rows.count,250)
        XCTAssertEqual(try rows.matching("tiny-249").count,1)
        XCTAssertNil(rows.node(-1))
        XCTAssertNil(rows.node(250))
        let nodes = (0..<rows.count).compactMap { rows.node($0) }
        XCTAssertEqual(nodes.map(\.size),nodes.map(\.size).sorted(by:>))
        XCTAssertEqual(nodes.last?.size,0)
        XCTAssertEqual(PackedBubble.arrange([try XCTUnwrap(nodes.last)],in:CGSize(width:250,height:200)).count,1)
        XCTAssertEqual(storage.root.size,try allocatedBytes(root))
    }

    @MainActor func testSpaceLensAllowsOnlySelectedDirectoryAndCancelsValidation() async throws {
        let account = try mapFixture()
        let parent = account.home + "/RestrictedParent"
        let leaf = parent + "/Granted"
        try file(leaf + "/content",size:94)
        try fm.createSymbolicLink(atPath:account.home+"/Redirect",withDestinationPath:parent)
        XCTAssertThrowsError(try Inventory.folderMap(account.home+"/Redirect/Granted",layout:account))
        // Execute-only traversal is sufficient. No directory listing grant on the parent.
        try fm.setAttributes([.posixPermissions:0o100],ofItemAtPath:parent)
        defer { try? fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:parent) }
        let result = try Inventory.folderMap(leaf,layout:account)
        XCTAssertEqual(result.space.total,94)
        XCTAssertTrue(result.items.isEmpty)
        let store = Store(layout:account,mover:trash,loginHooks:LoginHooks(status:{.notRegistered},change:{_ in XCTFail()}))
        store.navigate(.space)
        store.selectFolder(leaf)
        store.stop()
        XCTAssertFalse(store.busy)
        try await Task.sleep(for:.milliseconds(30))
        XCTAssertNil(store.mapRoot)
        XCTAssertNil(store.error)
    }

    @MainActor func testSpaceLensDefaultScanIsReadOnlyAndIncludesLibrary() async throws {
        let account = try mapFixture()
        let store = Store(layout:account,mover:trash,loginHooks:LoginHooks(status:{.notRegistered},change:{_ in XCTFail()}))
        store.navigate(.space)
        store.scan()
        try await settleMap(store)
        XCTAssertEqual(store.mapRoot,account.home)
        XCTAssertNil(store.report)
        XCTAssertTrue(store.mappingFolder)
        XCTAssertTrue(store.plan.items.isEmpty)
        XCTAssertEqual(store.lensCatalog?.report.space.storage?.root.size,try allocatedBytes(account.home))
        XCTAssertTrue(trash.calls.isEmpty)
    }
}
