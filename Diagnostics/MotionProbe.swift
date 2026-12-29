// Compiled only by Scripts/probe.sh. Uses the production UI and scanner with
// a synthetic temporary home, a rejecting mover and unavailable login services.
import AppKit
import SwiftUI
import QuartzCore
import Darwin
import ServiceManagement

private struct NoMoves: TrashMoving {
    func move(_ url:URL) throws { throw SweepError("The motion test cannot move files.") }
}

@main
struct MotionProbeApp: App {
    @StateObject private var probe = Probe()
    var body: some Scene {
        Window("LumaSweep Motion Test",id:"probe") {
            ZStack {
                RootView().environmentObject(probe.store).allowsHitTesting(false)
                if !probe.message.isEmpty {
                    Text(probe.message).font(.system(size:15,weight:.medium,design:.monospaced))
                        .foregroundStyle(.white).padding(25).background(.black.opacity(0.92),in:RoundedRectangle(cornerRadius:15))
                        .textSelection(.enabled)
                }
            }
            .task { await probe.run() }
        }.windowStyle(.hiddenTitleBar).defaultSize(width:1040,height:670)
    }
}

@MainActor private final class Probe: NSObject,ObservableObject {
    private let root: URL = {
        guard let resolved = realpath(FileManager.default.temporaryDirectory.path,nil) else {
            preconditionFailure("Test temporary directory unavailable.")
        }
        defer { free(resolved) }
        return URL(fileURLWithPath:String(cString:resolved),isDirectory:true)
            .appendingPathComponent("LumaMotion-" + UUID().uuidString,isDirectory:true)
    }()
    lazy var store = Store(layout:HomeLayout(home:root.path),mover:NoMoves(),
                           loginHooks:LoginHooks(status:{ .notFound },change:{ _ in throw SweepError("Unavailable") }))
    @Published var message = "Preparing 40,000 temporary files…"
    private var last: Double = 0
    private var samples = [Double]()
    private var started = false
    @objc func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last != 0 { samples.append((now-last)*1000) }
        last = now
    }
    func finish(_ name:String) -> String {
        let values = samples.sorted()
        defer { samples.removeAll(keepingCapacity:true) }
        guard !values.isEmpty else { return name + " unavailable" }
        return String(format:"%@  n=%d  median %.1f ms  p95 %.1f ms  peak %.1f ms  >33ms %d",
                      name,values.count,values[values.count/2],values[values.count*95/100],values.last!,
                      values.filter { $0 > 33.34 }.count)
    }
    nonisolated static func seed(_ root:URL) throws {
        let home = HomeLayout(home:root.path)
        var time = [timeval(tv_sec:1_600_000_000,tv_usec:0),timeval(tv_sec:1_600_000_000,tv_usec:0)]
        for i in 0..<100 {
            let base = home.caches + "/Fixture-\(i)"
            try FileManager.default.createDirectory(atPath:base,withIntermediateDirectories:true)
            for j in 0..<400 {
                let fd = open(base + "/item-\(j).cache",O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW_ANY,0o600)
                guard fd >= 0 else { throw SafeFS.failure() }
                defer { close(fd) }
                guard write(fd,"demo",4) == 4, futimes(fd,&time) == 0 else { throw SafeFS.failure() }
            }
        }
    }
    func run() async {
        guard !started else { return }
        started = true
        let oneShot = ProcessInfo.processInfo.environment["LUMA_PROBE_ONCE"] == "1"
        if !oneShot { NSApp.activate(ignoringOtherApps:true) }
        let home = root
        var created = false
        do {
            try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false)
            created = true
            try await Task.detached { try Self.seed(home) }.value
            guard let view = NSApp.windows.first(where:{$0.isVisible && $0.contentView != nil})?.contentView else {
                throw SweepError("No test window.")
            }
            let link = view.displayLink(target:self,selector:#selector(tick(_:)))
            link.add(to:.main,forMode:.common)
            defer { link.invalidate() }
            message = ""
            try await Task.sleep(for:.milliseconds(500))
            var lines = [finish("Idle  ")]
            for phase in 1...3 {
                store.scan()
                while store.busy { try await Task.sleep(for:.milliseconds(25)) }
                guard store.junk.count == 40_000, store.junk.size == 160_000 else {
                    throw SweepError("Unexpected junk total. \(store.junk.count) / \(store.junk.size)")
                }
                try await Task.sleep(for:.milliseconds(260))
                lines.append(finish("Scan \(phase)"))
            }
            store.navigate(.cleanup)
            try await Task.sleep(for:.milliseconds(650))
            lines.append(finish("First "))
            for i in 0..<48 {
                if let item = store.report?.items[i % 6] { store.selection.toggle(item) }
                try await Task.sleep(for:.milliseconds(38))
            }
            lines.append(finish("Checks"))
            for page in [Page.space,.home,.cleanup,.login,.apps,.space,.home] {
                store.navigate(page)
                try await Task.sleep(for:.milliseconds(650))
                lines.append(finish(String(page.rawValue.prefix(6))))
            }
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            message = "Display-link callback intervals · 40,000 files\n" + lines.joined(separator:"\n")
                + "\nReduce Motion: \(reduced)   Animations: \(store.animations)   Finished"
        } catch { message = "Probe failed. " + error.localizedDescription }
        if created {
            do { try await Task.detached { try FileManager.default.removeItem(at:home) }.value }
            catch { message += "\nCould not remove test fixture. " + error.localizedDescription }
        }
        print(message)
        if oneShot {
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
}
