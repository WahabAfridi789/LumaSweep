import SwiftUI
import UniformTypeIdentifiers

struct AppRemovalView: View {
    @EnvironmentObject private var store: Store
    var sample = false
    @State private var review: AppFootprint?
    @State private var confirming = false
    @State private var job: Task<Void, Never>?
    @State private var message = ""
    @State private var moving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("App Uninstaller").font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("Review one app and its related files before making changes.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Choose App…") { choose() }.controlSize(.large).buttonStyle(.borderedProminent)
                    .disabled(sample || job != nil)
            }
            if job != nil {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(moving ? "Rechecking the app before moving…" : "Measuring the app and related files…")
                    Spacer()
                    Button("Stop") { job?.cancel() }
                }
            }
            if let app = sample ? AppFootprint.example : review {
                HStack(spacing: 15) {
                    Image(systemName: "app.badge.checkmark.fill").font(.system(size: 30))
                        .frame(width: 54, height: 54).background(.cyan.opacity(0.22), in: RoundedRectangle(cornerRadius: 15))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(app.name).font(.title2.bold()).lineLimit(1)
                        Text(app.path).foregroundStyle(.secondary).truncationMode(.middle).lineLimit(1).help(app.path)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(bytes(app.size)).font(.title2.bold()).monospacedDigit()
                        Text("App bundle").font(.callout).foregroundStyle(.secondary)
                    }
                }.padding(17).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 17))
                HStack {
                    Label("Related data stays on your Mac", systemImage: "lock.fill").font(.headline).foregroundStyle(.mint)
                    Spacer()
                    Text(app.identifier).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        if app.related.isEmpty {
                            Text("No matching locations found. Helpers and data under other names can remain.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(app.related) { item in
                            HStack(spacing: 14) {
                                Image(systemName: "folder.fill").foregroundStyle(.cyan)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).font(.headline)
                                    Text(item.path).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                                        .truncationMode(.middle).help(item.path)
                                }
                                Spacer()
                                Text(item.size.map(bytes) ?? "Unavailable").monospacedDigit()
                                Button { store.reveal(item.path) } label: { Image(systemName: "magnifyingglass") }
                                    .accessibilityLabel("Reveal \(item.name) in Finder").disabled(item.size == nil || sample)
                            }.padding(12).background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 11))
                        }
                    }
                }
                HStack(spacing: 14) {
                    Text(app.locked ?? "Bundle ID matches may include shared data. Only the app itself can move to Trash.")
                        .foregroundStyle(app.locked == nil ? Color.white.opacity(0.8) : Color.yellow)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Move App to Trash…") { confirming = true }
                        .controlSize(.large).buttonStyle(.borderedProminent)
                        .disabled(app.locked != nil || sample || job != nil)
                }
            } else if job == nil {
                ContentUnavailableView(message.isEmpty ? "Choose an app to inspect" : message,
                    systemImage: message.isEmpty ? "square.stack.3d.up" : "checkmark.circle",
                    description: Text("Choose an app you own directly inside Applications. System apps and shared data stay protected."))
            }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { job?.cancel() }
        .alert("Move this app to Trash?", isPresented: $confirming, presenting: review) { app in
            Button("Cancel", role: .cancel) {}
            Button("Move App to Trash", role: .destructive) { perform(app.path, removing: app) }
        } message: { app in
            Text("\(app.path)\n\nThis moves the entire app bundle, including files stored inside it. Related files outside the app stay in place. Quit the app and save your work first.")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.resolvesAliases = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Inspect"
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        perform(path, removing: nil)
    }

    private func perform(_ path: String, removing app: AppFootprint?) {
        guard !sample, job == nil, store.canNavigate else { return }
        let engine = AppRemoval(layout: store.layout, exclusions: store.selection.exclusions)
        moving = app != nil
        store.toolBusy = true
        message = ""
        review = nil
        job = Task { @MainActor in
            defer { store.toolBusy = false; job = nil }
            let operation = Task.detached(priority: .utility) { () throws -> AppFootprint? in
                if let app {
                    try engine.remove(app, confirmed: true)
                    return nil
                }
                return try engine.inspect(path)
            }
            do {
                review = try await withTaskCancellationHandler { try await operation.value } onCancel: { operation.cancel() }
                if let app {
                    message = "\(app.name) moved to Trash"
                    store.record(message)
                    store.reconcileToolChange()
                }
            } catch is CancellationError { message = "Stopped" }
            catch { store.error = error.localizedDescription }
        }
    }
}
