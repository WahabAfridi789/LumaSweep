import AppKit
import SwiftUI

@MainActor
struct DeveloperCleanupView: View {
    @EnvironmentObject private var store: Store
    let sample: Bool
    @State private var folder: String
    @State private var scan: DeveloperSweep.Scan?
    @State private var selected: Set<String> = []
    @State private var shared = false
    @State private var reviewing = false
    @State private var stoppedBuilds = false
    @State private var confirming = false
    @State private var query = ""
    @State private var family: DeveloperArtifact.Family?
    @State private var receipt: DeveloperSweep.Receipt?
    @State private var work: Task<Void, Never>?
    @State private var progress = 0
    @State private var stopping = false
    @State private var problem: String?

    init(sample: Bool = false) {
        self.sample = sample
        _folder = State(initialValue: sample ? "/Users/demo/Projects" : "")
        _scan = State(initialValue: sample ? DeveloperSweep.Scan(rows: DeveloperArtifact.examples) : nil)
    }

    private var chosen: [DeveloperArtifact] {
        scan?.rows.filter { selected.contains($0.path) && $0.selectable } ?? []
    }
    private var visible: [DeveloperArtifact] {
        if reviewing { return chosen }
        if family == nil && query.isEmpty { return scan?.rows ?? [] }
        return scan?.rows.filter {
            (family == nil || $0.family == family) && (query.isEmpty || $0.path.localizedStandardContains(query))
        } ?? []
    }
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.prompt = "Scan Workspace"
        panel.message = "Choose a local projects folder inside your home. No files move during a scan."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url.path
        run(moving: false)
    }

    private enum Completion {
        case scanned(DeveloperSweep.Scan)
        case moved(DeveloperSweep.Receipt)
    }

    private func run(moving: Bool) {
        guard !sample, work == nil, store.canNavigate, !folder.isEmpty else { return }
        let plan = moving ? chosen : []
        if moving {
            guard reviewing, stoppedBuilds, !plan.isEmpty else { return }
            store.toolBusy = true
        }
        let workspace = folder
        var engine = DeveloperSweep(layout: store.layout, exclusions: store.selection.exclusions)
        engine.progress = { value in
            Task { @MainActor in progress = value }
        }
        let worker = Task.detached(priority: .userInitiated) { [engine] in
            if moving { return Completion.moved(try engine.move(plan, root: workspace, confirmed: true)) }
            return Completion.scanned(try engine.scan(root: workspace))
        }
        problem = nil
        progress = 0
        stopping = false
        reviewing = false
        stoppedBuilds = false
        selected = []
        scan = nil
        receipt = nil
        query = ""
        family = nil
        work = Task {
            defer {
                if moving { store.toolBusy = false }
                work = nil
            }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                                   onCancel: { worker.cancel() })
                switch result {
                case .scanned(let data):
                    if !Task.isCancelled { scan = data }
                case .moved(let outcome):
                    receipt = outcome
                    if !outcome.moved.isEmpty { store.reconcileToolChange() }
                    store.record("Developer Cleanup · \(outcome.moved.count) moved to Trash · \(outcome.failures.count) skipped")
                }
            } catch is CancellationError {
                problem = "Scan stopped. No files were moved."
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    var body: some View {
        if shared {
            SharedStorageView { shared = false }
        } else {
            projects
        }
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 21, weight: .semibold)).foregroundStyle(.mint)
                    .frame(width: 48, height: 48)
                    .background(.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text(reviewing ? "Review generated folders" : "Developer Cleanup").font(.title2.bold())
                    Text(folder.isEmpty ? "Find generated files across your projects." : folder)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(folder)
                }
                Spacer()
                if !reviewing && work == nil {
                    Button("Shared Storage") { shared = true }
                    if !folder.isEmpty { Button("Rescan") { run(moving: false) } }
                    Button("Choose Folder…", action: chooseFolder).buttonStyle(.borderedProminent).tint(.indigo)
                }
            }.controlSize(.large)
            if work != nil {
                Spacer()
                VStack(spacing: 13) {
                    ProgressView()
                    Text(store.toolBusy ? "Rechecking folders before Trash" : "Looking for generated folders").font(.title3.bold())
                    Text(store.toolBusy ? "\(progress) folders checked" : "\(progress) project folders explored")
                        .foregroundStyle(.secondary)
                    Button(stopping ? "Stopping…" : "Stop") { stopping = true; work?.cancel() }.disabled(stopping)
                }.frame(maxWidth: .infinity)
                Spacer()
            } else if let receipt {
                receiptView(receipt)
            } else if let scan {
                results(scan)
            } else {
                emptyState
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { if !store.toolBusy { work?.cancel() } }
        .alert("Move \(countLabel(selected.count, "folder")) to Trash?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { run(moving: true) }
        } message: {
            Text("Reinstall dependencies and rebuild before using these projects. Completed moves stay in Trash if you stop. LumaSweep never empties Trash.")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "folder.badge.gearshape").font(.system(size: 55)).foregroundStyle(.mint)
            Text("One workspace. Every project.").font(.title.bold())
            Text(problem ?? "Find node_modules, .next, Python bytecode, Rust targets and other build output. Project files stay in place. You choose what goes to Trash.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            Button("Scan a Workspace…", action: chooseFolder)
                .controlSize(.large).buttonStyle(.borderedProminent).tint(.indigo)
            Spacer()
            Label("Local scan  ·  No install scripts or cleanup commands run", systemImage: "lock.fill").foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder private func results(_ scan: DeveloperSweep.Scan) -> some View {
        let rows = visible
        // Keep only paths in the selection. Materialize a full plan for
        // review or a confirmed move, including selections hidden by filters.
        let total = scan.rows.reduce(Int64(0)) {
            $0 + ($1.selectable && selected.contains($1.path) ? $1.size : 0)
        }
        if reviewing {
            Text("Review all \(selected.count) folders, including any hidden by search. Custom edits inside them move too. Reinstalling may require network access.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            let eligible = rows.lazy.filter(\.selectable).map(\.path)
            HStack(spacing: 11) {
                TextField("Find a project or folder", text: $query).textFieldStyle(.roundedBorder)
                Picker("Technology", selection: $family) {
                    Text("All technologies").tag(DeveloperArtifact.Family?.none)
                    ForEach(DeveloperArtifact.Family.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(Optional(item))
                    }
                }.labelsHidden().frame(width: 160)
                Button("Select All Eligible (\(eligible.count))") { selected.formUnion(eligible) }
                    .disabled(eligible.allSatisfy { selected.contains($0) })
                Button("Clear") { selected.removeAll() }.disabled(selected.isEmpty)
            }
        }
        if rows.isEmpty {
            ContentUnavailableView("No matching folders", systemImage: "folder.badge.questionmark",
                description: Text(scan.rows.isEmpty ? "Choose a workspace with supported project files." : "Try another technology or search."))
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(rows) { item in row(item) }
                }
            }
        }
        if reviewing {
            Toggle("I stopped builds and dev servers and checked for local edits.", isOn: $stoppedBuilds)
                .toggleStyle(.checkbox)
        } else {
            HStack {
                Text("\(countLabel(scan.rows.count, "folder")) found  ·  \(scan.rows.lazy.filter { !$0.selectable }.count) protected")
                Spacer()
                if scan.skipped > 0 {
                    Label("\(scan.skipped) skipped or limited", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow)
                        .help("Access, depth, size or ownership checks prevented a complete scan.")
                }
            }.font(.callout).foregroundStyle(.secondary)
        }
        Divider()
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Up to \(bytes(total))").font(.title3.bold()).monospacedDigit()
                Text("\(selected.count) selected  ·  Trash still uses disk space").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if reviewing {
                Button("Back") { reviewing = false; stoppedBuilds = false }
                Button("Move to Trash…") { confirming = true }
                    .buttonStyle(.borderedProminent).tint(.red).disabled(!stoppedBuilds || selected.isEmpty)
            } else {
                Button("Review Selection…") { reviewing = true }
                    .buttonStyle(.borderedProminent).tint(.indigo).disabled(selected.isEmpty)
            }
        }.controlSize(.large)
    }

    private func row(_ item: DeveloperArtifact) -> some View {
        HStack(spacing: 12) {
            if !item.selectable {
                Image(systemName: "lock.fill").frame(width: 18).foregroundStyle(.yellow).accessibilityLabel("Protected")
            } else if !reviewing {
                Toggle("Select \(item.path)", isOn: Binding(
                    get: { selected.contains(item.path) },
                    set: { if $0 { selected.insert(item.path) } else { selected.remove(item.path) } }
                )).labelsHidden().toggleStyle(.checkbox)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(item.project + " / " + item.name).bold().lineLimit(1).truncationMode(.middle)
                    Text(item.family.rawValue).font(.caption.bold()).foregroundStyle(.mint)
                }
                Text(item.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .lineLimit(reviewing ? nil : 1).truncationMode(.middle).help(item.path)
                Text(item.protection ?? item.rebuild).font(.caption).foregroundStyle(item.selectable ? Color.white.opacity(0.8) : .yellow)
            }
            Spacer()
            Text(bytes(item.size)).monospacedDigit().fontWeight(.semibold)
            Button { store.reveal(item.path) } label: { Image(systemName: "magnifyingglass") }
                .help("Show in Finder").accessibilityLabel("Show \(item.name) in Finder")
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(.white.opacity(selected.contains(item.path) ? 0.14 : 0.075), in: RoundedRectangle(cornerRadius: 12))
    }

    private func receiptView(_ receipt: DeveloperSweep.Receipt) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(receipt.stopped ? "Cleanup stopped" : "Review complete").font(.title.bold())
            Text("\(receipt.moved.count) moved to Trash  ·  \(receipt.failures.count) skipped")
            Text("Use Finder’s Put Back where available. Rescan to refresh the list.").foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    ForEach(receipt.failures) { item in
                        Text(item.path + " — " + item.message).foregroundStyle(.yellow)
                    }
                    ForEach(receipt.moved, id: \.self) { path in Label(path, systemImage: "checkmark.circle") }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
        }
    }
}
