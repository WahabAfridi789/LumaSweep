import SwiftUI

extension Array where Element == Notice {
    func matchingIssues(_ text: String) throws -> [Notice] {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return self }
        var matches = [Notice]()
        for (index, issue) in enumerated() {
            if index % 64 == 0 { try Task.checkCancellation() }
            if issue.path.localizedStandardContains(term) || issue.message.localizedStandardContains(term) {
                matches.append(issue)
            }
        }
        return matches
    }
}

struct SheetView: View {
    @EnvironmentObject var store: Store
    let which: Panel
    @State private var personal = false
    @State private var issueSearch = ""
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            switch which {
            case .confirm: confirm
            case .receipt: receipt
            case .errors: warnings
            default: help
            }
            Divider()
            HStack {
                Spacer()
                Button(which == .confirm ? "Cancel" : "Done") { store.panel = nil }
                    .keyboardShortcut(.cancelAction)
                if which == .confirm {
                    Button("Move \(store.pending.items.count) to Trash", role:.destructive) { store.confirm(personal: personal) }
                        .buttonStyle(.borderedProminent).tint(.red)
                        .disabled(store.pending.personalCount > 0 && !personal)
                }
            }.controlSize(.large)
        }
        .padding(26).frame(width:655,height:560)
    }

    var confirm: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Review before moving to Trash").font(.title.bold())
            Text("\(countLabel(store.pending.items.count, "file"))  ·  \(bytes(store.pending.logicalSize)) total  ·  Up to \(bytes(store.pending.estimate)) after emptying Trash")
                .fontWeight(.semibold)
            Text("Quit affected apps and stop builds first. Caches may include offline data. Cancel to revise. LumaSweep never empties Trash.")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    ForEach(store.pending.items) { file in
                        details(file)
                        Divider()
                    }
                }
            }.frame(maxHeight:.infinity)
            if store.pending.personalCount > 0 {
                Toggle("I approve moving my personal selection to Trash (\(countLabel(store.pending.personalCount, "file"))).", isOn:$personal)
                    .toggleStyle(.checkbox).fontWeight(.semibold)
            }
        }
    }
    func details(_ entry: Entry) -> some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(entry.kind.rawValue).bold().foregroundStyle(entry.kind.personal ? Color.orange : Color.primary)
                Spacer()
                Text(bytes(entry.size))
            }
            Text(entry.path).font(.system(size:12,design:.monospaced)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            Text(entry.reason).font(.caption).foregroundStyle(.secondary)
        }
    }
    func problem(_ issue: Notice) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(issue.path).font(.system(size:12,design:.monospaced)).textSelection(.enabled)
            Text(issue.message).foregroundStyle(.orange)
            Divider()
        }.fixedSize(horizontal:false,vertical:true)
    }
    @ViewBuilder var receipt: some View {
        if let result = store.outcome {
            Text(result.stopped ? "Cleanup stopped" : "Cleanup summary").font(.title.bold())
            Text("\(result.moved.count) moved to Trash  ·  \(result.failures.count) failed  ·  \(bytes(result.moved.reduce(0){$0 + $1.size})) moved")
            Text("Review Trash in Finder before emptying it. Use Put Back where available or drag files to the original paths below. Scan again to refresh results.")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    ForEach(result.failures) { issue in problem(issue) }
                    ForEach(result.moved) { entry in details(entry); Divider() }
                }
            }
        }
    }
    @ViewBuilder var warnings: some View {
        if let catalog = store.issueCatalog {
            let report = catalog.report
            HStack {
                Text(store.mappingFolder ? "Partial map" : "Partial scan").font(.title.bold())
                Spacer()
                Text(countLabel(report.problemCount, "issue")).fontWeight(.semibold)
            }
            if store.mappingFolder {
                Text("Totals include only what LumaSweep could measure. One issue can affect a file or a whole folder. Online-only folders stay in the cloud. Other volumes are outside this map.")
                    .fixedSize(horizontal:false,vertical:true)
            } else {
                if report.omitted > 0 {
                    Text("\(countLabel(report.omitted, "match", "matches")) beyond the review limit of 50,000 standard results.")
                }
                if report.omittedRoutineCount > 0 {
                    Text("\(bytes(report.omittedRoutineBytes)) in omitted cache and log files is excluded from junk size and savings.").fontWeight(.medium)
                }
                Text("Only accessible, eligible files are shown. Files may have moved or changed during the scan.")
                    .fixedSize(horizontal:false,vertical:true)
            }
            Text("For access errors, check System Settings → Privacy & Security → Files & Folders, then rescan. Some locations stay protected by macOS.")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if report.problemCount > report.issues.count {
                Text("Details were kept for \(report.issues.count.formatted()) of \(report.problemCount.formatted()) issues. Search covers those details only.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if report.issues.isEmpty {
                Spacer()
            } else {
                issueList(report.issues, id:catalog.id)
            }
        }
    }
    @ViewBuilder private func issueList(_ issues: [Notice], id: UUID) -> some View {
        let term = issueSearch.trimmingCharacters(in:.whitespacesAndNewlines)
        HStack {
            TextField("Find a path or reason", text:$issueSearch)
                .textFieldStyle(.roundedBorder)
            if !issueSearch.isEmpty {
                Button("Clear") { issueSearch = "" }
            }
        }
        // Use the same debounced, cancellable worker as file search. An empty
        // query shows the original array without copying or filtering it.
        let query = FileQuery(page:store.page, kind:nil, folder:nil, order:.size, text:term)
        let key = QueryKey(id:id, exclusions:0, query:query)
        QueryPane(key:key, instant:term.isEmpty ? issues : nil, fetch:{
            try issues.matchingIssues(term)
        }) { matches in
            VStack(alignment:.leading,spacing:10) {
                Text("Showing \(matches.count.formatted()) of \(issues.count.formatted()) saved details")
                    .font(.callout).foregroundStyle(.secondary)
                if matches.isEmpty {
                    Text("No matching issues. Try a different path or reason.")
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:12) {
                            ForEach(matches) { issue in problem(issue) }
                        }
                    }.id(key.query.text)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }
    }
    var help: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("How LumaSweep works").font(.title.bold())
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    note("Local, read-only scans","Smart Care checks caches, logs, app data and startup entries. Deep scanning inventories system folders, Xcode data, localizations and backups, and reads eligible property lists. No file contents are uploaded. Smart Care results stay in memory. Saved settings, exclusions, opt-in Timeline readings and the archive index stay on this Mac.")
                    note("Personal files are opt-in","Choose a local folder inside your home to include large files, older files and installers. Comparison reads files and decodes images locally. Disable it in settings for metadata only in the chosen folder. Age is based on last modification. Skip synced folders as other devices may reflect changes. Changing the folder or thresholds clears selections.")
                    note("Check the details","Click a path to expand it. Use the … menu to reveal a file in Finder or exclude a path for one session or across launches. Manage paths in My Tools. Only routine results support page selection. Unmatched app preferences and startup files are review-only.")
                    note("Some files are skipped","macOS protects some folders. Decline any prompt you don’t need. Smart Care protects system files, app bundles, backups and configuration files. Project detection relies on recognized markers and cannot identify every project. Third-party sync folders cannot always be detected.")
                    note("Before you confirm","Quit affected apps and check backups. Smart Care moves individual files. Developer Cleanup moves entire generated folders and App Uninstaller moves an entire app bundle. If the move fails, there is no delete fallback. Restore in Finder with Put Back where available. APFS clones, snapshots and open files can reduce the space you actually recover.")
                    note("Developer Cleanup","Choose your projects folder to find generated output and dependencies. Review eligible folders for manual edits, stop builds and dev servers, then confirm. A rebuild may require downloads. Shared Storage is read-only.")
                    note("Storage Timeline","Start tracking to keep local free-space readings and sizes for up to four folders. Readings run while LumaSweep is open. Use Options to adjust alerts and retention or to stop tracking and clear history.")
                    note("Smart Archive","Copy one eligible file to an external drive. The app checks both copies before offering a separate move to Trash. Forget removes a catalogue entry only. Keep independent backups.")
                    note("Mac Health","Open the heart in the sidebar for live readings and suggestions. Enable the menu bar monitor to see readings when you open its panel.")
                    note("Space Lens","Home Folder includes hidden files, packages and Library. On disk counts allocated blocks, while logical size sums file lengths. Shared blocks may count more than once. Links are never followed. Open Partial Map to check access gaps.")
                    note("Memory and CPU","Press Command-3 to check memory pressure. Set a baseline before opening a project, then sort by Change to spot growing apps. Switch to an app to save your work before requesting a normal quit. No app quits automatically.")
                    note("Login items","The app can request its own startup registration. Review other apps in System Settings → General → Login Items & Extensions. No administrator account or background helper is needed.")
                }.padding(.trailing,12)
            }
        }
    }
    func note(_ title: String, _ body: String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(title).font(.headline)
            Text(body).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}
