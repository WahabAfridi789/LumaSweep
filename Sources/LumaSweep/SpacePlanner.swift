import SwiftUI

struct PlanShortcut: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var picks: Picks
    var showEstimate = false

    private var title: String {
        guard showEstimate, let goal = SpacePlan(disk: store.disk, size: store.projectSize, reserveGB: store.reserveGB,
                                                selection: picks.value.totals), goal.fitsVolume, goal.shortfall > 0 else {
            return "Plan space"
        }
        return goal.remainingGap > 0 ? "Est. gap · \(bytes(goal.remainingGap))" : "Selection may cover gap"
    }

    var body: some View {
        Button { store.openSettings(.storage) } label: {
            Label(title, systemImage: "internaldrive").lineLimit(1)
        }.buttonStyle(.plain).help("Check if a download or project fits")
    }
}

struct SpacePlanner: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var picks: Picks
    private var plan: SpacePlan? {
        SpacePlan(disk: store.disk, size: store.projectSize, reserveGB: store.reserveGB, selection: picks.value.totals)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            summary
            SettingsGroup("Your plan") {
                SettingRow("Download or project", "Include any extra space needed for installation.") {
                    TextField("Size", text: $store.projectSize)
                        .accessibilityLabel("Project size in GB")
                        .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).frame(width: 88)
                    Text("GB").foregroundStyle(.secondary)
                    Button { store.projectSize = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).disabled(store.projectSize.isEmpty)
                        .accessibilityLabel("Clear project size")
                }
                Divider()
                SettingRow("Keep free afterward", "Remember this reserve on this Mac.") {
                    Picker("Keep free afterward", selection: $store.reserveGB) {
                        ForEach(SpacePlan.reserves, id: \.self) { Text($0 == 0 ? "No reserve" : "\($0) GB").tag($0) }
                    }.labelsHidden().frame(width: 145)
                }
            }
            if let plan, plan.fitsVolume && plan.shortfall > 0 {
                if picks.value.totals.count > 0 {
                    SettingsNote("Selected files could recover up to \(bytes(plan.estimate)). " +
                                 (plan.remainingGap > 0 ? "You’d still need at least \(bytes(plan.remainingGap))." :
                                    "That could cover the gap.") + " Empty Trash to reclaim space, then refresh to verify.")
                }
                Button("Make room with Cleanup Assistant") {
                    let steps = (plan.shortfall - 1) / 10_000_000 + 1
                    store.assistantTarget = String(format: "%lld.%02lld", steps / 100, steps % 100)
                    store.showTool(.assistant)
                }
                review
            } else {
                SettingsNote("Only measured free space counts. Moving files to Trash leaves them on disk until you empty it.")
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label(store.disk.map { "\(bytes($0.free)) free  ·  \(bytes($0.total)) total" } ?? "Mac storage",
                      systemImage: "internaldrive.fill")
                Spacer()
                Button { store.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .buttonStyle(.plain)
            }.font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.85))
            if let plan {
                Text(plan.headline)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.19)).overlay(alignment: .leading) {
                        Capsule().fill(.linearGradient(colors: [Color(hex: 0xA2E5FF), Color(hex: 0x81F6D4)],
                                                       startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * min(1, Double(plan.disk.free) / Double(plan.required)))
                    }
                }.frame(height: 7).accessibilityHidden(true)
                Text("\(bytes(plan.required)) needed including reserve" +
                     (plan.fitsVolume ? "" : ". Reduce the project size or choose another drive."))
                    .font(.callout).foregroundStyle(.white.opacity(0.88))
            } else if store.disk == nil {
                Text("Free space unavailable").font(.title2.bold())
                Text(store.diskIssue ?? "Refresh to check your home volume.").font(.callout)
            } else if store.projectSize.isEmpty {
                Text("How much space do you need?").font(.title2.bold())
                HStack(spacing: 9) {
                    ForEach([10, 25, 50, 100], id: \.self) { amount in
                        Button { store.projectSize = String(amount) } label: {
                            Text("\(amount) GB").padding(.horizontal, 12).padding(.vertical, 5)
                                .background(.white.opacity(0.14), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            } else {
                Text("Check the project size").font(.title2.bold())
                Text("Enter a positive size up to 1 million GB. Use at most two decimal places and no thousands separators.")
            }
        }.padding(20).frame(maxWidth: .infinity, minHeight: 139, alignment: .leading)
            .foregroundStyle(.white).monospacedDigit()
            .background(.linearGradient(colors: [Color(hex: 0x282755), Color(hex: 0x54469F)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 16))
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var review: some View {
        if let report = store.report, !store.suggestedKinds.isEmpty {
            SettingsGroup("Review cleanup options") {
                ForEach(store.suggestedKinds) { kind in
                    if kind != store.suggestedKinds.first { Divider() }
                    Button { store.reviewCategory(kind) } label: {
                        HStack {
                            Text(kind.rawValue).fontWeight(.medium)
                            Spacer()
                            Text("Up to \(bytes(store.stats.kinds[kind]?.estimate ?? 0))").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").foregroundStyle(Color.berry)
                        }.frame(height: 42).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            SettingsNote((report.problemCount > 0 || report.omitted > 0 ? "Partial scan. " : "") +
                         "Estimates include any files already selected in each category. Review before moving. Empty Trash to reclaim space.")
        } else if store.report == nil {
            Button("Go to Smart Care to scan") { store.navigate(.home) }.buttonStyle(PanelButtonStyle(emphasis: true))
        } else {
            Button("Explore storage in Space Lens") { store.navigate(.space) }.buttonStyle(PanelButtonStyle(emphasis: true))
        }
    }
}
