import SwiftUI

enum FileChangeFilter: String, CaseIterable {
    case all = "All", new = "New", grew = "Grew", shrank = "Shrank", missing = "No longer seen"

    static func kind(of item: FolderChanges.Change) -> Self {
        if item.previous == nil { return .new }
        if item.current == nil { return .missing }
        return item.delta > 0 ? .grew : .shrank
    }

    func results(in rows: [FolderChanges.Change], root: String, matching query: String) -> [FolderChanges.Change] {
        if self == .all && query.isEmpty { return rows }
        let prefix = root.count + 1
        return rows.filter {
            (self == .all || self == Self.kind(of: $0)) &&
            (query.isEmpty || String($0.path.dropFirst(prefix)).localizedStandardContains(query))
        }
    }
}

struct FolderChangesView: View {
    @EnvironmentObject private var store: Store
    let comparison: FolderChanges
    @State private var nested = true
    @State private var fileFilter = FileChangeFilter.all
    @State private var filter = FolderChanges.Filter.all
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            toolbar
            heading
            if nested, let deep = comparison.deep {
                fileResults(deep)
            } else {
                topLevelResults
            }
            Text("Moves and renames can appear as two changes. On-disk size changes don’t measure free space recovered.")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 20))
        .foregroundStyle(.white).padding(.trailing, 16).padding(.vertical, 18)
    }

    private var toolbar: some View {
        HStack(spacing: 18) {
            Button { store.showingFolderChanges = false } label: {
                Label("Back to Map", systemImage: "chevron.left")
            }.buttonStyle(.plain)
            if comparison.root == store.layout.home {
                Button { store.showTool(.detective) } label: {
                    Label("Space Detective", systemImage: MacTool.detective.symbol)
                }.buttonStyle(.plain).foregroundStyle(.cyan)
            }
            Spacer()
            Label("Read-only", systemImage: "lock.fill").foregroundStyle(.secondary)
            Button { store.scan(compareFolder: true) } label: {
                Label("Rescan & Compare", systemImage: "arrow.clockwise")
            }.controlSize(.large)
                .help("Compare a fresh scan with the current map. This replaces the previous comparison.")
        }
    }

    private var heading: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What changed?").font(.title.bold())
                Text(comparison.root).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Text("This session  ·  \(stamp(comparison.since)) → \(stamp(comparison.until))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if comparison.deep != nil {
                Picker("Scope", selection: $nested) {
                    Text("Nested files").tag(true)
                    Text("Top level").tag(false)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    .onChange(of: nested) { search = "" }
            }
        }
    }

    private func fileResults(_ deep: DeepChanges) -> some View {
        let rows = fileFilter.results(in: deep.rows, root: comparison.root, matching: search)
        let net = deep.growth - deep.reduction
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                metric("Changed files", deep.count.formatted(), "doc.on.doc.fill", .cyan)
                metric("New or larger", bytes(deep.growth), "arrow.up.right.circle.fill", .orange)
                metric("Smaller or absent", bytes(deep.reduction), "arrow.down.right.circle.fill", .mint)
                metric("Net file change", net == 0 ? bytes(0) : ScanComparison.label(net), "sum", .white)
            }
            .padding(14).background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
            .help("Totals include all measured file changes before filtering, excluding folder sizes.")
            HStack(spacing: 14) {
                Picker("File changes", selection: $fileFilter) {
                    ForEach(FileChangeFilter.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                searchField("Find a file or path", count: rows.count)
            }
            Text("\(deep.traversedEntries.formatted()) entries examined across both maps")
                .font(.callout).foregroundStyle(.secondary)
            if deep.incomplete {
                Label("Partial comparison. Some paths were unreadable, linked, online-only or otherwise incomparable.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.yellow).font(.callout)
            }
            if deep.count > deep.rows.count {
                Text("Search and filters cover the \(deep.rows.count.formatted()) largest changes. Totals include all \(deep.count.formatted()).")
                    .font(.callout).foregroundStyle(.secondary)
            }
            changes(rows, unfiltered: deep.rows.count, incomplete: deep.incomplete, files: true)
                .id(fileFilter)
        }
    }

    private func metric(_ label: String, _ value: String, _ symbol: String, _ tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(tint)
                .frame(width: 32, height: 32).background(tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.callout).foregroundStyle(.secondary)
                Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var topLevelResults: some View {
        let rows = comparison.filtered(filter, matching: search)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Picker("Changes", selection: $filter) {
                    ForEach(FolderChanges.Filter.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                searchField("Find a file or folder", count: rows.count)
            }
            if comparison.totalChanges > comparison.rows.count {
                Text("Search and filters cover the \(comparison.rows.count.formatted()) largest of \(comparison.totalChanges.formatted()) changes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if comparison.incomplete {
                Label("Some locations could not be compared. Partial scans omit new and missing paths.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.yellow).font(.callout)
            }
            changes(rows, unfiltered: comparison.rows.count, incomplete: comparison.incomplete, files: false)
                .id(filter)
        }
    }

    @ViewBuilder private func searchField(_ prompt: String, count: Int) -> some View {
        TextField(prompt, text: $search).textFieldStyle(.roundedBorder)
        Text(countLabel(count, "result")).font(.callout).monospacedDigit().fixedSize()
    }

    @ViewBuilder private func changes(_ results: [FolderChanges.Change], unfiltered: Int, incomplete: Bool, files: Bool) -> some View {
        if results.isEmpty {
            let noData = unfiltered == 0
            let hint = incomplete ? "Try comparing a smaller, accessible folder." : "Rescan after a download or a large export."
            ContentUnavailableView(noData ? "No measurable changes" : "No matching changes",
                systemImage: "equal.circle",
                description: Text(noData ? hint : "Try another filter or search."))
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(results) { item in changeRow(item, files: files) }
                }
            }.id(search)
        }
    }

    private func stamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .standard)
    }

    private func measurements(_ item: FolderChanges.Change, files: Bool) -> String {
        if files, item.previous == nil, let current = item.current { return "Now \(bytes(current))" }
        if files, item.current == nil, let previous = item.previous { return "Was \(bytes(previous))" }
        return "\(item.previous.map(bytes) ?? "New path") → \(item.current.map(bytes) ?? "No longer here")"
    }

    private func changeRow(_ item: FolderChanges.Change, files: Bool) -> some View {
        let kind = FileChangeFilter.kind(of: item)
        let tint: Color = item.delta > 0 ? .orange : .mint
        let sizes = measurements(item, files: files)
        return HStack(spacing: 14) {
            Image(systemName: item.directory ? "folder.fill" : "doc.fill")
                .foregroundStyle(item.directory ? Color.cyan : Color.white).font(.title2).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).bold().lineLimit(1).truncationMode(.middle)
                if files {
                    let relative = String(item.path.dropFirst(comparison.root.count + 1))
                    let parent = (relative as NSString).deletingLastPathComponent
                    Text(parent.isEmpty ? "Top level" : parent)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                } else {
                    Text(sizes).font(.callout).foregroundStyle(.secondary)
                }
            }.help(item.path)
            Spacer(minLength: 4)
            if files {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(kind.rawValue).font(.callout.bold()).foregroundStyle(tint)
                    Text(sizes).font(.callout).foregroundStyle(.secondary)
                }.fixedSize()
            }
            Text(item.delta == 0 ? kind.rawValue : ScanComparison.label(item.delta))
                .font(.headline).monospacedDigit().foregroundStyle(tint)
                .frame(minWidth: 84, alignment: .trailing).fixedSize()
            Button { store.reveal(item.path) } label: { Image(systemName: "magnifyingglass") }
                .disabled(item.current == nil).help("Show in Finder").accessibilityLabel("Show \(item.name) in Finder")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }
}
