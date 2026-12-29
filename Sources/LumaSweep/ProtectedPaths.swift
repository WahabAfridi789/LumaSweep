import SwiftUI

/// Opt-in only. These are exact scan-result paths, never folder permissions.
/// A read-only map and a comparison can still measure an excluded item.
struct PathMemory {
    private static let key = "protectedPaths.v1"
    private let preferences: UserDefaults?
    private(set) var paths: Set<String>

    init(preferences: UserDefaults?) {
        self.preferences = preferences
        paths = Set((preferences?.stringArray(forKey: Self.key) ?? []).filter { $0.hasPrefix("/") })
    }

    mutating func update(_ path: String, remember: Bool) {
        if remember {
            guard path.hasPrefix("/"), paths.insert(path).inserted else { return }
        } else {
            guard paths.remove(path) != nil else { return }
        }
        if paths.isEmpty { preferences?.removeObject(forKey: Self.key) }
        else { preferences?.set(paths.sorted(), forKey: Self.key) }
    }
}

struct ProtectedPathsView: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    @State private var savedOnly = false

    var body: some View {
        let paths = store.selection.exclusions
        let shown = paths.filter {
            (!savedOnly || store.savedPaths.contains($0)) &&
                (query.isEmpty || $0.localizedStandardContains(query))
        }.sorted()
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Image(systemName: "shield.lefthalf.filled").font(.system(size: 27))
                    .foregroundStyle(.white).frame(width: 48, height: 48)
                    .background(.linearGradient(colors: [.berry, .indigo], startPoint: .topLeading,
                                                endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Excluded paths").font(.title2.bold())
                    Text("\(store.savedPaths.count) saved on this Mac   ·   \(paths.count - store.savedPaths.count) for this session")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Scan Settings…") { store.openSettings(.scans) }
                Button("How It Works") { store.panel = .help }
            }
            Text("Excluded items stay out of cleanup suggestions and selections. Scans can still measure them and compare their contents when file comparison is enabled. Save stores the exact path in local settings across launches.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Search excluded paths", text: $query).textFieldStyle(.roundedBorder)
                Picker("Show", selection: $savedOnly) {
                    Text("All").tag(false)
                    Text("Saved").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
            }
            Divider()
            if shown.isEmpty {
                ContentUnavailableView(paths.isEmpty ? "No exclusions yet" : "No matching paths",
                    systemImage: "shield",
                    description: Text(paths.isEmpty ? "Open a result’s ••• menu to exclude it for the session or save its path." : "Try All or clear the search."))
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown, id: \.self) { path in
                            let saved = store.savedPaths.contains(path)
                            HStack(spacing: 12) {
                                Image(systemName: saved ? "pin.fill" : "clock")
                                    .foregroundStyle(saved ? Color.berry : .secondary)
                                    .frame(width: 22).accessibilityLabel(saved ? "Saved" : "This session")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text((path as NSString).lastPathComponent).fontWeight(.medium).lineLimit(1)
                                    Text(path).textSelection(.enabled).truncationMode(.middle).lineLimit(1)
                                        .font(.caption).foregroundStyle(.secondary).help(path)
                                }
                                Spacer()
                                Button(saved ? "Session only" : "Save") { store.keepExclusion(path, saved: !saved) }
                                Button("Allow") { store.allowPath(path) }
                                    .help("Remove this exclusion. The item stays unselected.")
                            }.padding(.vertical, 12)
                            Divider()
                        }
                    }
                }
            }
            HStack {
                Button("Login Items") { store.navigate(.login, loginItems: true) }
                Spacer()
                Button("Start Over") { store.startOver = true }.disabled(store.report == nil)
            }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
