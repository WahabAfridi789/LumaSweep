import SwiftUI

struct FolderChangesView: View {
    @EnvironmentObject private var store: Store
    let comparison: FolderChanges
    @State private var filter = FolderChanges.Filter.all
    @State private var search = ""

    var body: some View {
        let results = comparison.filtered(filter, matching: search)
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Button { store.showingFolderChanges = false } label: {
                    Label("Back to Map", systemImage: "chevron.left")
                }.buttonStyle(.plain)
                Spacer()
                Label("Read-only", systemImage: "lock.fill").foregroundStyle(.secondary)
                Button { store.scan(compareFolder: true) } label: {
                    Label("Rescan & Compare", systemImage: "arrow.clockwise")
                }.controlSize(.large).disabled(comparison.tooLarge)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("What changed?").font(.largeTitle.bold())
                Text(comparison.root).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Text("On disk  ·  \(stamp(comparison.since)) → \(stamp(comparison.until))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if comparison.tooLarge {
                ContentUnavailableView("Choose a smaller folder", systemImage: "folder.badge.questionmark",
                    description: Text("This folder has more than 10,000 direct entries. Map a subfolder to compare its contents."))
            } else {
                HStack(spacing: 18) {
                    Picker("Changes", selection: $filter) {
                        ForEach(FolderChanges.Filter.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    TextField("Find a file or folder", text: $search).textFieldStyle(.roundedBorder)
                    Text(countLabel(results.count, "result")).font(.callout).monospacedDigit()
                }
                if comparison.incomplete {
                    Label("Some locations could not be compared. Partial scans omit new and missing paths.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.yellow).font(.callout)
                }
                if results.isEmpty {
                    ContentUnavailableView(comparison.rows.isEmpty ? "No measurable changes" : "No matching changes",
                        systemImage: "equal.circle",
                        description: Text(comparison.rows.isEmpty ? "Rescan after a download or a large export." : "Try another filter or search."))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(results) { item in changeRow(item) }
                        }
                    }.id(filter.rawValue + search)
                }
            }
            Text("Compares direct entries by path. A rename can appear as two changes. Changes in size don’t measure recovered space.")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 20))
        .foregroundStyle(.white).padding(.trailing, 16).padding(.vertical, 18)
    }

    private func stamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .standard)
    }

    private func changeRow(_ item: FolderChanges.Change) -> some View {
        HStack(spacing: 15) {
            Image(systemName: item.directory ? "folder.fill" : "doc.fill")
                .foregroundStyle(item.directory ? Color.cyan : Color.white).font(.title2).frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).bold().lineLimit(1).truncationMode(.middle).help(item.path)
                Text("\(item.previous.map(bytes) ?? "New path") → \(item.current.map(bytes) ?? "No longer here")")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text(item.delta == 0 ? (item.current == nil ? "Gone" : "New") : ScanComparison.label(item.delta))
                .font(.headline).monospacedDigit()
                .foregroundStyle(item.delta > 0 ? Color.orange : Color.mint)
            Button { store.reveal(item.path) } label: { Image(systemName: "magnifyingglass") }
                .disabled(item.current == nil).help("Show in Finder").accessibilityLabel("Show \(item.name) in Finder")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }
}
