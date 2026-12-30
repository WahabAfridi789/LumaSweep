import SwiftUI

/// Use existing, de-duplicated catalog offsets. The plan never owns another scan.
struct CleanupProposal {
    static let priority: [Kind] = [.temp, .cache, .logs]
    struct Group: Identifiable {
        let id: Kind
        var indices: [Int] = []
        var total: Int64 = 0
        var note: String {
            switch id {
            case .temp: return "Old temporary files. Close the apps that created them."
            case .cache: return "Apps may rebuild caches or download assets again."
            default: return "Old diagnostic logs. Keep them if you’re troubleshooting."
            }
        }
    }

    let scan: UUID
    let baseline: Selection
    let goal: Int64
    let enabled: Set<Kind>
    private(set) var groups: [Group] = []
    private(set) var total: Int64
    var gap: Int64 { max(0, goal - total) }

    init(catalog: Catalog, selection: Selection, goal: Int64, enabled: Set<Kind>) throws {
        try Task.checkCancellation()
        scan = catalog.id
        baseline = selection
        self.goal = goal
        self.enabled = enabled
        total = selection.totals.estimate
        for kind in Self.priority where enabled.contains(kind) && total < goal {
            var group = Group(id: kind)
            let query = FileQuery(page: .cleanup, kind: kind, folder: nil, order: .size, text: "")
            for offset in catalog.base(query).indices {
                try Task.checkCancellation()
                let item = catalog.report.items[offset]
                guard item.kind == kind, item.kind.routine, item.selectable, item.stamp.regular,
                      !item.stamp.restricted, item.estimated > 0, !selection.exclusions.contains(item.path),
                      !selection.selected.contains(item.path) else { continue }
                group.indices.append(offset)
                group.total += item.estimated
                total += item.estimated
                if total >= goal { break }
            }
            if !group.indices.isEmpty { groups.append(group) }
        }
    }

    func matches(_ catalog: Catalog?, selection: Selection) -> Bool {
        scan == catalog?.id && selection.exclusions == baseline.exclusions && selection.selected == baseline.selected
    }

    func applying(to catalog: Catalog, selection: Selection) throws -> Selection? {
        guard matches(catalog, selection: selection), goal > 0 else { return nil }
        var next = selection
        for group in groups {
            for index in group.indices {
                try Task.checkCancellation()
                next.toggle(catalog.report.items[index])
            }
        }
        return next
    }
}

private struct ProposalKey: Equatable {
    let scan: UUID?
    let goal: Int64?
    let enabled: Set<Kind>
    let chosen: Set<String>
    let excluded: Set<String>
}

struct CleanupAssistantView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var picks: Picks
    @State private var enabled = Set(CleanupProposal.priority)
    @State private var proposal: CleanupProposal?
    @State private var expanded: Kind?
    @State private var page = 0
    @State private var applying = false

    private var key: ProposalKey {
        ProposalKey(scan: store.catalog?.id, goal: SpacePlan.parseGB(store.assistantTarget),
                    enabled: enabled, chosen: picks.value.selected, excluded: picks.value.exclusions)
    }
    var body: some View {
        let request = key
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Cleanup Assistant").font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("Set a space goal and review a plan built from your scan.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.report != nil {
                        Button("Rescan") { store.scanForAssistant() }.disabled(!picks.value.selected.isEmpty)
                            .help("Clear existing selections before replacing the scan")
                    }
                }
                HStack(spacing: 12) {
                    Image(systemName: "wand.and.stars").font(.title).foregroundStyle(.mint)
                    Text("Make room for").font(.headline)
                    TextField("5", text: $store.assistantTarget).frame(width: 82).textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing).accessibilityLabel("Space to recover in GB")
                    Text("GB")
                    Spacer()
                    ForEach([1, 5, 10, 25], id: \.self) { size in
                        Button("\(size) GB") { store.assistantTarget = String(size) }
                    }
                }.padding(18).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
                if request.goal == nil {
                    Text("Enter a positive number in GB, with up to two decimal places.").foregroundStyle(.yellow)
                } else if let catalog = store.catalog {
                    if let plan = proposal, plan.goal == request.goal, plan.enabled == enabled,
                       plan.matches(catalog, selection: picks.value) {
                        breakdown(plan, catalog)
                    } else { ProgressView("Finding suggestions…") }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "magnifyingglass.circle.fill").font(.system(size: 46)).foregroundStyle(.mint)
                        Text("Start with a local scan").font(.title2.bold())
                        Text("Uses Smart Care settings, including your chosen folder.\nOnly temporary files, caches and logs are suggested.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        Button("Scan for suggestions") { store.scanForAssistant() }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                        Button("Scan settings") { store.openSettings(.scans) }.buttonStyle(.plain)
                    }.frame(maxWidth: .infinity).padding(.vertical, 32)
                }
                HStack(spacing: 10) {
                    Text("Review separately").font(.headline)
                    Spacer()
                    Button("Downloads") { store.showTool(.downloads) }
                    Button("Developer files") { store.showTool(.developer) }
                    Button("Large files & duplicates") { store.navigate(.files) }
                }.padding(16).background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
            }.padding(.bottom, 6)
        }
        .disabled(applying)
        .task(id: request) {
            proposal = nil
            expanded = nil
            guard let catalog = store.catalog, let goal = request.goal else { return }
            let selection = picks.value
            let worker = Task.detached(priority: .userInitiated) {
                try CleanupProposal(catalog: catalog, selection: selection, goal: goal, enabled: request.enabled)
            }
            let result = await withTaskCancellationHandler { try? await worker.value } onCancel: { worker.cancel() }
            if !Task.isCancelled && key == request { proposal = result }
        }
    }

    @ViewBuilder private func breakdown(_ plan: CleanupProposal, _ catalog: Catalog) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Up to \(bytes(plan.total))").font(.system(size: 24, weight: .bold, design: .rounded))
                Spacer()
                Text(plan.gap > 0 ? "\(bytes(plan.gap)) short of goal" : "Goal covered by estimate")
                    .foregroundStyle(plan.gap > 0 ? Color.orange : .mint)
            }
            ProgressView(value: min(1, Double(plan.total) / Double(plan.goal))).tint(.mint)
            if plan.baseline.totals.count > 0 {
                Text("Includes your \(plan.baseline.totals.count) existing selections from all categories · \(bytes(plan.baseline.totals.estimate))")
            }
            ForEach(CleanupProposal.priority) { kind in
                let group = plan.groups.first { $0.id == kind }
                Divider()
                HStack {
                    Toggle(kind.rawValue, isOn: Binding(get: { enabled.contains(kind) }, set: { on in
                        if on { enabled.insert(kind) } else { enabled.remove(kind) }
                    })).toggleStyle(.checkbox).frame(width: 170, alignment: .leading)
                    if let group {
                        Text(group.note).foregroundStyle(.secondary).font(.callout)
                        Spacer()
                        Button {
                            page = 0
                            expanded = expanded == kind ? nil : kind
                        } label: {
                            HStack {
                                Text("\(group.indices.count) · \(bytes(group.total))")
                                Image(systemName: expanded == kind ? "chevron.up" : "chevron.down")
                            }
                        }.buttonStyle(.plain).foregroundStyle(.mint)
                    } else {
                        Text(!enabled.contains(kind) ? "Skipped" : plan.gap == 0 ? "No more files needed" : "No eligible files")
                            .foregroundStyle(.secondary).font(.callout)
                    }
                }
                if let group, expanded == kind {
                    let slice = group.indices.dropFirst(page * 10).prefix(10)
                    ForEach(slice, id: \.self) { index in
                        let item = catalog.report.items[index]
                        HStack {
                            Text(item.path).lineLimit(1).truncationMode(.middle).help(item.path)
                            Spacer()
                            Text(bytes(item.estimated))
                            Button("Exclude") { store.selection.exclude(item) }
                        }.font(.callout)
                    }
                    if group.indices.count > 10 {
                        HStack {
                            Button("Previous") { page -= 1 }.disabled(page == 0)
                            Text("Page \(page + 1) of \((group.indices.count + 9) / 10)")
                            Button("Next") { page += 1 }.disabled((page + 1) * 10 >= group.indices.count)
                        }
                    }
                }
            }
            if catalog.report.problemCount > 0 || catalog.report.omitted > 0 {
                Button("Partial scan · See skipped items") { store.panel = .errors }.foregroundStyle(.yellow)
            }
            Divider()
            HStack {
                Text("Personal files are never suggested. Space returns after emptying Trash.")
                    .foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Review selection") { apply(plan, catalog) }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(plan.total <= 0)
            }
        }.padding(18).background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 18))
    }

    private func apply(_ plan: CleanupProposal, _ catalog: Catalog) {
        guard store.canNavigate, !applying else { return }
        applying = true
        store.toolBusy = true
        let selection = picks.value
        Task {
            let next = await Task.detached(priority: .userInitiated) {
                try? plan.applying(to: catalog, selection: selection)
            }.value
            applying = false
            store.toolBusy = false
            guard let next, store.canNavigate, store.activeTool == .assistant,
                  plan.matches(store.catalog, selection: picks.value), plan.goal == key.goal, plan.enabled == enabled else { return }
            store.selection = next
            store.navigate(.home)
            store.review()
        }
    }
}
