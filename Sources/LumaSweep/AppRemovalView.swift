import SwiftUI
import UniformTypeIdentifiers

struct AppRemovalView: View {
    @EnvironmentObject private var store: Store
    var sample = false
    @State private var review: AppFootprint?
    @State private var leftovers: [AppFootprint.Related]?
    @State private var selected = Set<String>()
    @State private var confirming = false
    @State private var job: Task<Void, Never>?
    @State private var message = ""
    @State private var activity = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("App Uninstaller").font(.title.bold())
                Spacer()
                Button("Find Leftovers") { perform(.leftovers) }
                    .disabled(sample || job != nil)
                Button("Choose App…") { choose() }.buttonStyle(.borderedProminent)
                    .disabled(sample || job != nil)
            }.controlSize(.large)
            if job != nil {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(activity)
                    Spacer()
                    Button("Stop") { job?.cancel() }
                }
            }
            if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.mint) }
            if let app = sample ? AppFootprint.example : review {
                appReview(app)
            } else if let leftovers {
                Label("Possible leftovers · Finder review only", systemImage: "lock.fill")
                    .font(.headline).foregroundStyle(.mint)
                Text("Up to 60 locations without a registered app match. Helpers and external apps may still use them. This quick check can miss locations.")
                    .foregroundStyle(.secondary)
                if leftovers.isEmpty {
                    Text("No possible leftovers found.").foregroundStyle(.secondary)
                }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(leftovers) { location($0, leftover: true) }
                    }
                }
            } else if job == nil {
                ContentUnavailableView("Choose an app to inspect", systemImage: "square.stack.3d.up",
                    description: Text("Choose an app you own directly inside Applications. Review old cache and log files separately, or look for possible leftovers from removed apps."))
            }
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { job?.cancel() }
        .alert(selected.isEmpty ? "Move this app to Trash?" : "Move selected files to Trash?",
               isPresented: $confirming, presenting: review) { app in
            Button("Cancel", role: .cancel) {}
            if selected.isEmpty {
                Button("Move App to Trash", role: .destructive) { perform(.app(app)) }
            } else {
                Button("Move Files to Trash", role: .destructive) { perform(.files(app, selected)) }
            }
        } message: { app in
            if selected.isEmpty {
                Text("\(app.path)\n\nThis moves the entire app bundle, including files stored inside it. Related files outside the app stay in place. Quit the app and save your work first.")
            } else {
                Text("\(countLabel(selected.count, "file")) for \(app.identifier) · \(bytes(selectedSize(app)))\n\nThe app stays installed. Check for offline work and diagnostics you need. A matching name alone cannot prove ownership.")
            }
        }
    }

    private func selectedSize(_ app: AppFootprint) -> Int64 {
        app.candidates.filter { selected.contains($0.path) }.reduce(0) { $0 + $1.estimated }
    }

    private func appReview(_ app: AppFootprint) -> some View {
        Group {
            HStack(spacing: 14) {
                Image(systemName: "app.badge.checkmark.fill").font(.system(size: 28))
                    .frame(width: 50, height: 50).background(.cyan.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name).font(.title2.bold()).lineLimit(1)
                    Text(app.path).foregroundStyle(.secondary).truncationMode(.middle).lineLimit(1).help(app.path)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(bytes(app.size)).font(.title2.bold()).monospacedDigit()
                    Text("App bundle").font(.callout).foregroundStyle(.secondary)
                }
            }.padding(14).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 17))
            HStack {
                Label("Related files", systemImage: "folder.badge.gearshape").font(.headline).foregroundStyle(.mint)
                Spacer()
                Text(app.identifier).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if app.related.isEmpty {
                        Text("No matching locations found. Helpers and data under other names can remain.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(app.related) { location($0) }
                }
            }
            HStack(spacing: 14) {
                if selected.isEmpty {
                    Text(app.locked ?? "Only the app will move. Review eligible cache and log files separately before uninstalling.")
                        .foregroundStyle(app.locked == nil ? Color.white.opacity(0.8) : Color.yellow)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(countLabel(selected.count, "file") + " · " + bytes(selectedSize(app)))
                    Button("Clear Selection") { selected.removeAll() }
                }
                Spacer()
                Button(selected.isEmpty ? "Move App to Trash…" : "Move Files to Trash…") { confirming = true }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                    .disabled(app.locked != nil || sample || job != nil)
            }
        }
    }

    private func location(_ item: AppFootprint.Related, leftover: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "folder.fill").foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).font(.headline)
                    Text(item.path).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                        .truncationMode(.middle).help(item.path)
                }
                Spacer()
                if item.candidates.isEmpty {
                    Label("Protected", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                }
                if let size = item.size { Text(bytes(size)).monospacedDigit() }
                else if !leftover { Text("Unavailable") }
                Button { store.reveal(item.path) } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Reveal \(item.name) in Finder").disabled((item.size == nil && !leftover) || sample)
            }
            if !item.candidates.isEmpty {
                DisclosureGroup("Review " + countLabel(item.candidates.count, "eligible file")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Up to 100 old cache or log files per location. Keep offline data and logs needed for troubleshooting.")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(item.candidates) { file in
                            HStack {
                                Toggle(isOn: Binding(get: { selected.contains(file.path) }, set: { check in
                                    if check { selected.insert(file.path) } else { selected.remove(file.path) }
                                })) {
                                    Text(String(file.path.dropFirst(item.path.count + 1))).lineLimit(1)
                                        .truncationMode(.middle).help(file.path)
                                }.disabled(sample)
                                Spacer()
                                Text(file.stamp.date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(bytes(file.estimated)).monospacedDigit()
                                Button { store.reveal(file.path) } label: { Image(systemName: "magnifyingglass") }
                                    .accessibilityLabel("Reveal \(file.name) in Finder").disabled(sample)
                            }
                        }
                    }.padding(.vertical, 6)
                }
            }
        }.padding(10).background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 11))
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.resolvesAliases = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Inspect"
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        perform(.inspect(path))
    }

    private enum Operation {
        case inspect(String), app(AppFootprint), files(AppFootprint, Set<String>), leftovers
        var label: String {
            switch self {
            case .inspect: "Measuring the app and related files…"
            case .app: "Rechecking the app before moving…"
            case .files: "Rechecking selected files before moving…"
            case .leftovers: "Looking for possible leftovers…"
            }
        }
    }

    private enum Result {
        case review(AppFootprint), removed(String), files(Outcome, AppFootprint?), leftovers([AppFootprint.Related])
    }

    private func perform(_ action: Operation) {
        guard !sample, job == nil, store.canNavigate else { return }
        let engine = AppRemoval(layout: store.layout, exclusions: store.selection.exclusions)
        store.toolBusy = true
        message = ""
        activity = action.label
        selected.removeAll()
        review = nil
        leftovers = nil
        job = Task { @MainActor in
            defer { store.toolBusy = false; job = nil }
            let operation = Task.detached(priority: .utility) { () throws -> Result in
                switch action {
                case .inspect(let path): return .review(try engine.inspect(path))
                case .app(let app):
                    try engine.remove(app, confirmed: true)
                    return .removed(app.name)
                case .files(let app, let paths):
                    let result = try engine.removeRelated(app, paths: paths, confirmed: true)
                    return .files(result, try? engine.inspect(app.path))
                case .leftovers: return .leftovers(try engine.possibleLeftovers())
                }
            }
            do {
                let result = try await withTaskCancellationHandler { try await operation.value } onCancel: { operation.cancel() }
                switch result {
                case .review(let app): review = app
                case .leftovers(let items): leftovers = items
                case .removed(let name):
                    message = "\(name) moved to Trash"
                    store.record(message)
                    store.reconcileToolChange()
                case .files(let outcome, let app):
                    review = app
                    message = countLabel(outcome.moved.count, "file") + " moved to Trash. The app remains installed."
                    if outcome.stopped { message += " Stopped." }
                    if !outcome.failures.isEmpty { message += " \(outcome.failures.count) skipped. Review again." }
                    if !outcome.moved.isEmpty {
                        store.record(message)
                        store.reconcileToolChange()
                    }
                }
            } catch is CancellationError { message = "Stopped" }
            catch { store.error = error.localizedDescription }
        }
    }
}
