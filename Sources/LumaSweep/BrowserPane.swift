import SwiftUI
import ServiceManagement

struct BrowserPane: View {
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(spacing:0) {
            header
            Divider()
            switch store.page {
            case .activity: activity
            case .excluded: exclusions
            default:
                if store.page == .files { folderBar; Divider() }
                if store.page == .login { loginBar; Divider() }
                if store.report == nil || (store.page == .files && !store.folderIsCurrent) {
                    start
                } else if [.cleanup,.apps,.files].contains(store.page) {
                    DeferredContent { Manager() }.id(store.page)
                } else {
                    Results()
                }
            }
            if store.report != nil {
                Divider()
                SelectionBar()
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    var header: some View {
        HStack(spacing:14) {
            Button { store.page = .home } label: {
                Image(systemName:"chevron.left").fontWeight(.semibold).frame(width:22,height:24)
            }.buttonStyle(.plain).help("Back to Smart Care")
            VStack(alignment:.leading,spacing:4) {
                Text(store.page == .excluded ? "My Tools  ·  Exclusions" : (store.page == .login ? "Login Items" : store.page.rawValue + (store.page == .activity ? "" : " Manager"))).font(.system(size:16,weight:.semibold))
                if !store.page.hint.isEmpty {
                    Text(store.page.hint).font(.system(size:12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            Spacer(minLength:4)
            if store.page == .login {
                Button { store.navigate(.login) } label: { Label("Memory & CPU", systemImage: "memorychip") }
            }
            Button { store.openSettings(store.page == .files ? .files : .general) } label: { Image(systemName:"gearshape") }.help("Settings")
            if let report = store.report {
                if store.page == .cleanup {
                    VStack(alignment:.trailing,spacing:3) {
                        Text("\(bytes(store.junk.size)) of junk").fontWeight(.semibold)
                        Text("Up to \(bytes(store.junk.estimate)) recoverable").font(.caption).foregroundStyle(.secondary)
                    }.fixedSize().help("Eligible, visible results across Cleanup. Protected items, exclusions and omitted matches are left out.")
                }
                if report.problemCount > 0 || report.omitted > 0 {
                    Button { store.panel = .errors } label: {
                        Label("Partial scan",systemImage:"exclamationmark.triangle")
                    }.help("See skipped paths and limits")
                }
                Button { store.scan() } label: { Label("Rescan",systemImage:"arrow.clockwise") }
                    .help("Rescan all enabled areas. A completed scan clears selections.")
            }
        }.padding(.horizontal,22).padding(.vertical,20)
            .id(store.page)
    }
    var folderBar: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Button("Choose Folder…") { store.chooseFolder() }
                Text(store.criteria.folder ?? "No folder selected").lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(store.criteria.folder ?? "Choose a folder inside your home")
                Spacer()
                if store.criteria.folder != nil {
                    Button("Clear folder") { store.scanOption(\.folder).wrappedValue = nil }
                        .help("Remove this folder from scan scope and clear selections")
                }
            }
            HStack(spacing:12) {
                Text("Match either").foregroundStyle(.secondary)
                Picker("Size",selection:store.scanOption(\.megabytes)) {
                    ForEach(Criteria.sizes, id:\.self) { Text("≥ \($0) MB").tag($0) }
                }.frame(width:160)
                Picker("Unmodified",selection:store.scanOption(\.days)) {
                    ForEach(Criteria.ages, id:\.self) { Text("≥ \($0) days").tag($0) }
                }.frame(width:197)
                Spacer()
                Text(store.criteria.compare ? "Comparison on" : "Comparison off").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical,14).padding(.horizontal,23).background(Color.berry.opacity(0.035))
    }

    var loginBar: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Open LumaSweep at login").bold()
                Text(store.loginText).foregroundStyle(.secondary)
                Spacer()
                let on = store.login == .enabled || store.login == .requiresApproval
                Button(on ? "Disable…" : "Enable…") { store.approval = !on }
                    .disabled(store.login == .notFound)
            }
            HStack {
                Text("Other apps").bold()
                Spacer()
                Button("Open Login Items & Extensions") { SMAppService.openSystemSettingsLoginItems() }
            }
            Text("Below are user LaunchAgent files, a partial list of startup helpers. macOS manages third-party login items and approval status in System Settings.")
                .font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(.horizontal,23).padding(.vertical,15).background(Color.berry.opacity(0.035))
    }

    var start: some View {
        let need = store.page == .files && store.criteria.folder == nil
        return VStack(spacing:13) {
            Image(systemName:store.page.symbol).font(.system(size:42)).foregroundStyle(Color.berry)
            Text(need ? "Pick a folder to explore" : "Ready to scan").font(.title2.weight(.medium))
            Text(need ? "Try Downloads. Hidden files, packages and protected locations are skipped." :
                    "Check caches, logs, preferences, launch agents and any chosen folder.\nA completed scan replaces previous results and clears selections.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button(need ? "Choose Folder…" : "Start Scan") { if need { store.chooseFolder() } else { store.scan() } }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    var activity: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("This session only").font(.headline)
                Spacer()
                Button("Cleanup History & Undo") { store.showTool(.recovery) }
            }
            if store.outcome != nil { Button("Last cleanup details") { store.panel = .receipt } }
            if store.history.isEmpty { Text("Run a scan to see activity here.").foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    ForEach(store.history.indices,id:\.self) { i in
                        Text(store.history[i]).textSelection(.enabled)
                        Divider()
                    }
                }
            }
        }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
    var exclusions: some View {
        ProtectedPathsView()
    }
}

struct ResultSearch: View {
    let title: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing:6) {
            Button { focused = true } label: {
                Image(systemName:"magnifyingglass").foregroundStyle(focused ? Color.berry : Color.secondary)
            }.buttonStyle(.plain).keyboardShortcut("f", modifiers:.command)
                .accessibilityLabel("Focus search").help("Find (⌘F)")
            TextField(title,text:$text).textFieldStyle(.plain).focused($focused)
                .onExitCommand {
                    if text.isEmpty { focused = false } else { text = "" }
                }
            if !text.isEmpty {
                Button { text = ""; focused = true } label: {
                    Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal,8).frame(height:27)
        .background(.white.opacity(0.8), in:RoundedRectangle(cornerRadius:7))
        .overlay(RoundedRectangle(cornerRadius:7)
            .stroke(focused ? Color.berry : Color.ink.opacity(0.16), lineWidth:focused ? 1.3 : 0.8)
            .allowsHitTesting(false))
    }
}

struct Results: View {
    var scope: Kind? = nil
    var largeOrOldOnly = false
    @EnvironmentObject var store: Store
    @State private var type = ClutterType.all

    private var showsTypes: Bool { largeOrOldOnly || scope?.largeOrOld == true }
    private var request: FileQuery {
        var query = store.query(scope)
        query.largeOrOldOnly = largeOrOldOnly
        query.fileType = showsTypes ? type : .all
        return query
    }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                ResultSearch(title:"Search paths", text:$store.search)
                if showsTypes {
                    Picker("File type", selection:Binding(get:{ type }, set:{ value in
                        type = value
                        store.pageIndex = 0
                    })) {
                        ForEach(ClutterType.allCases, id:\.self) { category in
                            Label(category.rawValue, systemImage:category.symbol).tag(category)
                        }
                    }.labelsHidden().frame(width:137)
                        .help("Filter by filename extension. Unknown formats appear in Other.")
                } else if store.page.kinds.count > 1 && scope == nil {
                    Picker("Category",selection:$store.filter) {
                        Text("All categories").tag(nil as Kind?)
                        ForEach(store.page.kinds) { Text($0.rawValue).tag(Optional($0)) }
                    }.labelsHidden().frame(width:155)
                }
                Picker("Sort",selection:$store.order) {
                    ForEach(Order.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.frame(width:145)
            }.padding(.horizontal,22).padding(.top,14)
            if let catalog = store.catalog {
                let query = request
                let excluded = store.selection.exclusions
                let key = QueryKey(id:catalog.id,exclusions:excluded.isEmpty ? 0 : store.selection.exclusionVersion,query:query)
                QueryPane(key:key,instant:key.instant ? catalog.base(query) : nil,fetch:{
                    try catalog.rows(query,excluding:excluded)
                }) { result in
                    list(result,catalog:catalog)
                }
            }
        }
    }
    func list(_ result: RowSet, catalog: Catalog) -> some View {
        let matches = result.indices
        let pageCount = max(1,(matches.count + store.pageSize - 1)/store.pageSize)
        let page = min(store.pageIndex, pageCount - 1)
        let entries = matches.dropFirst(page * store.pageSize).prefix(store.pageSize).map { catalog.report.items[$0] }
        return VStack(spacing:0) {
            HStack(spacing:8) {
                Text(countLabel(matches.count,"match","matches")).font(.system(size:12,weight:.medium))
                if showsTypes {
                    Text("·").foregroundStyle(.secondary)
                    Text(bytes(result.size)).font(.system(size:12,weight:.medium)).monospacedDigit()
                        .foregroundStyle(.secondary).help("Logical size of all matching files, including protected references.")
                }
                if store.page == .cleanup, scope?.routine == true {
                    FolderPicker(groups:result.folders)
                }
                if store.page == .cleanup, scope?.routine == true, !entries.isEmpty {
                    PageToggle(entries:entries)
                }
                Spacer()
                if pageCount > 1 {
                    Button { store.pageIndex = page - 1 } label: { Image(systemName:"chevron.left") }
                        .disabled(page == 0).accessibilityLabel("Previous page")
                    Text("\(page + 1) / \(pageCount)").monospacedDigit().font(.caption)
                    Button { store.pageIndex = page + 1 } label: { Image(systemName:"chevron.right") }
                        .disabled(page + 1 >= pageCount).accessibilityLabel("Next page")
                }
            }.frame(height:38).padding(.horizontal,22)
            Divider()
            if matches.isEmpty {
                VStack(spacing:9) {
                    Image(systemName:"magnifyingglass").font(.title2).foregroundStyle(.secondary)
                    Text("No matching files").font(.headline)
                    if !store.search.isEmpty || store.group != nil || (showsTypes && type != .all) {
                        Button("Clear filters") {
                            store.search = ""
                            store.group = nil
                            type = .all
                        }
                    } else {
                        Text("Check other categories, exclusions and scan issues.").foregroundStyle(.secondary)
                    }
                }.multilineTextAlignment(.center).padding(.horizontal,15)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                DeferredContent {
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(entries) { item in
                                FileRow(item:item).overlay(alignment:.bottom) { Divider().padding(.leading,58) }
                            }
                        }
                    }
                }.id("\(store.page.rawValue)-\(page)-\(store.search)-\(store.filter?.rawValue ?? "")-\(store.order.rawValue)-\(store.group ?? "")-\(type.rawValue)")
            }
        }
    }
}

private struct FolderPicker: View {
    @EnvironmentObject var store: Store
    let groups: [FolderTotal]
    @Environment(\.accessibilityReduceMotion) var reduce
    @State private var presented = false
    var body: some View {
        Button { presented.toggle() } label: {
            HStack {
                let label = store.group.map { ($0 as NSString).lastPathComponent } ?? "All folders"
                Text(label).lineLimit(1).truncationMode(.middle)
                Image(systemName:"chevron.down").font(.caption2)
            }
        }.controlSize(.small).frame(maxWidth:135)
            .help("Folders in this category, largest first")
            .popover(isPresented:$presented) {
                VStack(alignment:.leading,spacing:9) {
                    Button("All folders") { store.group = nil; presented = false }
                    Divider()
                    ScrollView {
                        LazyVStack(spacing:2) {
                            ForEach(groups,id:\.key) { folder in
                                FolderChoice(folder:folder,selected:store.group == folder.key,
                                             motion:store.animations && !reduce) {
                                    store.group = folder.key
                                    presented = false
                                }
                            }
                        }
                    }
                }.padding(13).frame(width:315,height:min(360,75+CGFloat(groups.count)*29))
            }
    }
}

private struct FolderChoice: View {
    let folder: FolderTotal
    let selected: Bool
    let motion: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action:action) {
            HStack {
                FolderGlyph(size:16,active:hovered,motion:motion,tint:.blue)
                Text((folder.key as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(bytes(folder.value)).foregroundStyle(.secondary)
            }.padding(.horizontal,7).frame(height:27)
                .background(Color.berry.opacity(selected ? 0.12 : (hovered ? 0.08 : 0)),in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(folder.key)
            .onHover { hovered = $0 }
            .onDisappear { if hovered { hovered = false } }
    }
}

private struct PageToggle: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var picks: Picks
    let entries: [Entry]
    var body: some View {
        let selected = picks.value.selected
        let all = entries.allSatisfy { selected.contains($0.id) }
        Button(all ? "Uncheck page" : "Select page") { store.selection.bulk(entries,include:!all) }
            .controlSize(.small)
    }
}

struct FileRow: View {
    @EnvironmentObject var picks: Picks
    let item: Entry
    var body: some View {
        FileDetails(item:item,chosen:picks.value.selected.contains(item.id)).equatable()
    }
}

private struct FileDetails: View, Equatable {
    @EnvironmentObject var store: Store
    let item: Entry
    let chosen: Bool
    @State private var expanded = false
    @State private var menuOpen = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var motion: Bool { store.animations && !reduce }
    private var icon: String {
        if item.kind.largeOrOld { return ClutterType.classify(item.path).symbol }
        return item.kind.symbol
    }
    nonisolated static func == (lhs:Self,rhs:Self) -> Bool {
        lhs.chosen == rhs.chosen && lhs.item == rhs.item
    }
    var body: some View {
        HStack(alignment:.top,spacing:12) {
            if item.selectable {
                Button { store.selection.toggle(item) } label: {
                    Image(systemName:chosen ? "checkmark.square.fill" : "square")
                        .font(.system(size:17,weight:.medium))
                        .foregroundStyle(chosen ? Color.berry : Color.secondary.opacity(0.62))
                        .frame(width:22,height:20).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Select \(item.name)")
                    .accessibilityValue(chosen ? "Checked" : "Unchecked")
                    .accessibilityAddTraits(chosen ? .isSelected : [])
            } else {
                Image(systemName:"lock.fill").foregroundStyle(.secondary).frame(width:22).help("Protected — review only")
            }
            VStack(alignment:.leading,spacing:5) {
                HStack(alignment:.firstTextBaseline) {
                    Image(systemName:icon).foregroundStyle(Color.berry)
                    Text(item.name).bold().lineLimit(1).truncationMode(.middle).help(item.name)
                    Spacer()
                    Text(item.kind.rawValue).font(.system(size:11,weight:.medium)).fixedSize().foregroundStyle(Color.berry)
                    Text(bytes(item.size)).fontWeight(.semibold).monospacedDigit().frame(minWidth:82,alignment:.trailing)
                }
                Button { withAnimation(motion ? .easeOut(duration:0.14) : nil) { expanded.toggle() } } label: {
                    HStack(alignment:.firstTextBaseline,spacing:4) {
                        Image(systemName:expanded ? "chevron.down" : "chevron.right").font(.caption2)
                        Text(item.path).lineLimit(expanded ? nil : 1).truncationMode(.middle)
                            .fixedSize(horizontal:false,vertical:true)
                    }.font(.system(size:12)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).help("\(item.path)\nClick to expand the path")
                Text(item.reason).font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
                if expanded {
                    Text("Modified \(item.stamp.date.formatted())  ·  \(item.size.formatted()) bytes")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Button { menuOpen = true } label: {
                Image(systemName:"ellipsis.circle").foregroundStyle(Color.berry).font(.system(size:15))
                    .frame(width:21,height:21)
                    .scaleEffect(hovered && motion ? 1.1 : 1)
                    .animation(motion ? .easeOut(duration:0.14) : nil, value:hovered)
            }.buttonStyle(.plain).help("Finder, copy path or exclude")
                .accessibilityLabel("Actions for \(item.name)")
                .popover(isPresented:$menuOpen) {
                    VStack(alignment:.leading,spacing:10) { actions }
                        .buttonStyle(.plain).padding(13).frame(width:220,alignment:.leading)
                }
        }.padding(.horizontal,20).padding(.vertical,13)
            .background(Color.berry.opacity(chosen ? 0.065 : (hovered ? 0.035 : 0))
                .animation(motion ? .easeOut(duration:0.12) : nil, value:hovered))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onDisappear { if hovered { hovered = false } }
            .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        Button("Show in Finder") { menuOpen = false; store.reveal(item.path) }
        Button("Copy Path") {
            menuOpen = false
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.path, forType:.string)
        }
        Divider()
        Button("Exclude for This Session") {
            menuOpen = false
            store.selection.exclude(item)
        }
        Button("Always Exclude This Path") {
            menuOpen = false
            store.rememberExclusion(item)
        }.help("Save this exact path in local settings until you allow it again.")
    }
}

struct SelectionBar: View {
    @EnvironmentObject var picks: Picks
    @EnvironmentObject var store: Store
    var body: some View {
        let plan = picks.value.totals
        HStack(spacing:16) {
            VStack(alignment:.leading,spacing:4) {
                Text("\(plan.count.formatted()) selected across all views  ·  Up to \(bytes(plan.estimate))").fontWeight(.semibold)
                Text("Space is recovered only after you empty Trash.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            PlanShortcut(showEstimate: true).foregroundStyle(Color.berry)
            Button("Clear selection") { store.selection.clear() }.buttonStyle(.plain)
                .disabled(plan.count == 0).opacity(plan.count > 0 ? 1 : 0)
            Button("Review Selection…") { store.review() }.buttonStyle(PanelButtonStyle(emphasis:true))
                .disabled(plan.count == 0)
        }.padding(.horizontal,23).padding(.vertical,16).background(Color.berry.opacity(0.04),in:UnevenRoundedRectangle(bottomLeadingRadius:17,bottomTrailingRadius:17))
    }
}

// Preserve the final column dimensions as the header and list are mounted in
// separate display transactions. SwiftUI cancels pending work if the page changes.
struct DeferredContent<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var ready = false
    var body: some View {
        if ready { content() }
        else {
            Color.clear.task {
                do { try await Task.sleep(for:.milliseconds(12)) } catch { return }
                ready = true
            }
        }
    }
}
