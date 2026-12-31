import SwiftUI

struct SpaceDetectiveView: View {
    @EnvironmentObject private var store: Store
    @State private var selection: String?
    @State private var byGrowth = false
    @State private var confirmScan = false
    @State private var confirmSave = false
    private let aqua = Color(hex: 0x81f2db)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Space Detective").font(.system(size: 28, weight: .bold, design: .rounded))
                Spacer()
                if let report = store.detective {
                    if report.partial {
                        Button("Partial map") { store.inspectInLens(); store.panel = .errors }
                            .foregroundStyle(.yellow)
                    }
                    Button("Open Map") { store.inspectInLens() }
                    Button { store.investigateHome() } label: {
                        Label("Rescan & Compare", systemImage: "arrow.clockwise")
                    }.buttonStyle(.borderedProminent).tint(.indigo)
                } else {
                    Label("Read-only", systemImage: "lock.fill").foregroundStyle(aqua)
                }
            }.controlSize(.large)
            if let report = store.detective {
                dashboard(report)
            } else {
                intro
            }
            baselineControls
        }
        .alert("Replace the open folder map?", isPresented: $confirmScan) {
            Button("Cancel", role: .cancel) {}
            Button("Scan Home") { store.investigateHome() }
        } message: {
            Text("A successful scan replaces the current Space Lens map and its comparisons. Your files and cleanup selections stay in place.")
        }
        .alert(store.savedReading == nil ? "Save a baseline on this Mac?" : "Replace the saved baseline?", isPresented: $confirmSave) {
            Button("Cancel", role: .cancel) {}
            Button("Save Baseline") { store.saveDetectiveReading() }
        } message: {
            Text("Keep one reading across launches with the date, home folder identifier, available space and sizes of eligible standard folders. Individual filenames stay in memory. Forget the baseline here at any time.")
        }
    }

    private var intro: some View {
        HStack(spacing: 36) {
            ZStack {
                ForEach(0..<3) { i in
                    let width = CGFloat(215 - 40 * i)
                    Circle().stroke(.white.opacity(0.08), lineWidth: 13).frame(width: width, height: width)
                    Circle().trim(from: 0, to: [0.78, 0.56, 0.36][i])
                        .stroke([aqua, Color.cyan, Color(hex: 0xb29aff)][i], style: StrokeStyle(lineWidth: 13, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: width, height: width)
                }
                Image(systemName: "magnifyingglass").font(.system(size: 52, weight: .medium))
            }.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                Text("Where did my space go?").font(.system(size: 30, weight: .bold, design: .rounded))
                Text("See what’s filling your home folder, including hidden app data. Pick a location to see its biggest items and what to do next.")
                Text("Rescan during this session to find the biggest file changes after a build, download or update, even inside nested folders.")
                Button {
                    if store.folderCatalog != nil { confirmScan = true }
                    else { store.investigateHome() }
                } label: {
                    Label("Scan Home Folder", systemImage: "house.fill").padding(.horizontal, 10)
                }.buttonStyle(.borderedProminent).controlSize(.large).tint(.indigo)
                Text("Uses names and storage metadata only. macOS may ask for access. You can decline and see partial results.")
                    .font(.callout).foregroundStyle(.secondary)
            }.font(.title3).lineSpacing(2).frame(maxWidth: 400, alignment: .leading)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var baselineControls: some View {
        HStack(spacing: 12) {
            if let saved = store.savedReading {
                Label("Baseline · " + stamp(saved.date), systemImage: "bookmark.fill").foregroundStyle(aqua)
                if let current = store.detective?.reading, current.device != saved.device || current.inode != saved.inode {
                    Text("Different home · baseline ignored").foregroundStyle(.yellow)
                }
                Button("Forget") { store.forgetDetectiveReading() }.help("Remove the saved reading from this Mac")
            } else {
                Label("Save folder totals to compare after restarting. Filenames stay in memory.", systemImage: "lock")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if let reading = store.detective?.reading, !reading.sizes.isEmpty {
                Button(store.savedReading == nil ? "Save Baseline…" : "Replace Baseline…") { confirmSave = true }
                    .disabled(reading.date == store.savedReading?.date)
            }
        }.font(.callout)
    }

    private func stamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private var reference: DetectiveReading? {
        store.detective?.reading?.reference(saved: store.savedReading, previous: store.previousReading)
    }

    private func delta(_ item: SpaceDetective.Finding) -> Int64? {
        guard let source = item.source, let reference else { return nil }
        return store.detective?.reading?.change(source, since: reference)
    }

    private func dashboard(_ report: SpaceDetective) -> some View {
        let comparable = report.findings.filter { delta($0) != nil }
        let ranked = comparable.sorted { (delta($0) ?? 0) > (delta($1) ?? 0) }
        let growthMode = byGrowth && !ranked.isEmpty
        let rows = growthMode ? ranked : report.findings
        let maximum = rows.map { growthMode ? abs(delta($0) ?? 0) : $0.node.size }.max() ?? 0
        let active = rows.first { $0.id == selection } ?? rows.first
        return VStack(alignment: .leading, spacing: 12) {
            summary(report, leader: ranked.first)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Locations").font(.title3.bold())
                        Spacer()
                        if !ranked.isEmpty {
                            Picker("Sort by", selection: $byGrowth) {
                                Text("Size").tag(false)
                                Text("Growth").tag(true)
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 152)
                                .onChange(of: byGrowth) { _, _ in selection = nil }
                        }
                    }
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(rows) { item in
                                location(item, active: item.id == active?.id, maximum: maximum, growthMode: growthMode)
                            }
                        }
                    }.id(byGrowth)
                    if growthMode || (reference != nil && ranked.isEmpty) {
                        Text(ranked.isEmpty ? "No comparable standard folders. Partial readings and hard links are excluded." : "Bars show absolute changes in comparable folders.").font(.caption).foregroundStyle(.secondary)
                    } else if report.locations > rows.count {
                        Button("See all locations in Space Lens") { store.inspectInLens() }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).detectivePanel()
                if let active {
                    ScrollView { detail(active) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .detectivePanel().id(active.id)
                } else {
                    ContentUnavailableView("No locations measured", systemImage: "folder.badge.questionmark")
                }
            }
        }
    }

    private func summary(_ report: SpaceDetective, leader: SpaceDetective.Finding?) -> some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                if let leader, let growth = delta(leader), growth > 0 {
                    Text("\(leader.title) grew by \(bytes(growth))").font(.title2.bold())
                } else {
                    Text("\(report.partial ? "At least " : "")\(bytes(report.measured)) in Home").font(.title2.bold())
                }
                if let current = report.reading, let reference, current.follows(reference) {
                    let change = current.free.flatMap { now in reference.free.map { ScanComparison.label(now - $0) } }
                    Text((reference.date == store.savedReading?.date ? "Baseline" : "Last scan") + " · \(stamp(reference.date))" + (change.map { "  ·  Mac free space  \($0)" } ?? ""))
                } else {
                    Text("Scanned \(stamp(report.date))  ·  Allocated space on disk")
                }
            }.lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            if let deep = store.folderChanges?.deep {
                Button { store.inspectInLens(changes: true) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("File changes since last scan", systemImage: "arrow.right.circle.fill").bold()
                        Text("\(deep.incomplete ? "Partial · " : "")+\(bytes(deep.growth))  /  −\(bytes(deep.reduction))")
                            .monospacedDigit()
                    }.foregroundStyle(aqua)
                }.buttonStyle(.plain)
            } else {
                Text("Rescan to compare individual files.").font(.callout).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 18).padding(.vertical, 14)
            .background(.linearGradient(colors: [.cyan.opacity(0.16), .indigo.opacity(0.28)],
                                        startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 16))
    }

    private func location(_ item: SpaceDetective.Finding, active: Bool, maximum: Int64, growthMode: Bool) -> some View {
        let amount = growthMode ? abs(delta(item) ?? 0) : item.node.size
        let color = growthMode ? ((delta(item) ?? 0) > 0 ? Color.orange : aqua) : (active ? aqua : Color(hex: 0x9f9afa))
        return Button { selection = item.id } label: {
            VStack(spacing: 7) {
                HStack {
                    Text(item.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    if let change = delta(item), change != 0 {
                        Text(ScanComparison.label(change)).foregroundStyle(change > 0 ? Color.orange : aqua)
                    }
                    Text((item.partial ? "≥ " : "") + bytes(item.node.size)).fontWeight(.semibold)
                }.monospacedDigit()
                GeometryReader { proxy in
                    Capsule().fill(.white.opacity(0.09)).overlay(alignment: .leading) {
                        Capsule().fill(color)
                            .frame(width: proxy.size.width * CGFloat(amount) / CGFloat(max(1, maximum)))
                    }
                }.frame(height: 5).accessibilityHidden(true)
            }.padding(11).background(.white.opacity(active ? 0.13 : 0.025), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : []).help(item.id)
    }

    private func detail(_ item: SpaceDetective.Finding) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(item.title).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
                Spacer()
                reveal(item.node)
            }
            Text("~" + item.id.dropFirst(store.layout.home.count)).font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Text(item.source?.advice ?? "Review these items in Finder. Check what uses them and keep a verified backup before making changes.")
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if item.partial {
                Label("Some contents could not be measured.", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow)
            }
            if item.node.flags.contains(.containsMultipleLinks) {
                Text("Contains hard links. Folder totals are excluded from growth comparisons.").font(.callout).foregroundStyle(.secondary)
            }
            if let deep = store.folderChanges?.deep {
                let matches = deep.rows.filter { $0.path == item.id || $0.path.hasPrefix(item.id + "/") }
                if !matches.isEmpty {
                    Divider()
                    Text("Biggest changes since last scan").font(.headline)
                    ForEach(matches.prefix(3)) { change in
                        HStack {
                            Text(change.name).lineLimit(1).truncationMode(.middle).help(change.path)
                            Spacer()
                            Text(ScanComparison.label(change.delta)).monospacedDigit()
                                .foregroundStyle(change.delta > 0 ? Color.orange : aqua)
                        }
                    }
                    Button("See all file changes") { store.inspectInLens(changes: true) }
                }
            }
            if !item.largest.isEmpty {
                Divider()
                Text("Largest items now").font(.headline)
                ForEach(item.largest) { node in
                    HStack {
                        Image(systemName: node.directory ? "folder.fill" : "doc.fill").foregroundStyle(aqua)
                        Text(node.name).lineLimit(1).truncationMode(.middle).help(node.path)
                        Spacer(minLength: 5)
                        Text((node.flags.contains(.partial) ? "≥ " : "") + bytes(node.size)).monospacedDigit()
                        reveal(node)
                    }
                }
            }
            HStack {
                if item.node.directory && !item.node.range.isEmpty {
                    Button("Explore in Space Lens") { store.inspectInLens(item.node) }
                }
                switch item.source {
                case .downloads: Button("Organizer") { store.showTool(.downloads) }
                case .caches, .logs: Button("Make Room") { store.showTool(.assistant) }
                case .developer, .npm, .gradle, .cargo: Button("Developer") { store.showTool(.developer) }
                default: EmptyView()
                }
            }.padding(.top, 3)
            if item.source == .caches || item.source == .logs {
                Text("A new cleanup scan replaces the map. Save a baseline first to keep comparable totals.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reveal(_ node: SpaceNode) -> some View {
        Button { store.reveal(node.path) } label: { Image(systemName: "magnifyingglass").frame(width: 20) }
            .buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show \(node.name) in Finder")
    }
}

private extension View {
    func detectivePanel() -> some View {
        padding(16).background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 16))
    }
}
