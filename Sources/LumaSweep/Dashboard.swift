import SwiftUI

// The chart and list share one source of truth. Only the four eligible
// categories are partitions of the cleanup total. Inventory may overlap.
private let categoryColors: [Kind: Color] = [
    .cache: Color(hex: 0x77EBDF), .temp: Color(hex: 0xFFC870),
    .logs: Color(hex: 0xFF8EC0), .generated: Color(hex: 0xBCA6FF)
]

struct Dashboard: View {
    @EnvironmentObject var picks: Picks
    @EnvironmentObject var store: Store
    @State private var comparing = false
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Button { store.startOver = true } label: { Label("Start Over", systemImage: "chevron.left") }
                Spacer()
                if let report = store.report, report.problemCount > 0 || report.omitted > 0 {
                    Button { store.panel = .errors } label: {
                        Label("Partial scan", systemImage: "exclamationmark.triangle.fill")
                    }.foregroundStyle(.yellow)
                }
                Button { store.showTool(.detective) } label: {
                    Image(systemName: MacTool.detective.symbol).font(.title3)
                }.foregroundStyle(.cyan).help("Space Detective").accessibilityLabel("Space Detective")
                Button { store.showTool(.assistant) } label: {
                    Label("Make Room", systemImage: "wand.and.stars")
                }.buttonStyle(.plain).foregroundStyle(.mint).help("Set a goal in Cleanup Assistant")
                PlanShortcut()
                Button { comparing.toggle() } label: { Label("Compare scans", systemImage: "chart.xyaxis.line") }
                    .popover(isPresented: $comparing, arrowEdge: .bottom) {
                        ComparisonDetail(history: store.comparison, afterCleanup: store.afterCleanup)
                    }
                Button { store.scan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                Button { store.openSettings(.scans) } label: { Image(systemName: "slider.horizontal.3") }
                    .help("Scan settings")
            }.buttonStyle(.plain)
            StorageBar()
            Spacer(minLength: 0)
            if let report = store.report {
                HStack(alignment: .firstTextBaseline) {
                    Text(store.afterCleanup ? "Remaining results" : "Your scan results")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                    Spacer()
                    Text("\(report.visited.formatted()) entries checked  ·  \(report.completed.formatted(date: .abbreviated, time: .shortened))")
                        .font(.callout).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                }
                CleanupOverview()
                HStack(spacing: 12) {
                    ForEach([Page.files, .apps, .login]) { page in
                        SummaryCard(section: page, info: store.summary(page))
                    }
                }.frame(height: 115)
            }
            Spacer(minLength: 0)
            HStack {
                Button { store.navigate(.space) } label: {
                    Label("Explore Space Lens",systemImage: "circle.grid.2x2.fill")
                }.buttonStyle(.plain)
                Spacer()
                if !picks.value.selected.isEmpty {
                    Text("\(picks.value.selected.count) selected  ·  Up to \(bytes(picks.value.totals.estimate))")
                    Button("Review Selection") { store.review() }.controlSize(.large).buttonStyle(.borderedProminent).tint(.berry)
                } else {
                    Label("Review files before moving to Trash", systemImage: "lock")
                        .foregroundStyle(.white.opacity(0.74)).font(.callout)
                }
            }.frame(height: 36)
        }.frame(maxWidth: 930, maxHeight: .infinity)
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.white)
    }
}

struct StorageBar: View {
    @EnvironmentObject var store: Store
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "internaldrive.fill").font(.system(size: 25))
            VStack(alignment: .leading, spacing: 8) {
                if let disk = store.disk {
                    HStack {
                        Text("Mac storage").fontWeight(.semibold)
                        Spacer()
                        Text("\(bytes(disk.used)) of \(bytes(disk.total)) used").foregroundStyle(.white.opacity(0.76))
                        Text("·").opacity(0.65)
                        Text("\(bytes(disk.free)) free").fontWeight(.semibold)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.15))
                            Capsule().fill(LinearGradient(colors: [Color(hex: 0x7DEDDC), Color(hex: 0x93B3FF), Color(hex: 0xDE99FF)], startPoint: .leading, endPoint: .trailing))
                                .frame(width: g.size.width * disk.fraction)
                        }
                    }.frame(height: 6)
                } else {
                    Text(store.diskIssue ?? "Reading storage…").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Button { store.refresh() } label: { Image(systemName: "arrow.clockwise").padding(6) }
                .buttonStyle(.plain).help("Refresh disk usage")
        }
        .padding(.horizontal, 19).frame(height: 62)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.14)))
    }
}

private struct CleanupOverview: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) var reduce
    @State private var drawn = false
    @State private var hover: Kind?
    private var motion: Bool { store.animations && !reduce }
    private func start(_ index: Int) -> Double {
        let total = Double(max(1, store.junk.size))
        return ScanComparison.categories.prefix(index).reduce(0) { $0 + Double(store.stats.kinds[$1]?.size ?? 0) / total }
    }

    var body: some View {
        HStack(spacing: 20) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 13)
                ForEach(Array(ScanComparison.categories.enumerated()), id: \.element) { index, kind in
                    let from = start(index)
                    let to = min(start(index + 1), 1)
                    if to > from {
                        Circle().trim(from: from, to: drawn || !motion ? to : from)
                            .stroke(categoryColors[kind] ?? .white, lineWidth: hover == kind ? 19 : 13)
                            .rotationEffect(.degrees(-90))
                            .opacity(hover == nil || hover == kind ? 1 : 0.42)
                            .animation(motion ? .easeOut(duration: 0.17) : nil, value: hover)
                    }
                }
                VStack(spacing: 4) {
                    Text(bytes(store.stats.cleanupSize(for: hover)))
                        .font(.system(size: 21, weight: .bold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.62)
                    Text(hover?.rawValue ?? "Junk size").font(.caption).multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.82)).lineLimit(2)
                }.frame(width: 108)
            }
            .frame(width: 149, height: 149).padding(.horizontal, 7)
            .onAppear {
                if motion { withAnimation(.easeOut(duration: 0.5)) { drawn = true } }
                else { drawn = true }
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 7) {
                Text("Cleanup").font(.title2.bold())
                Text(countLabel(store.junk.count,"eligible file")).foregroundStyle(.white.opacity(0.77))
                Text("Up to \(bytes(store.junk.estimate))").fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.85)
                if let change = store.comparison.headlineChange, !store.afterCleanup {
                    Text("\(ScanComparison.label(change)) since last scan").lineLimit(2).font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                }
                Button { store.navigate(.cleanup) } label: {
                    Label("Review files", systemImage: "arrow.right.circle.fill")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: 0x211645))
                        .padding(.horizontal, 15).padding(.vertical, 9)
                        .background(Color(hex: 0x96F2E1), in: Capsule())
                }.buttonStyle(.plain).padding(.top, 5)
            }.frame(minWidth: 144, maxWidth: .infinity, alignment: .leading)
            Divider().frame(height: 142)
            VStack(spacing: 2) {
                ForEach(ScanComparison.categories) { kind in
                    let info = store.stats.kinds[kind] ?? Summary()
                    Button {
                        store.navigate(.cleanup)
                        store.filter = kind
                    } label: {
                        HStack(spacing: 9) {
                            Circle().fill(categoryColors[kind] ?? .white).frame(width: 9, height: 9)
                            Text(kind.rawValue).lineLimit(1)
                            Spacer(minLength: 3)
                            Text(bytes(info.size)).fontWeight(.medium).monospacedDigit().lineLimit(1)
                            Image(systemName: "chevron.right").font(.caption).opacity(0.65)
                        }.font(.system(size: 12.5)).padding(.horizontal, 8).frame(height: 35)
                            .background(.white.opacity(hover == kind ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).onHover { over in
                        if over { hover = kind } else if hover == kind { hover = nil }
                    }
                }
            }.frame(minWidth: 230, maxWidth: .infinity)
        }
        .padding(.horizontal, 24).frame(height: 204)
        .background(.linearGradient(colors: [Color(hex: 0x423B87, opacity: 0.82), Color(hex: 0x292355, opacity: 0.78)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.18)))
    }
}

private struct SummaryCard: View {
    let section: Page
    let info: Summary
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) var reduce
    @State private var hover = false
    var body: some View {
        let needsFolder = section == .files && !store.folderIsCurrent
        let action = store.criteria.folder == nil ? "Choose folder" : "Ready to scan"
        let active = hover && store.animations && !reduce
        Button { store.navigate(section, loginItems: section == .login) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: section.symbol).foregroundStyle(section.tint).font(.system(size: 16))
                        .scaleEffect(active ? 1.13 : 1)
                    Text(section.title).font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").opacity(hover ? 1 : 0.58)
                }
                Spacer(minLength: 2)
                Text(needsFolder ? action : (section == .login ? countLabel(info.count,"agent") : bytes(info.size)))
                    .font(.system(size: 21, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.73)
                Text(needsFolder ? "Optional personal scan" : (section == .login ? "Manage startup" : "\(countLabel(info.count, "item")) to review"))
                    .foregroundStyle(.white.opacity(0.73)).font(.callout).lineLimit(1)
            }.padding(15).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(.white.opacity(hover ? 0.135 : 0.08), in: RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).stroke(section.tint.opacity(hover ? 0.65 : 0.24)))
                .offset(y: active ? -3 : 0)
                .animation(store.animations && !reduce ? .snappy(duration: 0.22) : nil, value: hover)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct ComparisonDetail: View {
    let history: ScanComparison
    let afterCleanup: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Scan comparison").font(.title2.bold())
            if let latest = history.points.last {
                Text("Eligible junk across the last \(countLabel(history.points.count, "scan")) this session").foregroundStyle(.secondary)
                let peak = max(1, history.points.map { $0.junk.size }.max() ?? 0)
                HStack(alignment: .bottom, spacing: 7) {
                    ForEach(history.points.indices, id: \.self) { i in
                        let point = history.points[i]
                        VStack(spacing: 4) {
                            Rectangle().fill(i == history.points.count - 1 ? Color.mint : Color.indigo)
                                .frame(height: max(1, 48 * CGFloat(point.junk.size) / CGFloat(peak)))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            Text("#\(i+1)").font(.caption2)
                        }.help("\(point.date.formatted()) · \(bytes(point.junk.size))\(point.partial ? " · Partial" : "")")
                    }
                }.frame(height: 67)
                if let before = history.previous, let delta = history.change {
                    Text("\(bytes(before.junk.size)) → \(bytes(latest.junk.size))  ·  \(ScanComparison.label(delta))").font(.headline)
                    ForEach(ScanComparison.categories) { kind in
                        HStack {
                            Text(kind.rawValue)
                            Spacer()
                            Text(ScanComparison.label((latest.breakdown[kind] ?? 0) - (before.breakdown[kind] ?? 0))).monospacedDigit()
                        }
                    }
                } else {
                    Text("Rescan with the same options to compare each category.")
                }
                if history.hasGaps {
                    Label("Scan coverage was incomplete. Changes may reflect access or review limits.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.yellow)
                }
            } else {
                Text("Run two scans with the same settings and exclusions to compare results.")
            }
            if afterCleanup { Text("Rescan to include the effects of the last cleanup.").fontWeight(.medium) }
            Text("Changes show eligible file sizes. Actual free space is measured separately. Changing scan options or exclusions resets the comparison.")
                .foregroundStyle(.secondary).font(.caption)
        }.fixedSize(horizontal: false, vertical: true).padding(20).frame(width: 370)
    }
}
