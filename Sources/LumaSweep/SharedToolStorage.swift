import SwiftUI
import Darwin

/// Shared stores may contain the last copy of a dependency or a virtual disk.
/// Keep these out of the project cleanup selection, even after a successful scan.
struct SharedToolStorage: Identifiable, Equatable {
    let title: String
    let path: String
    let detail: String
    let allocated: Int64?
    var id: String { path }

    static let locations = [
        ("npm", ".npm/_cacache", "Shared package cache. Verify with npm before pruning."),
        ("pnpm", "Library/pnpm/store", "Shared packages can be linked to multiple projects."),
        ("Yarn", "Library/Caches/Yarn", "Check offline dependencies before clearing Yarn’s cache."),
        ("Bun", ".bun/install/cache", "Shared across Bun projects."),
        ("Homebrew", "Library/Caches/Homebrew", "Review outdated downloads in Homebrew."),
        ("pip", "Library/Caches/pip", "Python downloads and wheels may be needed offline."),
        ("Go", "Library/Caches/go-build", "Go build cache shared by local projects."),
        ("Cargo", ".cargo/registry", "Rust registry downloads and source copies."),
        ("Gradle", ".gradle/caches", "Shared between JVM and Android builds."),
        ("SwiftPM", "Library/Caches/org.swift.swiftpm", "Shared Swift package downloads."),
        ("Xcode", "Library/Developer/Xcode/DerivedData", "Use Deep scan to review eligible old intermediate files."),
        ("Simulators", "Library/Developer/CoreSimulator/Devices", "Manage devices in Xcode. They can contain app and test data."),
        ("Docker Desktop", "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw",
         "Includes images, builds and persistent volumes. Inspect in Docker Desktop.")
    ]

    static func inventory(layout: HomeLayout) throws -> [Self] {
        var rows = [Self]()
        for (title, relative, detail) in locations {
            try Task.checkCancellation()
            let path = layout.home + "/" + relative
            do {
                let fd = try SafeFS.openPath(path, directory: false)
                defer { close(fd) }
                let file = try SafeFS.info(fd)
                guard file.device == (try SafeFS.homeDevice(layout)), !file.restricted, file.uid == getuid() else { continue }
                var size: Int64?
                if file.directory {
                    size = try? TimelineFolder.validate(path, layout: layout).measure(layout: layout)
                } else if relative.hasSuffix("Docker.raw"), file.regular {
                    size = file.allocated
                } else { continue }
                rows.append(Self(title: title, path: path, detail: detail, allocated: size))
            } catch is CancellationError { throw CancellationError() }
            catch { continue }
        }
        try Task.checkCancellation()
        return rows.sorted { ($0.allocated ?? -1) > ($1.allocated ?? -1) }
    }
}

struct SharedStorageView: View {
    @EnvironmentObject private var store: Store
    @State private var items: [SharedToolStorage]?
    let back: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button(action: back) { Label("Projects", systemImage: "chevron.left") }
                Spacer()
                Label("Read-only", systemImage: "lock.fill").foregroundStyle(.secondary)
            }
            Text("Shared developer storage").font(.title.bold())
            Text("These locations can contain persistent data. Use each tool to manage its storage. Only accessible default locations appear.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let items {
                if items.isEmpty {
                    ContentUnavailableView("No readable stores found", systemImage: "externaldrive")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            ForEach(items) { row in
                                HStack(spacing: 13) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.title).font(.headline)
                                        Text(row.detail).foregroundStyle(.secondary)
                                        Text(row.path).font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(1).truncationMode(.middle).help(row.path)
                                    }
                                    Spacer()
                                    Text(row.allocated.map(bytes) ?? "Unknown").monospacedDigit()
                                    Button { store.reveal(row.path) } label: { Image(systemName: "magnifyingglass") }
                                        .help("Show in Finder").accessibilityLabel("Show \(row.title) in Finder")
                                }.padding(14).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                    }
                    Text("Unknown means a scan limit or access issue prevented measurement. Shared storage can be counted in more than one location.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Spacer()
                ProgressView("Measuring local development tools…").frame(maxWidth: .infinity)
                Spacer()
            }
        }.padding(20).task {
            guard !store.galleryPreview else { return }
            let layout = store.layout
            let task = Task.detached(priority: .utility) { try SharedToolStorage.inventory(layout: layout) }
            items = await withTaskCancellationHandler(operation: { (try? await task.value) ?? [] },
                                                      onCancel: { task.cancel() })
        }
    }
}
