import SwiftUI
import Charts

struct StorageTimelineView: View {
    @EnvironmentObject private var store: Store
    @ObservedObject var timeline: StorageTimeline
    var sample = false
    @State private var days = 7
    @State private var showOptions = false
    @State private var expanded = false
    @State private var confirmStop = false
    @State private var selectedDate: Date?
    private let mint = Color(hex: 0x8df5df)

    var body: some View {
        Group {
            if sample { dashboard(Self.example).disabled(true) }
            else if let history = timeline.history { dashboard(history) }
            else { introduction }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert("Stop tracking and clear history?", isPresented: $confirmStop) {
            Button("Stop and Clear", role: .destructive) { timeline.disable() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Remove all saved folder paths and readings from Storage Timeline. Your files stay in place.")
        }
    }

    private var introduction: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "chart.xyaxis.line").font(.system(size: 48)).foregroundStyle(mint)
            Text("Where did the space go?").font(.largeTitle.bold())
            Text("Track free space hourly while LumaSweep runs. Use Storage Guardian to spot sudden growth in downloads and caches, or add up to four folders of your own.")
                .font(.title3).frame(maxWidth: 470)
            Button("Start Storage Timeline") { timeline.enable() }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(.indigo)
            Text("Dates and sizes stay on this Mac for up to 30 days. Chosen folder paths stay until you remove them. No file contents or individual filenames are saved. Stop anytime to erase this history.")
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: 460)
            Spacer()
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private func dashboard(_ history: TimelineHistory) -> some View {
        let samples = history.points.filter { Date().timeIntervalSince($0.date) <= Double(days) * 86_400 }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("Storage Timeline").font(.title.bold())
                    Spacer()
                    Button("Investigate") { store.showTool(.detective) }.help("Open Space Detective")
                    Button(timeline.measuring ? "Stop Reading" : "Measure Now") {
                        if timeline.measuring { timeline.cancel() } else { timeline.refresh() }
                    }
                    Button { showOptions.toggle() } label: { Label("Options", systemImage: "slider.horizontal.3") }
                        .popover(isPresented: $showOptions, arrowEdge: .bottom) { options(history) }
                }.controlSize(.large)
                if let message = timeline.message { Text(message).foregroundStyle(.yellow) }
                if let alert = history.alert {
                    Label(alert, systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.yellow).font(.callout)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(samples.last.map { bytes($0.free) + " free" } ?? "Waiting for a reading")
                            .font(.title2.bold()).monospacedDigit()
                        if let start = samples.first, let end = samples.last, samples.count > 1 {
                            Text(ScanComparison.label(end.free - start.free))
                                .foregroundStyle(end.free < start.free ? Color.orange : mint)
                        }
                        Spacer()
                        Picker("Time range", selection: $days) {
                            Text("24h").tag(1)
                            Text("7d").tag(7)
                            Text("30d").tag(30)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 165)
                    }
                    if samples.count > 1 { chart(samples) }
                    else {
                        Text("A graph will appear after the next reading. You can also measure again after a download or build.")
                            .foregroundStyle(.secondary).frame(minHeight: 65)
                    }
                    HStack {
                        Text(sampleDescription(samples))
                        Spacer()
                        if let estimate = TimelineHistory.daysLeft(samples) {
                            Text("About \(estimate) \(estimate == 1 ? "day" : "days") left at this pace")
                                .help("Estimated from the first and last readings in this range. New activity can change this quickly.")
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                }
                .padding(16).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                guardian(history)
                HStack {
                    Text("Tracked folders").font(.title3.bold())
                    Spacer()
                    Button { chooseFolder() } label: { Label("Track Folder…", systemImage: "plus") }
                        .disabled(timeline.measuring || history.folders.count >= 4)
                }
                if history.folders.isEmpty {
                    Text("Choose a local folder inside your home to compare its size over time. Its path is saved until you remove it.")
                        .foregroundStyle(.secondary)
                }
                ForEach(history.folders) { folder in
                    folderRow(folder, samples)
                }
                Text("Hourly while running  ·  Keeps \(history.retention) \(history.retention == 1 ? "day" : "days") locally. Folder sizes use allocated file bytes. Overlapping folders can share files.")
                    .font(.caption).foregroundStyle(.secondary)
                if history.folders.contains(where: { samples.last?.sizes[$0.id] == nil }) {
                    Text("Unavailable folders may be missing, replaced, offline, unreadable or too large. Choose a smaller local folder. Each reading allows 100,000 entries or eight seconds per folder.")
                        .font(.callout).foregroundStyle(.yellow)
                }
            }.padding(.horizontal, 4).padding(.vertical, 6)
        }
    }

    private func guardian(_ history: TimelineHistory) -> some View {
        let trends = history.sourceTrends
        let enabled = history.guardian == true
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Storage Guardian", systemImage: "shield.lefthalf.filled")
                    .font(.title3.bold()).foregroundStyle(mint)
                Spacer()
                if enabled && trends.count > 1 {
                    Button(expanded ? "Show less" : "Show all (\(trends.count))") { expanded.toggle() }
                        .buttonStyle(.plain)
                }
                Toggle("Monitor storage sources", isOn: Binding(get: { enabled }, set: { timeline.setGuardian($0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(timeline.measuring)
                    .help("Turning this off erases source readings. Your tracked folders are separate.")
            }
            if !enabled {
                Text("Watch Downloads, Chrome, Homebrew and npm caches, and Xcode DerivedData for growth of 2 GB in 24 hours. Enable notifications in Options.")
                    .foregroundStyle(.secondary)
            } else if trends.isEmpty {
                Text(timeline.measuring ? "Checking local sources…" : "No complete source readings yet. Use Measure Now to try again.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(trends.prefix(expanded ? trends.count : 1)) { trend in
                    HStack(spacing: 12) {
                        Image(systemName: trend.unusual ? "arrow.up.right.circle.fill" : "folder.fill")
                            .foregroundStyle(trend.unusual ? Color.orange : mint)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(trend.source.name).font(.headline)
                            if let time = trend.since {
                                Text("Since " + time.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(bytes(trend.size)).monospacedDigit()
                        Text(trend.growth.map(ScanComparison.label) ?? "Baseline").monospacedDigit()
                            .foregroundStyle(trend.unusual ? Color.orange : mint)
                        Button("Review in Finder") { store.reveal(trend.source.path(store.layout)) }
                    }
                }
            }
            if enabled {
                Text("Compared with the lowest prior reading in 24h. Missing, incomplete or oversized sources are skipped. Turning this off clears source history.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(15).background(mint.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
    }

    private func sampleDescription(_ samples: [TimelinePoint]) -> String {
        if let selected = nearest(samples) {
            return selected.date.formatted(date: .abbreviated, time: .shortened) + "  ·  " + bytes(selected.free) + " free"
        }
        guard let recent = samples.last else { return "No recent measurements" }
        return countLabel(samples.count, "reading") + "  ·  Last " + recent.date.formatted(date: .abbreviated, time: .shortened)
    }

    private func nearest(_ samples: [TimelinePoint]) -> TimelinePoint? {
        guard let date = selectedDate else { return nil }
        return samples.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    private func chart(_ samples: [TimelinePoint]) -> some View {
        let gradient = LinearGradient(colors: [mint.opacity(0.35), mint.opacity(0.02)], startPoint: .top, endPoint: .bottom)
        return Chart {
            ForEach(samples) { point in
                let gb = Double(point.free) / 1e9
                AreaMark(x: .value("Time", point.date), y: .value("Free GB", gb)).foregroundStyle(gradient)
                LineMark(x: .value("Time", point.date), y: .value("Free GB", gb)).foregroundStyle(mint)
            }
            if let point = nearest(samples) {
                RuleMark(x: .value("Time", point.date)).foregroundStyle(.white.opacity(0.45))
                PointMark(x: .value("Time", point.date), y: .value("Free GB", Double(point.free) / 1e9))
                    .foregroundStyle(.white)
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartYAxisLabel("GB")
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) }
        .frame(height: 122)
    }

    private func folderRow(_ folder: TimelineFolder, _ samples: [TimelinePoint]) -> some View {
        let change = TimelineHistory.change(samples, id: folder.id)
        return HStack(spacing: 14) {
            Image(systemName: "folder.fill").font(.title2).foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 3) {
                Text((folder.path as NSString).lastPathComponent).fontWeight(.semibold).lineLimit(1)
                Text(folder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.help(folder.path)
            Spacer()
            if change.regrew {
                Text("Refilling").font(.caption.bold()).foregroundStyle(mint)
                    .help("Grew by at least 500 MB after a drop of 500 MB or more.")
            }
            Text(samples.last?.sizes[folder.id].map(bytes) ?? "Unavailable").monospacedDigit()
            Text(change.delta.map(ScanComparison.label) ?? "—").frame(width: 90, alignment: .trailing)
                .monospacedDigit().foregroundStyle((change.delta ?? 0) > 0 ? Color.orange : mint)
            Button { store.reveal(folder.path) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.plain).help("Review in Finder")
                .accessibilityLabel("Reveal \(folder.path) in Finder")
            Button { timeline.remove(folder.id) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.plain).help("Stop tracking and forget this folder’s readings")
                .accessibilityLabel("Forget \(folder.path)")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
    }

    private func options(_ history: TimelineHistory) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Timeline settings").font(.headline)
            Picker("Keep readings", selection: Binding(get: { history.retention }, set: { timeline.setRetention($0) })) {
                Text("24 hours").tag(1)
                Text("7 days").tag(7)
                Text("30 days").tag(30)
            }
            Text("Shortening retention removes older readings immediately. Folder paths stay until you forget them.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Storage notifications", isOn: Binding(get: { history.alerts }, set: { timeline.setAlerts($0) }))
            Text("At most once a day when free space drops below 10 GB or growth reaches 2 GB between folder readings or within 24 hours for Guardian sources. Names stay private.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Stop and Clear History…", role: .destructive) {
                showOptions = false
                confirmStop = true
            }
        }.padding(18).frame(width: 315)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.resolvesAliases = false
        panel.prompt = "Track Folder"
        panel.message = "Choose a local subfolder of your home. Its path and total sizes will be saved on this Mac."
        if panel.runModal() == .OK, let url = panel.url { timeline.refresh(adding: url.path) }
    }

    private static let example: TimelineHistory = {
        let folders = ["Downloads", "Projects", "Library/Caches"].map {
            TimelineFolder(id: UUID(), path: "/Users/demo/" + $0, inode: 1, device: 1)
        }
        var data = TimelineHistory(folders: folders, guardian: true)
        let now = Date()
        for i in 0...36 {
            let progress = Int64(i) * 200_000_000
            let transfer: Int64 = i >= 14 ? 8_000_000_000 : 0
            let cache: Int64 = i >= 22 ? 4_000_000_000 : 0
            data.points.append(TimelinePoint(date: now.addingTimeInterval(Double(i - 36) * 14_400),
                free: 93_000_000_000 - 2 * progress - transfer + cache, sizes: [
                    folders[0].id: 10_000_000_000 + transfer, folders[1].id: 17_000_000_000 + progress,
                    folders[2].id: 6_000_000_000 + progress - cache], sources: [
                    GuardianSource.xcode.rawValue: .init(device: 1, inode: 2, bytes: 4_100_000_000 + (i > 33 ? 3_200_000_000 : 0)),
                    GuardianSource.chrome.rawValue: .init(device: 1, inode: 3, bytes: 900_000_000 + progress / 10),
                    GuardianSource.downloads.rawValue: .init(device: 1, inode: 4, bytes: 10_000_000_000 + transfer)
                ]))
        }
        return data
    }()
}
