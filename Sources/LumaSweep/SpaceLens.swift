import SwiftUI

struct PackedBubble {
    var point: CGPoint
    var radius: CGFloat

    // Area is proportional to bytes, with a minimum hit target for small and empty entries.
    static func arrange(_ nodes: [SpaceNode], in size: CGSize) -> [PackedBubble] {
        guard let top = nodes.first else { return [] }
        var circles = [PackedBubble]()
        for node in nodes {
            let r = max(21.0,104.0 * sqrt(Double(max(0,node.size))/Double(max(1,top.size))))
            var best = CGPoint.zero
            var cost = Double.infinity
            for previous in circles {
                for i in 0..<48 {
                    let angle = Double(i)*Double.pi/24
                    let x = previous.point.x + (previous.radius+r+6)*cos(angle)
                    let y = previous.point.y + (previous.radius+r+6)*sin(angle)
                    let score = x*x + y*y*1.5
                    if score >= cost { continue }
                    if circles.contains(where:{ hypot($0.point.x-x,$0.point.y-y) < $0.radius+r+5.5 }) { continue }
                    cost = score
                    best = CGPoint(x:x,y:y)
                }
            }
            circles.append(PackedBubble(point:best,radius:r))
        }
        let bounds = circles.reduce(CGRect.null) { box,c in
            box.union(CGRect(x:c.point.x-c.radius,y:c.point.y-c.radius,width:c.radius*2,height:c.radius*2))
        }
        let scale = max(0.1,min(1.25,(size.width-10)/bounds.width,(size.height-10)/bounds.height))
        return circles.map { c in
            PackedBubble(point:CGPoint(x:size.width/2+(c.point.x-bounds.midX)*scale,
                                       y:size.height/2+(c.point.y-bounds.midY)*scale),radius:c.radius*scale)
        }
    }
}

// Geometry depends on the displayed bytes and viewport only. Hover and
// selection change decoration without repacking the circles.
final class BubbleLayout: ObservableObject {
    private var last = [Int64]()
    private var viewport = CGSize.zero
    private var result = [PackedBubble]()
    func positions(_ nodes: [SpaceNode], in size: CGSize) -> [PackedBubble] {
        let values = nodes.map(\.size)
        if last != values || viewport != size {
            result = PackedBubble.arrange(nodes,in:size)
            last = values
            viewport = size
        }
        return result
    }
}
struct MapSearch: Equatable {
    var root: String
    var query: String
    var snapshot: UUID?
}
struct SpaceLens: View {
    @EnvironmentObject var picks: Picks
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) var reduce
    var hover: LensHover { store.lensHover }
    @AppStorage("lensLayout") private var layout: LensLayout = .bubbles
    @State private var history = LensHistory()
    @State private var focused: String?
    var motion: Bool { store.animations && !reduce }
    var query: String { history.current.query }
    var offset: Int { history.current.offset }
    @State private var filtered: (MapSearch,[Int])?
    @StateObject private var packing = BubbleLayout()
    var index: SpaceIndex { store.lensCatalog?.report.space ?? SpaceIndex() }
    var current: SpaceNode { history.current.folder ?? mapRoot }
    var mapRoot: SpaceNode {
        if let storage = index.storage {
            if store.mappingFolder, let folder = storage.child(0,of:storage.root) { return folder }
            return storage.root
        }
        return SpaceNode(path:"",directory:true,size:index.total,files:0)
    }
    var root: String { current.path }
    func canEnter(_ item: SpaceNode) -> Bool {
        item.directory && (!item.range.isEmpty || index.children[item.path]?.isEmpty == false)
    }
    func enter(_ item: SpaceNode) {
        if canEnter(item) {
            history.enter(item)
            clear()
        } else {
            focused = item.path
        }
    }
    func clear() {
        hover.set(nil)
        focused = nil
    }
    func turnPage(to offset: Int) {
        history.current.offset = offset
        clear()
    }
    func name(_ path: String) -> String {
        if path.isEmpty { return index.storage != nil ? "Home & shared locations" : "Cleanup locations" }
        if root.isEmpty { return (path as NSString).abbreviatingWithTildeInPath }
        return (path as NSString).lastPathComponent
    }
    func actions(_ node: SpaceNode) -> some View {
        Group {
            Button("Show in Finder") { store.reveal(node.path) }
            if node.flags.contains(.partial) {
                Button("View Scan Issues") { store.panel = .errors }
            }
            Button("Copy Path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(node.path,forType:.string) }
            if !store.mappingFolder, let file = store.lensCatalog?.entry(node.path) {
                if store.selection.exclusions.contains(file.path) {
                    Button("Allow Again") { store.allowPath(node.path) }
                } else {
                    if file.selectable {
                        Button(picks.value.selected.contains(file.path) ? "Deselect" : "Select for Review") {
                            store.selection.toggle(file)
                        }
                    }
                    Button("Exclude for This Session") { store.selection.exclude(file) }
                    Button("Always Exclude This Path") { store.rememberExclusion(file) }
                        .help("Save this exact path in local settings until you allow it again.")
                }
            }
        }
    }
    var body: some View {
        if store.mappingFolder, store.showingFolderChanges, let changes = store.folderChanges {
            FolderChangesView(comparison: changes)
        } else {
            mapContent
        }
    }
    @ViewBuilder private var mapContent: some View {
        let key = MapSearch(root:root,query:query,snapshot:store.lensCatalog?.id)
        let parent = current
        let rows = store.lensCatalog.map { LensRows($0,parent:parent) }
        let searching = !query.isEmpty && filtered?.0 != key
        let matches: [Int]? = query.isEmpty ? nil : (filtered?.0 == key ? filtered?.1 : [])
        let all = rows?.count ?? 0
        let count = matches?.count ?? all
        let summary = query.isEmpty ? countLabel(all,"entry","entries") : (searching ? "Searching…" : "\(count) of \(all) entries")
        let start = min(offset,max(0,((count-1)/14)*14))
        let visible = (start..<min(start+14,count)).compactMap { rows?.node(matches?[$0] ?? $0) }
        VStack(spacing:12) {
            HStack {
                if store.mappingFolder {
                    Button { store.closeFolderMap() } label: { Label("Close Map",systemImage:"chevron.left") }
                } else {
                    Button { store.startOver = true } label: { Label("Start Over",systemImage:"chevron.left") }
                }
                Button { store.selectFolder(store.layout.home) } label: {
                    Label("Home Folder",systemImage:"house")
                }.help(store.layout.home)
                Button("Choose Folder…") { store.chooseFolder() }
                Spacer()
                Text("Space Lens").bold()
                Spacer()
                if let report = store.lensCatalog?.report, report.problemCount+report.omitted > 0 {
                    Button(store.mappingFolder ? "Partial Map (\(report.problemCount))" : "Partial Scan") { store.panel = .errors }.foregroundStyle(.yellow)
                }
                Button { store.openSettings(.scans) } label: { Image(systemName:"slider.horizontal.3") }.help("Choose map coverage")
                Button { store.scan() } label: { Label("Rescan",systemImage:"arrow.clockwise") }
            }.buttonStyle(.plain).padding(.leading,18).padding(.trailing,10)
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:13) {
                    if let disk = store.disk {
                        HStack { Text("Mac storage").bold(); Spacer(); Text("\(bytes(disk.free)) free").font(.caption) }
                        ProgressView(value:disk.fraction).tint(.white)
                    }
                    Divider()
                    HStack {
                        Image(systemName:"folder.fill").font(.title2).foregroundStyle(.cyan)
                        VStack(alignment:.leading) {
                            HStack(spacing:5) {
                                Text(name(root)).lineLimit(1).truncationMode(.middle).bold()
                                if parent.flags.contains(.partial) {
                                    Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.yellow).help("Some entries could not be measured.")
                                }
                            }
                            if let logical = parent.logical {
                                Text(parent.previewSize).fontWeight(.semibold).monospacedDigit()
                                Text("\(parent.flags.contains(.partial) ? "≥ " : "")\(bytes(logical)) logical  ·  \(summary)").lineLimit(1).minimumScaleFactor(0.85).font(.caption)
                            } else if index.needsRemap {
                                Text("Rescan to refresh disk usage").font(.caption)
                            } else {
                                Text("\(bytes(parent.size)) logical  ·  \(summary)").font(.caption)
                            }
                        }
                    }
                    TextField("Find in this folder",text: Binding(get: { query }, set: { history.search($0); clear() }))
                        .textFieldStyle(.roundedBorder)
                        .task(id:key) {
                            guard !key.query.isEmpty else { filtered = nil; return }
                            do {
                                try await Task.sleep(for:.milliseconds(130))
                                let task = Task.detached(priority:.userInitiated) {
                                    try rows?.matching(key.query) ?? []
                                }
                                let next = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                                try Task.checkCancellation()
                                filtered = (key,next)
                            } catch { /* Superseded search. */ }
                        }
                        ScrollView {
                            LazyVStack(spacing:2) {
                                ForEach(visible) { node in
                                    LensHighlight(hover:hover, path:node.path, focused:focused) { active in
                                        LensRow(node:node, title:name(node.path), canEnter:canEnter(node),
                                                active:active,
                                                selected:!store.mappingFolder && picks.value.selected.contains(node.path),
                                                motion:motion) { enter(node) }
                                    }
                                        .onHover { hover.row(node.path, inside:$0) }
                                        .contextMenu { actions(node) }
                                }
                            }
                        }.id("\(root)-\(start)-\(query)")
                }.padding(15).frame(width:310)
                    .background(.white.opacity(0.092),in:RoundedRectangle(cornerRadius:15))
                VStack(spacing:9) {
                    mapToolbar
                    Group {
                        if searching {
                            ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity)
                        } else if visible.isEmpty {
                            Text(index.needsRemap ? "Storage changed. Rescan to refresh the map." :
                                    (query.isEmpty ? "No entries here." : "No matching entries in this folder."))
                                .foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
                        } else if layout == .treemap {
                            TreemapCanvas(nodes: visible, parent: parent, focused: focused, hover: hover, motion: motion,
                                          activate: enter) { actions($0) }
                        } else {
                            bubbles(visible, parent: parent)
                        }
                    }
                    .modifier(Reveal(motion:motion))
                    .id("\(layout.rawValue)-\(root)-\(start)")
                    if count > 14 {
                        HStack {
                            Button("Previous") { turnPage(to:max(0,start-14)) }.disabled(start == 0)
                            Text("\(start+1)–\(start+visible.count) of \(count)").font(.caption)
                            Button("More") { turnPage(to:start+14) }.disabled(start+14 >= count)
                        }
                    }
                    LensPointer(hover:hover) { highlight in
                        detail(visible.first { $0.path == (highlight ?? focused) })
                    }.frame(maxWidth:.infinity,alignment:.leading).frame(height:98,alignment:.leading)
                    if store.mappingFolder {
                        HStack {
                            if store.detective != nil {
                                Button { store.showTool(.detective) } label: {
                                    Label("Space Detective", systemImage: MacTool.detective.symbol)
                                }.buttonStyle(.plain).foregroundStyle(.cyan)
                            } else {
                                Label("Read-only folder map", systemImage: "lock.fill").foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                clear()
                                if store.folderChanges == nil { store.scan(compareFolder: true) }
                                else { store.showingFolderChanges = true }
                            } label: {
                                Label(store.folderChanges == nil ? "Rescan & Compare" : "What changed?",
                                      systemImage: "chart.bar.xaxis")
                            }
                            .help("Compare storage changes across the mapped folder.")
                            .controlSize(.large)
                        }
                    } else {
                        HStack {
                            Text("\(picks.value.selected.count) selected · Up to \(bytes(picks.value.totals.estimate))")
                            Spacer()
                            Button("Review Selection") { store.review() }.buttonStyle(.borderedProminent)
                                .controlSize(.large).tint(.berry).disabled(picks.value.selected.isEmpty)
                        }
                    }
                }.padding(5)
            }
        }.foregroundStyle(.white).padding(.trailing,14).padding(.vertical,17)
            .onAppear {
                if let destination = store.lensDestination {
                    store.lensDestination = nil
                    enter(destination)
                }
            }
            .onDisappear { hover.set(nil) }
    }

    private var mapToolbar: some View {
        HStack(spacing: 7) {
            Button { history.back(); clear() } label: { Image(systemName: "chevron.left") }
                .disabled(!history.canGoBack).help("Back (⌘[)").accessibilityLabel("Back")
                .keyboardShortcut("[", modifiers: .command)
            Button { history.forward(); clear() } label: { Image(systemName: "chevron.right") }
                .disabled(!history.canGoForward).help("Forward (⌘])").accessibilityLabel("Forward")
                .keyboardShortcut("]", modifiers: .command)
            Button { history = LensHistory(); clear() } label: { Image(systemName: "house.fill") }
                .help(store.mappingFolder ? "Return to mapped folder" : "All scanned locations")
                .accessibilityLabel("Return to map root")
            if history.canGoBack {
                Menu {
                    ForEach(history.ancestors.indices.reversed(), id: \.self) { i in
                        let path = history.ancestors[i].folder?.path ?? mapRoot.path
                        Button {
                            history.jump(to: i)
                            clear()
                        } label: {
                            Label(path.isEmpty ? name("") : path, systemImage: i == 0 ? "house" : "folder")
                        }
                    }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Jump to an enclosing folder").accessibilityLabel("Enclosing folders")
            }
            Text(root.isEmpty ? name("") : root)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(root)
            Spacer(minLength: 3)
            Picker("Map layout", selection: $layout) {
                ForEach(LensLayout.allCases, id: \.rawValue) { item in
                    Text(item.title).tag(item)
                }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .onChange(of: layout) { _, _ in hover.set(nil) }
        }
        .controlSize(.regular)
    }

    private func bubbles(_ visible: [SpaceNode], parent: SpaceNode) -> some View {
        GeometryReader { g in
            let positions = packing.positions(visible,in:g.size)
            ZStack {
                ForEach(Array(visible.enumerated()), id:\.element.path) { i, node in
                    let bubble = positions[i]
                    LensHighlight(hover:hover, path:node.path, focused:focused) { active in
                        Bubble(node:node,diameter:bubble.radius*2,active:active,
                               motion:motion) { enter(node) }
                    }
                    .contextMenu { actions(node) }
                    .position(bubble.point)
                }
                LensPointer(hover:hover) { highlight in
                    if let highlight, let i = visible.firstIndex(where: { $0.path == highlight }) {
                        let frame = positions[i].previewFrame(in:g.size)
                        LensPreview(node:visible[i],total:parent.flags.contains(.partial) ? 0 : parent.size)
                            .frame(width:frame.width,height:frame.height)
                            .position(x:frame.midX, y:frame.midY)
                            .transition(.opacity.animation(motion ? .easeOut(duration:0.12) : nil))
                    }
                }.allowsHitTesting(false).zIndex(2)
            }.frame(width:g.size.width,height:g.size.height)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hover.track(point, frames:positions, nodes:visible)
                    case .ended: hover.track(nil, frames:positions, nodes:visible)
                    }
                }
        }
    }

    @ViewBuilder func detail(_ focus: SpaceNode?) -> some View {
        if let node = focus {
            let file = store.mappingFolder ? nil : store.lensCatalog?.entry(node.path)
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(node.measurement(category:file?.kind.rawValue)).bold().lineLimit(2)
                    Spacer()
                    if focused == node.path {
                        if let file, file.selectable && !store.selection.exclusions.contains(file.path) {
                            Button(picks.value.selected.contains(file.path) ? "Deselect" : "Select") { store.selection.toggle(file) }
                        }
                        Menu("More") { actions(node) }.fixedSize()
                    } else {
                        Text("Right-click for actions").font(.caption).foregroundStyle(.secondary).fixedSize()
                    }
                }
                // Avoid creating and updating a selectable text host for every
                // pointer event. Click a file to keep its path selectable.
                if focused == node.path {
                    Text(node.path).lineLimit(2).truncationMode(.middle).textSelection(.enabled).font(.caption)
                } else {
                    Text(node.path).lineLimit(2).truncationMode(.middle).font(.caption)
                }
                Text(file?.reason ?? node.storageNote ?? (node.directory ? (index.children[node.path]?.isEmpty == false ? "Open this folder to explore its contents." : "Summarized folder. Show in Finder for details.") : "This item is for storage review only."))
                    .foregroundStyle(.secondary).font(.caption).lineLimit(2)
            }
        } else {
            let scope = index.storage != nil
                ? "Sizes include hidden items. ≥ marks partial totals."
                : "This overview covers cleanup locations. Scan Home Folder for a full map."
            let guidance = layout == .treemap
                ? "Tile area compares measured sizes on this page. Use the list for tiny or unmeasured items."
                : "Hover to inspect or right-click for actions. Small bubbles have a minimum size."
            Text(scope + " " + guidance)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}

// Keep the catalog, search and packing outside the pointer update path.
// Only the preview and details need every new path.
struct LensPointer<Content: View>: View {
    @ObservedObject var hover: LensHover
    @ViewBuilder let content: (String?) -> Content
    var body: some View { content(hover.path) }
}

struct LensHighlight<Content: View>: View {
    let hover: LensHover
    let path: String
    let focused: String?
    @ViewBuilder let content: (Bool) -> Content
    @State private var active = false

    var body: some View {
        content(active).onReceive(hover.$target.map { ($0?.path ?? focused) == path }.removeDuplicates()) {
            if active != $0 { active = $0 }
        }
    }
}

private struct LensRow: View {
    let node: SpaceNode
    let title: String
    let canEnter: Bool
    let active: Bool
    let selected: Bool
    let motion: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing:7) {
                Group {
                    if node.directory {
                        FolderGlyph(size:16,active:active,motion:motion,tint:Color(hex:0x57d4f6))
                    } else {
                        Image(systemName:node.flags.contains(.link) ? "link" : "doc.fill")
                    }
                }.frame(width:19)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:2)
                if node.flags.contains(.partial) {
                    Image(systemName:"exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.yellow)
                }
                Text(node.sizeLabel).font(.caption).monospacedDigit().lineLimit(1).fixedSize()
                Image(systemName:selected ? "checkmark.circle.fill" : (canEnter ? "chevron.right" : "info.circle"))
                    .font(.caption).offset(x:active && canEnter && motion ? 2 : 0)
            }.padding(.horizontal,6).frame(height:34)
                .background(.white.opacity(active ? 0.19 : 0),in:RoundedRectangle(cornerRadius:8))
                .animation(motion ? .easeOut(duration:0.14) : nil, value:active)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(node.path)
            .accessibilityLabel("\(node.path), \(node.measurement(category:nil))")
    }
}

struct Bubble: View {
    let node: SpaceNode
    let diameter: CGFloat
    let active: Bool
    let motion: Bool
    var action: () -> Void
    var body: some View {
        Button(action:action) {
            ZStack {
                Circle().fill(RadialGradient(colors:[Color(hex:0x271246,opacity:0.7),Color(hex:0x6a3ab9,opacity:0.56),Color(hex:0xb591fb,opacity:0.78)],center:.top,startRadius:0,endRadius:diameter*1.06))
                    .overlay(Circle().fill(Color(hex:0xb782ff,opacity:active ? 0.19 : 0)))
                    .overlay(Circle().stroke(.white.opacity(active ? 0.96 : 0.32),lineWidth:active ? 2 : 0.9))
                    .shadow(color:.purple.opacity(active ? 0.8 : 0.22),radius:active ? 10 : 5)
                VStack(spacing:3) {
                    Group {
                        if node.directory {
                            FolderGlyph(size:diameter*0.30,active:active,motion:motion)
                        } else {
                            Image(systemName:node.flags.contains(.link) ? "link" : "doc.fill")
                                .font(.system(size:diameter*0.27))
                        }
                    }.shadow(radius:3,y:3)
                    if diameter > 61 {
                        Text(node.name).font(.system(size:11,weight:.medium)).lineLimit(1).truncationMode(.middle)
                        Text(node.sizeLabel).font(.system(size:10)).lineLimit(1).minimumScaleFactor(0.78)
                    }
                }.frame(width:diameter*0.78)
            }
            .scaleEffect(active && motion ? 1 + min(0.095, 6 / max(1,diameter)) : 1)
            .animation(motion ? .snappy(duration:0.20,extraBounce:0.025) : nil,value:active)
            .frame(width:diameter,height:diameter).contentShape(Circle())
        }.buttonStyle(.plain)
            .accessibilityLabel("\(node.path), \(node.measurement(category:nil))")
            .accessibilityHint(node.storageNote ?? "Show details")
    }
}

extension SpaceNode {
    var sizeLabel: String {
        if flags.contains(.unavailable) { return "Unknown" }
        if flags.contains(.countedElsewhere) { return "Linked" }
        return (flags.contains(.partial) ? "≥ " : "") + bytes(size)
    }
    var previewSize: String {
        if flags.contains(.unavailable) || flags.contains(.countedElsewhere) { return sizeLabel }
        return sizeLabel + (logical == nil ? " logical" : " on disk")
    }
    func measurement(category: String?) -> String {
        let type = category ?? (directory ? "Folder" : flags.contains(.link) ? "Link" : "File")
        if flags.contains(.unavailable) || flags.contains(.countedElsewhere) { return "\(type) · \(sizeLabel)" }
        if let logical {
            let qualifier = flags.contains(.partial) ? "≥ " : ""
            return "\(type) · \(previewSize) · \(qualifier)\(bytes(logical)) logical"
        }
        return "\(type) · \(bytes(size)) logical"
    }
    var storageNote: String? {
        if flags.contains(.otherVolume) { return "Another volume is mounted here. Its contents aren’t part of this volume." }
        if flags.contains(.placeholder) { return "Online-only item. Only local allocation is counted. Nothing was downloaded." }
        if flags.contains(.unavailable) { return "Couldn’t read this item. Open the issue list for details." }
        if flags.contains(.partial) { return "Partial total. Some items could not be measured. Open the issue list for details." }
        if flags.contains(.link) { return "Only the link itself is counted. Its destination was not followed." }
        if flags.contains(.countedElsewhere) { return "Hard link. The file’s bytes were counted at its first location." }
        if logical != nil && directory { return range.isEmpty ? "Empty folder." : "Open to see all measured entries, including hidden items." }
        return nil
    }
}
