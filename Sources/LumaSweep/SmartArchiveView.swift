import SwiftUI

struct SmartArchiveView: View {
    @EnvironmentObject var store: Store
    var sample = false
    @State private var catalog: [ArchiveRecord] = []
    @State private var query = ""
    @State private var receipt: ArchiveReceipt?
    @State private var request: Action?
    @State private var notice = ""
    @State private var job: Task<Void, Never>?

    private enum Action: Identifiable {
        case copy(ArchiveSource, String), restore(ArchiveRecord), move(ArchiveReceipt), forget(ArchiveRecord)
        var id: String { title }
        var title: String {
            switch self {
            case .copy: return "Copy to external drive?"
            case .restore: return "Restore to the original location?"
            case .move: return "Move the original to Trash?"
            case .forget: return "Forget this archive entry?"
            }
        }
        var explanation: String {
            switch self {
            case let .copy(source, folder):
                return "\(source.path)\n→ \(folder)\n\nThe original stays in place. The local index saves both paths, size, date, drive ID and a checksum."
            case let .restore(record):
                return "\(record.copy)\n→ \(record.original)\n\nThe archived copy stays on the drive. Existing files are never replaced."
            case let .move(receipt):
                return "\(receipt.record.original)\n\nKeep a separate backup. Review the copy at \(receipt.record.copy) before proceeding. Both files will be verified again."
            case let .forget(record):
                return "Remove \(record.copy) from this Mac’s index. Both files stay in place. You’ll need Finder to locate this copy later."
            }
        }
    }

    private var records: [ArchiveRecord] {
        guard sample else { return catalog }
        return ["Launch reel.mov", "Interviews.zip", "Voice tracks.wav"].enumerated().map { index, name in
            ArchiveRecord(id: UUID(), original: "/Users/Sam/Movies/" + name, parent: 0,
                          folder: "/Volumes/Studio SSD/Exports", volume: "", size: [8_400_000_000,3_000_000_000,810_000_000][index],
                          digest: Data(), saved: Date(timeIntervalSince1970: 1_790_611_200))
        }
    }

    var body: some View {
        let choices = records.filter {
            query.isEmpty || $0.original.localizedStandardContains(query) || $0.folder.localizedStandardContains(query)
        }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "externaldrive.badge.checkmark").font(.system(size: 30)).foregroundStyle(.mint)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Smart Archive").font(.title.bold())
                    Text("Copy a local file to an external drive and verify its contents.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Choose File…") { pickFile() }.buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(job != nil || sample)
            }
            if job != nil {
                HStack { ProgressView().controlSize(.small); Text(notice); Spacer(); Button("Stop") { job?.cancel() } }
            } else if !notice.isEmpty {
                Text(notice).foregroundStyle(.mint).lineLimit(2).help(notice)
            }
            if let receipt {
                HStack {
                    Label(receipt.record.name, systemImage: "checkmark.seal.fill").lineLimit(1)
                    Spacer()
                    Button("Show Copy") { store.reveal(receipt.record.copy) }
                    Button("Keep Original") { self.receipt = nil }
                    Button("Trash Original…") { request = .move(receipt) }
                }.padding(12).background(.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .disabled(job != nil)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if receipt == nil {
                        recommendations
                    }
                    HStack {
                        Text("Archive index").font(.title3.bold())
                        Text(choices.count.formatted()).foregroundStyle(.secondary)
                        Spacer()
                        TextField("Search by file or drive", text: $query)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 230)
                    }
                    if choices.isEmpty {
                        Text(catalog.isEmpty ? "Verified copies appear here. Reconnect the same drive to restore." : "No matching copies.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 25)
                    }
                    LazyVStack(spacing: 8) {
                        ForEach(choices) { record in
                            HStack(spacing: 12) {
                                Image(systemName: "doc.badge.clock").font(.title2).foregroundStyle(.cyan)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(record.name).font(.headline).lineLimit(1)
                                    Text(record.folder).foregroundStyle(.secondary).font(.callout).lineLimit(1).truncationMode(.middle)
                                }.help(record.original)
                                Spacer()
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(bytes(record.size)).monospacedDigit()
                                    Text(record.saved, style: .date).foregroundStyle(.secondary).font(.caption)
                                }
                                Button("Restore…") { request = .restore(record) }
                                Menu {
                                    Button("Show in Finder") { store.reveal(record.copy) }
                                    Button("Forget Entry…") { request = .forget(record) }
                                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 32)
                                    .accessibilityLabel("More actions for " + record.name)
                            }.padding(13).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
            }.disabled(job != nil || sample)
            Label("Paths and checksums stay in a local index. Forgetting an entry keeps both files.", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { if !sample { catalog = ArchiveRecord.load(from: store.preferences) } }
        .onDisappear { job?.cancel() }
        .alert(item: $request) { action in
            let primary: Alert.Button
            switch action {
            case .move: primary = .destructive(Text("Move to Trash")) { execute(action) }
            case .forget: primary = .destructive(Text("Forget Entry")) { execute(action) }
            case .restore: primary = .default(Text("Restore")) { execute(action) }
            case .copy: primary = .default(Text("Copy & Verify")) { execute(action) }
            }
            return Alert(title: Text(action.title), message: Text(action.explanation), primaryButton: primary, secondaryButton: .cancel())
        }
    }

    private var recommendations: some View {
        let candidates = (store.report?.items ?? []).lazy.filter {
            [.large, .old, .both].contains($0.kind) && !store.selection.exclusions.contains($0.path)
        }.prefix(3)
        return VStack(alignment: .leading, spacing: 9) {
            Text("Large or older files").font(.headline)
            if sample {
                HStack {
                    Text("Winter shoot.mov   ·   6.2 GB").foregroundStyle(.secondary)
                    Spacer()
                    Button("Archive…") {}
                }
            } else if candidates.isEmpty {
                Text("Scan a personal folder in My Clutter for suggestions, or choose a file above. Age is based on modification time.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(candidates)) { item in
                    HStack {
                        Text(item.name).lineLimit(1).help(item.path)
                        Spacer()
                        Text(bytes(item.size)).foregroundStyle(.secondary)
                        Button("Archive…") { pickDrive(for: item.path, expected: item.stamp) }
                    }
                }
            }
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(.cyan.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.resolvesAliases = false
        panel.message = "Choose one local personal file outside projects and cloud folders."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pickDrive(for: url.path)
    }

    private func pickDrive(for file: String, expected: Fingerprint? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.resolvesAliases = false
        panel.message = "Choose a destination folder on an external drive."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run("Checking source…") { engine in
            let source = try engine.prepare(file)
            guard expected == nil || source.stamp == expected else { throw SweepError("The suggested file changed. Scan again.") }
            return source
        } success: { source in
            notice = ""
            request = .copy(source, url.path)
        }
    }

    private func execute(_ action: Action) {
        switch action {
        case let .copy(source, folder):
            run("Copying and verifying \(bytes(source.stamp.size))…") {
                try $0.archive(source, folder: folder)
            } success: { value in
                let next = [value.record] + catalog
                try ArchiveRecord.save(next, to: store.preferences)
                catalog = next
                receipt = value
                notice = "Verified copy. The original is still on your Mac."
                store.record("Archived and verified one file")
            }
        case let .restore(record):
            run("Verifying and restoring…") { try $0.restore(record) } success: {
                notice = "Restored to \(record.original)"
                store.record("Restored one archived file")
                store.reconcileToolChange()
            }
        case let .move(value):
            run("Verifying both files again…") { try $0.trashOriginal(value, confirmed: true) } success: {
                receipt = nil
                notice = "Moved the original to Trash. The external copy is unchanged."
                store.record("Moved one archived original to Trash")
                store.reconcileToolChange()
            }
        case let .forget(record):
            let next = catalog.filter { $0.id != record.id }
            do {
                try ArchiveRecord.save(next, to: store.preferences)
                catalog = next
                if receipt?.record.id == record.id { receipt = nil }
                notice = "Removed the entry from this Mac’s index."
            } catch { store.error = error.localizedDescription }
        }
    }

    private func run<T>(_ label: String, work: @escaping (SmartArchive) throws -> T,
                        success: @escaping (T) throws -> Void) {
        guard !sample, job == nil, store.canNavigate else { return }
        let engine = SmartArchive(layout: store.layout, excluded: store.selection.exclusions)
        store.toolBusy = true
        notice = label
        job = Task { @MainActor in
            defer { store.toolBusy = false; job = nil }
            let operation = Task.detached(priority: .utility) { try work(engine) }
            do {
                let value = try await withTaskCancellationHandler { try await operation.value } onCancel: { operation.cancel() }
                try success(value)
            } catch is CancellationError { notice = "Stopped." }
            catch { notice = ""; store.error = error.localizedDescription }
        }
    }
}
