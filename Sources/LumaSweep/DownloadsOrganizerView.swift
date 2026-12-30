import SwiftUI

private extension DownloadCategory {
    var symbol: String {
        switch self {
        case .installers: return "shippingbox.fill"
        case .duplicates: return "square.on.square"
        case .videos: return "film.fill"
        case .screenshots: return "camera.viewfinder"
        case .documents: return "doc.text.fill"
        case .archives: return "doc.zipper"
        case .incomplete: return "arrow.down.circle.dotted"
        }
    }
    var tint: Color {
        switch self {
        case .installers: return .orange
        case .duplicates: return .mint
        case .videos: return .pink
        case .screenshots: return .purple
        case .documents: return .cyan
        case .archives: return .yellow
        case .incomplete: return .secondary
        }
    }
    var explanation: String {
        switch self {
        case .installers: return "Installer last modified at least 7 days ago. Check whether you still need it."
        case .duplicates: return "Verified byte for byte. Names and metadata can differ."
        case .videos: return "Video of 100 MB or more. Archive a verified copy on an external drive."
        case .screenshots: return "Identified by the screenshot filename and image format."
        case .documents: return "Review this document in Finder before deciding where it belongs."
        case .archives: return "Compressed file. Its contents haven’t been extracted."
        case .incomplete: return "Download may be in progress. Finish or cancel it in the app that started it."
        }
    }
}

struct DownloadsOrganizerView: View {
    @EnvironmentObject private var store: Store
    var sample = false
    @State private var result: DownloadsOrganizer.Scan?
    @State private var filter: DownloadCategory?
    @State private var query = ""
    @State private var selection: String?
    @State private var request: Request?
    @State private var notice = ""
    @State private var job: Task<Void, Never>?

    private struct Request: Identifiable {
        let item: DownloadItem
        let action: DownloadsOrganizer.Action
        var id: String { item.id }
        var title: String {
            switch action {
            case .organize: return "Move to \(item.category.folder)?"
            case .archive: return "Copy to external drive?"
            case .trash: return "Move this download to Trash?"
            }
        }
        var details: String {
            let source = item.file.path + "\n" + bytes(item.file.size)
            switch action {
            case .organize:
                return source + "\n\nMove to \(item.destination)\n\nExisting files are never replaced."
            case .archive(let folder):
                return source + "\n\nCopy to \(folder)/\(item.file.name)\n\nThe original stays here. Smart Archive saves the paths, size, date, drive ID and checksum locally."
            case .trash:
                let kept = item.file.match.map { "\n\nKept original\n" + $0.anchor } ?? ""
                return source + kept + "\n\nCheck that you’ve reviewed this file. Emptying Trash permanently deletes it."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 32)).foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Downloads Organizer").font(.title.bold())
                    Text("Review local downloads one at a time. Subfolders stay untouched.").foregroundStyle(.secondary)
                }
                Spacer()
                if let job {
                    ProgressView().controlSize(.small)
                    Button("Stop") { job.cancel() }
                } else {
                    Button(result == nil && !sample ? "Review Downloads" : "Review Again") { scan() }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(sample)
                }
            }
            if !notice.isEmpty { Text(notice).foregroundStyle(.mint).lineLimit(2).help(notice) }
            if let data = sample ? DownloadsOrganizer.Scan.sample : result {
                results(data).disabled(job != nil)
            } else {
                ContentUnavailableView("What’s in Downloads?", systemImage: "tray.full",
                    description: Text("Find old installers, exact copies, large videos, screenshots, documents and archives. Incomplete downloads stay locked."))
            }
            Label("Review uses file dates and local byte comparisons. No automatic moves or deletions.", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onDisappear { job?.cancel() }
            .alert(item: $request) { value in
                let confirm: Alert.Button
                switch value.action {
                case .organize: confirm = .default(Text("Move")) { perform(value) }
                case .archive: confirm = .default(Text("Copy & Verify")) { perform(value) }
                case .trash: confirm = .destructive(Text("Move to Trash")) { perform(value) }
                }
                return Alert(title: Text(value.title), message: Text(value.details),
                             primaryButton: confirm, secondaryButton: .cancel())
            }
    }

    private func results(_ data: DownloadsOrganizer.Scan) -> some View {
        let shown = filter == nil && query.isEmpty ? data.files : data.files.filter { item in
            (filter == nil || item.category == filter) && (query.isEmpty || item.file.name.localizedStandardContains(query))
        }
        let focus = shown.first(where: { $0.id == selection }) ?? shown.first
        let locked = shown.lazy.filter(\.locked).count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Category", selection: $filter) {
                    Text("All categories").tag(nil as DownloadCategory?)
                    ForEach(DownloadCategory.allCases, id: \.self) { category in
                        Text(category.rawValue).tag(Optional(category))
                    }
                }.labelsHidden().frame(width: 165)
                Text("\(countLabel(shown.count, "item")) · \(locked) locked").foregroundStyle(.secondary)
                Spacer()
                TextField("Search downloads", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 210)
            }
            if data.limited || data.issues > 0 {
                Text((data.limited ? "Limited to 5,000 downloads. " : "") +
                     (data.issues > 0 ? "\(countLabel(data.issues, "check")) couldn’t finish." : ""))
                    .foregroundStyle(.orange)
            }
            if let focus {
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(shown) { item in row(item, active: focus.id == item.id) }
                        }
                    }
                    detail(focus)
                }
            } else {
                ContentUnavailableView(data.files.isEmpty ? "No matching downloads" : "No results",
                    systemImage: "tray", description: Text(data.files.isEmpty ?
                        "New files are given two minutes to finish. Hidden files, links and protected items are skipped." : "Try a different category or search."))
            }
        }
    }

    private func row(_ item: DownloadItem, active: Bool) -> some View {
        Button { selection = item.id } label: {
            HStack(spacing: 12) {
                Image(systemName: item.category.symbol).font(.title2).foregroundStyle(item.category.tint)
                    .frame(width: 36, height: 36).background(item.category.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.file.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(item.file.match?.keep == true ? "Kept original" : item.category.rawValue)
                        .foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                if item.locked { Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityLabel("Locked") }
                if !item.file.stamp.directory { Text(bytes(item.file.size)).monospacedDigit().fixedSize() }
            }.padding(11).contentShape(Rectangle())
                .background(.white.opacity(active ? 0.17 : 0.06), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.cyan.opacity(active ? 0.6 : 0)))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : []).help(item.id)
    }

    private func detail(_ item: DownloadItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                DownloadPreview(item: item, sample: sample).id(item.id)
                Text(item.file.name).font(.title3.bold()).lineLimit(2).truncationMode(.middle).help(item.id)
                Text(item.file.stamp.date, format: .dateTime.month().day().year().hour().minute())
                    .font(.callout).foregroundStyle(.secondary)
                Text(item.category.explanation).fixedSize(horizontal: false, vertical: true)
                if let match = item.file.match {
                    Label(match.keep ? "Kept as the original" : "Keeping " + (match.anchor as NSString).lastPathComponent,
                          systemImage: "shield.fill").foregroundStyle(.mint).help(match.anchor)
                }
                if !item.locked {
                    Divider()
                    Button("Move to \(item.category.folder)…") { request = Request(item: item, action: .organize) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    HStack {
                        Button("Archive…") { chooseDrive(item) }
                        Button("Move to Trash…") { request = Request(item: item, action: .trash) }
                    }
                }
                Button("Show in Finder") { store.reveal(item.id) }.buttonStyle(.link)
            }.disabled(sample).frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }.frame(width: 294).background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
    }

    private func chooseDrive(_ item: DownloadItem) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.resolvesAliases = false
        panel.message = "Choose a folder on a local external drive."
        if panel.runModal() == .OK, let url = panel.url { request = Request(item: item, action: .archive(url.path)) }
    }

    private func scan() {
        run("Checking Downloads and verifying exact copies…") { try $0.scan() } success: {
            result = $0
            selection = nil
            query = ""
            filter = nil
            notice = ""
        }
    }

    private func perform(_ request: Request) {
        run("Checking \(request.item.file.name)…") {
            try $0.perform(request.action, on: request.item, confirmed: true)
        } success: { record in
            if let record {
                try ArchiveRecord.save([record] + ArchiveRecord.load(from: store.preferences), to: store.preferences)
                notice = "Verified copy saved in Smart Archive. The original remains in Downloads."
            } else {
                result?.files.removeAll { $0.id == request.item.id }
                store.reconcileToolChange()
                if case .trash = request.action { notice = "Moved one download to Trash." }
                else { notice = "Moved one file to Downloads/\(request.item.category.folder)." }
            }
            store.record(notice)
        }
    }

    private func run<T>(_ status: String, work: @escaping (DownloadsOrganizer) throws -> T,
                        success: @escaping (T) throws -> Void) {
        guard !sample, job == nil, store.canNavigate else { return }
        let organizer = DownloadsOrganizer(layout: store.layout, excluded: store.selection.exclusions)
        store.toolBusy = true
        notice = status
        job = Task { @MainActor in
            defer { job = nil; store.toolBusy = false }
            let operation = Task.detached(priority: .utility) { try work(organizer) }
            do {
                let value = try await withTaskCancellationHandler { try await operation.value } onCancel: { operation.cancel() }
                try success(value)
            } catch is CancellationError { notice = "Stopped." }
            catch { notice = ""; store.error = error.localizedDescription }
        }
    }
}

private struct DownloadPreview: View {
    let item: DownloadItem
    let sample: Bool
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
            } else {
                Image(systemName: item.category.symbol).font(.system(size: 44)).foregroundStyle(item.category.tint)
            }
        }.frame(maxWidth: .infinity).frame(height: 95)
            .background(item.category.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            .task(id: item.file) {
                image = nil
                guard !sample, item.category != .incomplete, item.file.size <= 8_000_000,
                      CheckedRead.isPicture(item.id) else { return }
                image = await ThumbnailPool.shared.load(item.file, pixels: 480)
            }
    }
}
