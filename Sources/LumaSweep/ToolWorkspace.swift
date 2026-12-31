import SwiftUI

enum MacTool: String, CaseIterable, Identifiable {
    case assistant = "Cleanup Assistant"
    case detective = "Space Detective"
    case downloads = "Downloads Organizer"
    case developer = "Developer Cleanup"
    case timeline = "Storage Timeline"
    case archive = "Smart Archive"
    case removal = "App Uninstaller"
    case recovery = "Cleanup History"
    case updates = "Software Updates"
    case health = "Mac Health"

    var id: Self { self }
    var title: String { rawValue }
    var short: String {
        switch self {
        case .assistant: return "Assistant"
        case .detective: return "Detective"
        case .downloads: return "Downloads"
        case .developer: return "Developer"
        case .timeline: return "Timeline"
        case .archive: return "Archive"
        case .removal: return "Uninstall"
        case .recovery: return "History"
        case .updates: return "Updates"
        case .health: return "Mac Health"
        }
    }
    var key: KeyEquivalent {
        switch self {
        case .assistant: return "m"
        case .detective: return "g"
        case .downloads: return "o"
        case .developer: return "d"
        case .timeline: return "t"
        case .archive: return "a"
        case .removal: return "u"
        case .recovery: return "y"
        case .updates: return "i"
        case .health: return "h"
        }
    }
    var symbol: String {
        switch self {
        case .assistant: return "wand.and.stars"
        case .detective: return "magnifyingglass.circle"
        case .downloads: return "arrow.down.circle"
        case .developer: return "chevron.left.forwardslash.chevron.right"
        case .timeline: return "chart.xyaxis.line"
        case .archive: return "externaldrive.fill"
        case .removal: return "trash.square"
        case .recovery: return "clock.arrow.circlepath"
        case .updates: return "arrow.down.app"
        case .health: return "heart.text.square.fill"
        }
    }
    var background: Page {
        switch self {
        case .assistant: return .home
        case .detective: return .space
        case .downloads: return .files
        case .developer: return .home
        case .timeline: return .space
        case .archive: return .files
        case .removal: return .apps
        case .recovery: return .home
        case .updates: return .home
        case .health: return .home
        }
    }
}

struct ToolWorkspace: View {
    @EnvironmentObject private var store: Store
    let tool: MacTool
    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Button { store.navigate(.home) } label: {
                    Image(systemName: "chevron.left").frame(width: 28, height: 30)
                }.help("Back to Smart Care").accessibilityLabel("Back to Smart Care")
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    ForEach(MacTool.allCases) { item in
                        let current = item == tool
                        Button { store.showTool(item) } label: {
                            HStack(spacing: 5) {
                                if current { Image(systemName: item.symbol) }
                                Text(item.short)
                            }
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1).padding(.horizontal, 6).frame(height: 34)
                                .background(.white.opacity(current ? 0.17 : 0), in: Capsule())
                                .foregroundStyle(.white.opacity(current ? 1 : 0.78))
                                .contentShape(Capsule())
                        }.accessibilityAddTraits(current ? .isSelected : [])
                            .accessibilityLabel(item.title).help(item.title)
                    }
                }.padding(4).background(.black.opacity(0.16), in: Capsule())
                Spacer(minLength: 0)
                Button { store.openSettings() } label: {
                    Image(systemName: "gearshape").frame(width: 28, height: 30)
                }.help("Settings").accessibilityLabel("Settings")
            }.buttonStyle(.plain).disabled(store.toolBusy)
            Group {
                switch tool {
                case .assistant: CleanupAssistantView()
                case .detective: SpaceDetectiveView()
                case .downloads: DownloadsOrganizerView(sample: store.galleryPreview)
                case .developer: DeveloperCleanupView(sample: store.galleryPreview)
                case .timeline: StorageTimelineView(timeline: store.timeline, sample: store.galleryPreview)
                case .removal: AppRemovalView(sample: store.galleryPreview)
                case .archive: SmartArchiveView(sample: store.galleryPreview)
                case .recovery: CleanupHistoryView(sample: store.galleryPreview)
                case .updates: SoftwareUpdatesView(center: store.updates, sample: store.galleryPreview)
                case .health: MacHealthView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 24).padding(.vertical, 20)
        .foregroundStyle(.white)
        .frame(maxWidth: 1160, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
    }
}

private struct MacHealthView: View {
    @EnvironmentObject private var store: Store
    @StateObject private var monitor = MacVitals()
    @Environment(\.scenePhase) private var phase
    private var history: PerformanceHistory { store.galleryPreview ? store.performance.history : monitor.history }
    private var disk: Disk? { store.galleryPreview ? store.disk : monitor.disk }
    private var battery: BatteryReading? {
        store.galleryPreview ? BatteryReading(level: 86, power: "Charging", health: "Good") : monitor.battery
    }
    private var suggestions: [HealthAdvice] {
        HealthAdvice.suggestions(disk: disk, history: history, battery: battery,
                                 thermal: monitor.thermal, estimate: store.junk.estimate)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Mac Health").font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("Live readings and next steps for this Mac.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Menu bar monitor", isOn: $store.menuBarEnabled).toggleStyle(.switch)
                }
                HStack(spacing: 10) {
                    tile("Storage", "internaldrive", disk.map { bytes($0.free) } ?? "—",
                         disk.map { "Free of " + bytes($0.total) } ?? "Unavailable", .cyan)
                    tile("CPU", "cpu", history.load.last.map { "\(Int($0.rounded()))%" } ?? "—",
                         "System usage", .orange)
                    tile("Memory", "memorychip", history.current?.pressure.rawValue ?? "—",
                         "Memory pressure", .mint)
                    tile("Battery", "battery.75percent", battery?.level.map { "\($0)%" } ?? "—",
                         [battery?.power, battery?.health].compactMap { $0 }.joined(separator: " · "), .pink)
                }
                Label(store.galleryPreview ? "↓ 5 MB/s   ↑ 240 KB/s" : monitor.traffic?.label ?? "Waiting for network readings",
                      systemImage: "network")
                    .monospacedDigit().foregroundStyle(.secondary)
                    .help("Current Wi-Fi and Ethernet throughput, excluding tunnels. No network requests are made.")
                Text("Suggested actions").font(.title3.bold())
                ForEach(suggestions, id: \.action) { item in
                    Button { follow(item.action) } label: {
                        HStack(spacing: 15) {
                            Image(systemName: item.symbol).font(.title2).frame(width: 34)
                                .foregroundStyle(item.important ? Color.orange : Color.mint)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title).font(.headline)
                                Text(item.detail).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.padding(16).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if let row = history.sorted(.memory, search: "").first {
                    Button { store.navigate(.login) } label: {
                        Label("Highest measured memory use · \(row.app.name) · \(bytes(row.app.footprint))",
                              systemImage: "arrow.up.right.circle")
                    }.foregroundStyle(Color.mint).buttonStyle(.plain)
                }
            }.padding(.vertical, 4)
        }.task(id: phase == .background) {
            guard phase != .background, !store.galleryPreview else { return }
            await monitor.observe(interval: store.sampleInterval)
        }
    }

    private func tile(_ title: String, _ icon: String, _ value: String, _ info: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(color)
            Text(value).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.68)
            Text(info.isEmpty ? "Unavailable" : info).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(17)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 17))
    }

    private func follow(_ action: HealthAdvice.Action) {
        switch action {
        case .space: store.navigate(.space)
        case .cleanup: store.navigate(.cleanup)
        case .timeline: store.showTool(.timeline)
        case .cpu, .memory:
            store.usageOrder = action == .cpu ? .cpu : .memory
            store.navigate(.login)
        case .battery:
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor")
            else { store.error = "Activity Monitor is unavailable."; return }
            NSWorkspace.shared.open(url)
        }
    }
}

struct StatusPanel: View {
    @EnvironmentObject private var store: Store
    @Environment(\.openWindow) private var openWindow
    @StateObject private var monitor = MacVitals()
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label("LumaSweep", systemImage: "speedometer").font(.headline)
                Spacer()
                Button("Open") { show { store.navigate(.home) } }.disabled(!store.canNavigate)
            }
            Divider()
            reading("CPU", monitor.history.load.last.map { "\(Int($0.rounded()))%" })
            reading("Memory pressure", monitor.history.current?.pressure.rawValue)
            reading("Available", monitor.disk.map { bytes($0.free) })
            if let battery = monitor.battery {
                reading("Battery", battery.label)
                if let health = battery.health { reading("Condition", health) }
            }
            reading("Network", monitor.traffic?.label)
            if let app = monitor.history.sorted(.memory, search: "").first {
                reading(app.app.name, bytes(app.app.footprint))
            }
            if let app = monitor.history.sorted(.cpu, search: "").first, let cpu = app.cpu {
                reading(app.app.name, "\(Int(cpu.rounded()))% CPU").help("100% represents one core.")
            }
            Divider()
            HStack {
                Button("Health") { show { store.showTool(.health) } }
                Button("Timeline") { show { store.showTool(.timeline) } }
                Button("Cleanup") { show { store.navigate(.cleanup) } }
                Button("Quit") { NSApp.terminate(nil) }
            }.disabled(!store.canNavigate)
        }.padding(17).frame(width: 338)
            .task { await monitor.observe(interval: store.sampleInterval) }
    }

    private func reading(_ key: String, _ value: String?) -> some View {
        HStack(spacing: 10) {
            Text(key).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Text(value ?? "—").fontWeight(.medium).monospacedDigit().lineLimit(1).fixedSize()
        }
    }

    private func show(_ navigate: () -> Void) {
        guard store.canNavigate else { return }
        navigate()
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
