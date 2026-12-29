import SwiftUI
import AppKit

@MainActor
final class PerformanceMonitor: ObservableObject {
    @Published var history = PerformanceHistory()
    private(set) var icons = [ProcessKey: NSImage]()

    // Owned by the view's task, with at most one sample in flight. No daemon,
    // global timer, or periodic invalidation of the storage results.
    func observe(every interval: SampleInterval) async {
        while !Task.isCancelled {
            let apps = NSWorkspace.shared.runningApplications
            let targets = apps.compactMap(AppTarget.init)
            let sample = await Task.detached(priority: .utility) {
                PerformanceReader.sample(targets)
            }.value
            guard !Task.isCancelled else { return }
            let ids = Dictionary(uniqueKeysWithValues: sample.apps.map { ($0.id.pid, $0.id) })
            var next = [ProcessKey: NSImage]()
            for app in apps where !app.isTerminated {
                guard let id = ids[app.processIdentifier] else { continue }
                next[id] = icons[id] ?? app.icon
            }
            icons = next
            history.add(sample)
            do { try await Task.sleep(for: .seconds(interval.rawValue)) } catch { return }
        }
    }

    func clear() {
        icons.removeAll()
        history = PerformanceHistory()
    }
}

private func memoryLabel(_ value: Int64?) -> String {
    guard let value else { return "—" }
    return ByteCountFormatter.string(fromByteCount: value, countStyle: .memory)
}

private func changeLabel(_ value: Int64) -> String {
    if value == 0 { return "0 MB" }
    return (value > 0 ? "+" : "−") + memoryLabel(abs(value))
}

struct PerformanceView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var monitor: PerformanceMonitor
    @State private var search = ""
    private var order: UsageOrder { store.usageOrder }
    @State private var paused = false
    @State private var pending: ReviewedApp?
    @State private var notice: String?
    @FocusState private var searching: Bool
    private var history: PerformanceHistory { monitor.history }
    private var live: Bool { !paused && scenePhase != .background && pending == nil && store.panel == nil }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Button { store.navigate(.home) } label: { Image(systemName: "chevron.left").frame(width: 22, height: 26) }
                    .help("Back to Smart Care")
                Text("Performance").font(.system(size: 21, weight: .semibold))
                Spacer()
                Button { paused.toggle() } label: {
                    Label(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
                }.disabled(history.current == nil)
                Divider().frame(height: 16)
                if store.catalog != nil || store.folderCatalog != nil {
                    Button { store.startOver = true } label: {
                        Label("Clear scan data…", systemImage: "memorychip")
                    }.help("Release LumaSweep’s stored scan results, folder map and previews")
                    Divider().frame(height: 16)
                }
                Button { store.navigate(.login, loginItems: true) } label: {
                    Label("Login Items", systemImage: "person.crop.circle")
                }
                Button { openActivityMonitor() } label: {
                    Label("Activity Monitor", systemImage: "arrow.up.right.square")
                }
            }.buttonStyle(.plain)
            if let sample = history.current {
                PressureSummary(sample: sample, history: history)
                apps(sample)
            } else {
                Spacer()
                ProgressView("Reading memory and CPU…")
                Spacer()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 26).padding(.vertical, 22)
        .frame(maxWidth: 1120, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .task(id: live) {
            guard store.layout == .current, live else { return }
            await monitor.observe(every: store.sampleInterval)
        }
        .onDisappear { monitor.clear() }
        .alert("Quit \(pending?.reading.name ?? "this app")?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { reviewed in
            Button("Cancel", role: .cancel) {}
            Button("Request Quit", role: .destructive) {
                let name = reviewed.reading.name
                notice = reviewed.requestQuit()
                    ? "Quit requested for \(name). Check the app for a save prompt."
                    : "\(name) changed or declined the request. No further action was taken."
                paused = false
            }
        } message: { reviewed in
            Text("Save your work first. This asks \(reviewed.reading.name) to close all its windows normally. Background tasks may stop. The app can decline.")
        }
    }

    private func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else {
            store.error = "Activity Monitor could not be found."
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            if let error { Task { @MainActor in store.error = error.localizedDescription } }
        }
    }

    private func apps(_ sample: PerformanceSample) -> some View {
        let rows = history.sorted(order, search: search)
        let peak = history.rows.map(\.app.footprint).max() ?? 0
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("Running apps").font(.system(size: 16, weight: .semibold))
                if let baseline = history.baseline {
                    Text("Since \(baseline.time.formatted(date: .omitted, time: .standard))")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                Button("Set baseline") { monitor.history.setBaseline() }
                    .help("Compare each app’s memory and swap use with this reading")
                Spacer()
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find an app", text: $search).textFieldStyle(.plain).focused($searching)
                        .onExitCommand { search = ""; searching = false }
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).help("Clear search")
                    }
                }.padding(.horizontal, 10).frame(width: 200, height: 30)
                    .background(Color.black.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                Button("") { searching = true }.keyboardShortcut("f").hidden().frame(width: 0, height: 0)
            }.padding(.vertical, 12).padding(.horizontal, 18)
            HStack(spacing: 16) {
                Text("App").frame(maxWidth: .infinity, alignment: .leading)
                sortButton(.memory, width: 162)
                sortButton(.growth, width: 102).help("Footprint change since the baseline. A dash means no matching sample.")
                sortButton(.cpu, width: 72).help("App CPU use can exceed 100% across multiple cores.")
                Text("Actions").frame(width: 146)
            }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 21).frame(height: 32).background(Color.black.opacity(0.035))
            if rows.isEmpty {
                Text(history.rows.isEmpty ? "No app readings available. Check Activity Monitor for all processes." : "No matching apps.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            appRow(row, peak: peak)
                            Divider()
                        }
                    }.padding(.horizontal, 21)
                }.id(order)
            }
            Divider()
            HStack(spacing: 8) {
                if let notice {
                    Text(notice).lineLimit(2)
                    Spacer()
                    Button { self.notice = nil } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).help("Dismiss")
                } else {
                    Image(systemName: "info.circle")
                    Text("Estimates include readable in-bundle helpers. 100% CPU = one core.")
                    Spacer()
                    if sample.unreadable > 0 { Text("\(sample.unreadable) unavailable") }
                    Text(paused ? "Paused" : "Every \(store.sampleInterval.rawValue)s").fontWeight(.medium)
                }
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 18).frame(height: 36)
        }.foregroundStyle(Color.ink).tint(.berry).environment(\.colorScheme, .light)
            .background(Color(hex: 0xFCFBFF), in: RoundedRectangle(cornerRadius: 18))
            .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func sortButton(_ value: UsageOrder, width: CGFloat) -> some View {
        Button { store.usageOrder = value } label: {
            HStack(spacing: 4) {
                if order == value { Image(systemName: "arrow.down").font(.caption.bold()) }
                Text(value.rawValue)
            }.foregroundStyle(order == value ? Color.berry : .secondary)
                .frame(width: width, alignment: .trailing).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Sort by \(value.rawValue)")
            .accessibilityAddTraits(order == value ? .isSelected : [])
    }

    private func appRow(_ row: UsageRow, peak: Int64) -> some View {
        let app = row.app
        return HStack(spacing: 16) {
            HStack(spacing: 10) {
                if let icon = monitor.icons[app.id] {
                    Image(nsImage: icon).resizable().frame(width: 30, height: 30)
                } else {
                    Image(systemName: "app.fill").foregroundStyle(Color.berry.opacity(0.65))
                        .font(.title2).frame(width: 30, height: 30)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).fontWeight(.medium).lineLimit(1).help("\(app.name) · PID \(app.id.pid)")
                    if app.cpuTicks.count > 1 {
                        Text(countLabel(app.cpuTicks.count - 1, "helper")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                GeometryReader { proxy in
                    Capsule().fill(Color.berry.opacity(0.1)).overlay(alignment: .leading) {
                        Capsule().fill(Color.berry.opacity(0.75))
                            .frame(width: proxy.size.width * CGFloat(app.footprint) / CGFloat(max(1, peak)))
                    }
                }.frame(height: 6).accessibilityHidden(true)
                Text(memoryLabel(app.footprint)).frame(width: 88, alignment: .trailing)
            }.frame(width: 162)
            Text(row.growth.map(changeLabel) ?? "—").foregroundStyle((row.growth ?? 0) < 0 ? Color(hex: 0x167059) : Color.ink)
                .frame(width: 102, alignment: .trailing)
            Text(row.cpu.map { String(format: "%.1f%%", $0) } ?? "—").frame(width: 72, alignment: .trailing)
            HStack(spacing: 12) {
                Button("Switch") {
                    guard let target = ReviewedApp(app), target.instance.activate(options: []) else {
                        notice = "Couldn’t switch to \(app.name). Refresh the list or use the Dock."
                        return
                    }
                }.accessibilityLabel("Switch to \(app.name)")
                Button("Quit…") {
                    guard app.canRequestQuit, let target = ReviewedApp(app) else {
                        notice = "This app is no longer available. No quit request was sent."
                        return
                    }
                    pending = target
                }.disabled(!app.canRequestQuit)
                    .help(app.canRequestQuit ? "Review before asking \(app.name) to quit" : "Protected or system app")
                    .accessibilityLabel("Review quitting \(app.name)")
            }.frame(width: 146)
        }.monospacedDigit().frame(height: 52)
    }
}

private struct PressureSummary: View {
    let sample: PerformanceSample
    let history: PerformanceHistory
    private var tint: Color {
        switch sample.pressure {
        case .normal: return Color(hex: 0x80F1CF)
        case .warning: return Color(hex: 0xFFCC78)
        case .critical: return Color(hex: 0xFF928E)
        case .unknown: return .white.opacity(0.75)
        }
    }

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 9) {
                Label("Memory pressure", systemImage: "memorychip").font(.headline)
                HStack(spacing: 10) {
                    Circle().fill(tint).frame(width: 12, height: 12).shadow(color: tint.opacity(0.55), radius: 6)
                    Text(sample.pressure.rawValue).font(.system(size: 26, weight: .semibold, design: .rounded))
                }.foregroundStyle(tint)
                Text(sample.pressure.advice(cpu: history.load.last)).font(.callout)
                    .lineSpacing(2).foregroundStyle(.white.opacity(0.84)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Divider().overlay(.white.opacity(0.16))
            VStack(spacing: 14) {
                metric("Installed RAM", sample.physical)
                metric("Compressed", sample.compressed)
                    .help("Physical RAM used by the macOS memory compressor")
                metric("Swap used", sample.swap)
                    .help("Disk space macOS uses for memory. Change since baseline: \(history.swapChange.map(changeLabel) ?? "—").")
            }.frame(width: 202)
            Divider().overlay(.white.opacity(0.16))
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Total CPU").font(.headline)
                    Spacer()
                    Text(history.load.last.map { String(format: "%.0f%%", $0) } ?? "—")
                        .font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                }
                CPUChart(samples: history.load)
                    .help("All cores combined, 0–100%. Shows the last 60 readings.")
                HStack {
                    Text("Recent activity")
                    Spacer()
                    Text(sample.time, style: .time)
                }.foregroundStyle(.white.opacity(0.7)).font(.caption)
            }.frame(width: 215)
        }.frame(height: 116).padding(.vertical, 18).padding(.horizontal, 24)
            .background(.linearGradient(colors: [Color(hex: 0x432333), Color(hex: 0x25182D)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.16)))
    }

    private func metric(_ title: String, _ amount: Int64?) -> some View {
        HStack {
            Text(title).foregroundStyle(.white.opacity(0.76))
            Spacer()
            Text(memoryLabel(amount)).monospacedDigit().fontWeight(.semibold)
        }.help(amount == nil ? "Reading unavailable" : title)
    }
}

private struct CPUChart: View {
    let samples: [Double]
    var body: some View {
        Canvas { context, size in
            for y in [0, size.height / 2, size.height] {
                var guide = Path()
                guide.move(to: CGPoint(x: 0, y: y))
                guide.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(guide, with: .color(.white.opacity(0.18)), style: .init(lineWidth: 1, dash: [3, 4]))
            }
            let step = size.width / 60
            for (index, sample) in samples.enumerated() {
                let x = size.width - CGFloat(samples.count - index) * step
                let height = size.height * sample / 100
                let bar = CGRect(x: x, y: size.height - height, width: step * 0.73, height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(Page.login.tint))
            }
        }.accessibilityHidden(true)
    }
}
