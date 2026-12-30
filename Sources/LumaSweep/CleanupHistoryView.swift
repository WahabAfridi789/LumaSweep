import SwiftUI

struct CleanupHistoryView: View {
    @EnvironmentObject private var store: Store
    let sample: Bool
    @State private var page: CleanupHistory.Page?
    @State private var index = 0
    @State private var refresh = UUID()
    @State private var chosen = Set<UUID>()
    @State private var review = false
    @State private var clearing = false
    @State private var notice = ""
    @State private var loading = false

    private var rows: [CleanupHistoryRow] { sample ? Self.examples : page?.rows ?? [] }
    private var available: [CleanupHistoryRow] { rows.filter { $0.state == .available } }
    private var selected: [CleanupReceipt] {
        available.filter { sample ? $0.id == available.first?.id : chosen.contains($0.id) }.map(\.receipt)
    }
    private var disabled: Bool { sample || store.layout != .current || store.toolBusy || loading }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Cleanup History").font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("Undo recent moves while the files are still in Trash.").foregroundStyle(.secondary)
                }
                Spacer()
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(disabled).accessibilityLabel("Refresh history")
                Button("Open Trash") {
                    if !NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: store.layout.home + "/.Trash") {
                        notice = "Open Trash from the Dock to inspect your files."
                    }
                }.controlSize(.large).disabled(disabled)
            }
            HStack(spacing: 13) {
                Image(systemName: "arrow.uturn.backward.circle.fill").font(.system(size: 32)).foregroundStyle(.mint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Only unchanged files can return to their original folders.").font(.headline)
                    Text("For apps, folders or restricted Trash access, open Trash in Finder, Control-click an item and choose Put Back if available. Emptied items can’t be recovered here.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            if page?.incomplete == true {
                Label("Some moves couldn’t be recorded. Check Trash in Finder.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.yellow)
            }
            if !notice.isEmpty { Text(notice).font(.callout).foregroundStyle(.mint) }
            if loading || store.toolBusy {
                ProgressView(loading ? "Checking history…" : "Updating history…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if rows.isEmpty {
                ContentUnavailableView("No cleanup records", systemImage: "clock.arrow.circlepath",
                    description: Text("Successful moves to Trash from this version of LumaSweep appear here."))
            } else {
                records
                HStack {
                    Button("Select Ready Files") { chosen = Set(available.map(\.id)) }
                        .disabled(disabled || available.isEmpty).help("Select ready files on this page")
                    Button("Deselect") { chosen.removeAll() }.disabled(disabled || chosen.isEmpty)
                    Spacer()
                    Text("\(selected.count) selected").monospacedDigit().foregroundStyle(.secondary)
                    Button("Review Restore…") { review = true }.buttonStyle(.borderedProminent)
                        .controlSize(.large).disabled(disabled || selected.isEmpty)
                }
            }
            Divider()
            HStack {
                Label("Last 50,000 paths and sizes stored on this Mac", systemImage: "lock.fill")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if index > 0 || page?.more == true {
                    Button("Newer") { reload(at: index - 1) }.disabled(disabled || index == 0)
                    Text("Page \(index+1)").monospacedDigit()
                    Button("Older") { reload(at: index + 1) }.disabled(disabled || page?.more != true)
                }
                Button("Clear History…") { clearing = true }.disabled(disabled || rows.isEmpty)
            }
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: refresh) { await load() }
        .sheet(isPresented: $review) { reviewSheet }
        .alert("Clear all cleanup history?", isPresented: $clearing) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive) { change(clear: true) }
        } message: {
            Text("This removes all saved cleanup paths and in-app undo records. Files in Trash stay where they are.")
        }
    }

    private var records: some View {
        let items = rows
        return ScrollView {
            LazyVStack(spacing: 7) {
                ForEach(Array(items.enumerated()), id: \.element.id) { offset, row in
                    if offset == 0 || items[offset-1].receipt.batch != row.receipt.batch {
                        HStack {
                            Text(row.receipt.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.headline)
                            Spacer()
                            let ids = available.filter { $0.receipt.batch == row.receipt.batch }.map(\.id)
                            if ids.count > 1 {
                                Button("Select \(ids.count) ready") { chosen.formUnion(ids) }.disabled(disabled)
                            }
                        }.padding(.vertical, 4)
                    }
                    record(row)
                }
            }
        }
    }

    private func record(_ row: CleanupHistoryRow) -> some View {
        let item = row.receipt
        return HStack(spacing: 12) {
            Toggle(item.name, isOn: Binding(get: {
                sample ? row.id == available.first?.id : chosen.contains(row.id)
            }, set: { enabled in
                if enabled { chosen.insert(row.id) } else { chosen.remove(row.id) }
            })).toggleStyle(.checkbox).labelsHidden().disabled(disabled || row.state != .available)
            Image(systemName: item.folder ? "folder.fill" : "doc.fill").foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle)
                if let name = item.trashName, name != item.name, row.state != .restored {
                    Text("In Trash as \(name)").font(.caption).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Text(item.original).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle).help(item.original).textSelection(.enabled)
            }
            Spacer()
            Text(bytes(item.size)).monospacedDigit()
            Text(row.state.rawValue).font(.callout.weight(.medium))
                .foregroundStyle(row.state == .available ? Color.mint : .white.opacity(0.7))
                .frame(width: 130, alignment: .trailing)
        }.padding(12).background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }

    private var reviewSheet: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(selected.count == 1 ? "Restore this file?" : "Restore \(selected.count) files?").font(.title2.bold())
            Text("Review each destination. LumaSweep checks again before moving files and skips changed items, inaccessible folders and conflicts.")
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(selected) { item in
                        Text(item.original).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Divider()
                    }
                }
            }.frame(maxHeight: 240)
            HStack {
                Spacer()
                Button("Cancel") { review = false }.keyboardShortcut(.cancelAction)
                Button(selected.count == 1 ? "Restore File" : "Restore Files") { review = false; change(clear: false) }.buttonStyle(.borderedProminent)
                    .disabled(disabled || selected.isEmpty)
            }
        }.padding(24).frame(width: 520)
    }

    private func reload(at newIndex: Int? = nil) {
        if let newIndex { index = newIndex }
        chosen.removeAll()
        refresh = UUID()
    }

    @MainActor private func load() async {
        guard !sample, store.layout == .current else { return }
        loading = true
        let number = index, excluded = store.selection.exclusions
        let task = Task.detached(priority: .utility) { try CleanupHistory.shared.page(number, excluded: excluded) }
        let result = await withTaskCancellationHandler(operation: { await task.result }, onCancel: { task.cancel() })
        guard !Task.isCancelled else { return }
        loading = false
        switch result {
        case .success(let loaded): page = loaded
        case .failure(let error): page = nil; notice = error.localizedDescription
        }
    }

    @MainActor private func change(clear: Bool) {
        guard !disabled, store.canNavigate else { return }
        let selection = selected, excluded = store.selection.exclusions
        store.toolBusy = true
        Task {
            defer { store.toolBusy = false }
            do {
                let count = try await Task.detached(priority: .userInitiated) {
                    if clear { try CleanupHistory.shared.clear(); return 0 }
                    return try CleanupHistory.shared.restore(selection, confirmed: true, excluded: excluded)
                }.value
                if count > 0 { store.reconcileToolChange() }
                notice = clear ? "History cleared. Trash is unchanged." :
                    "Restored \(count) of \(selection.count) files. \(selection.count - count) skipped."
                store.record(notice)
            } catch { notice = error.localizedDescription }
            reload(at: clear ? 0 : index)
        }
    }

    private static let examples: [CleanupHistoryRow] = {
        let first = UUID(), second = UUID()
        func example(_ batch: UUID, _ path: String, _ bytes: Int64, _ state: CleanupHistoryRow.State, folder: Bool = false) -> CleanupHistoryRow {
            let receipt = CleanupReceipt(id: UUID(), batch: batch, date: Date().addingTimeInterval(batch == first ? -900 : -86400),
                                         original: "/Users/demo/" + path, parent: nil, size: bytes,
                                         folder: folder, trashName: nil, stamp: nil)
            return CleanupHistoryRow(receipt: receipt, state: state)
        }
        return [
            example(first, "Downloads/Studio export.mov", 1_820_000_000, .available),
            example(first, "Downloads/Design kit.zip", 453_000_000, .available),
            example(first, "Downloads/Project brief.pdf", 3_800_000, .conflict),
            example(second, "Developer/Studio/node_modules", 610_000_000, .finder, folder: true),
            example(second, "Developer/Studio/.next", 245_000_000, .finder, folder: true)
        ]
    }()
}
