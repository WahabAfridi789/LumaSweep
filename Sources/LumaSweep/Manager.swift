import SwiftUI

struct CategoryGroup {
    let name: String
    let kinds: [Kind]
}

struct Manager: View {
    @EnvironmentObject var store: Store
    @State private var preferredSection: Int?
    var categories: [CategoryGroup] {
        switch store.page {
        case .cleanup: return [
            CategoryGroup(name:"System Junk",kinds:[.cache,.temp,.machineCache,.machineLog,.logs,.languages]),
            CategoryGroup(name:"Xcode Junk",kinds:[.generated,.builds,.modules,.archives]),
            CategoryGroup(name:"Backups",kinds:[.backups])]
        case .apps: return [
            CategoryGroup(name:"App Leftovers",kinds:[.leftover,.support]),
            CategoryGroup(name:"Broken Data",kinds:[.broken])]
        default: return [
            CategoryGroup(name:"Large & Old Files",kinds:[.both,.large,.old]),
            CategoryGroup(name:"Duplicates",kinds:[.duplicate]),
            CategoryGroup(name:"Similar Images",kinds:[.similar]),
            CategoryGroup(name:"Installers",kinds:[.installer])]
        }
    }
    var body: some View {
        let sections = categories
        let kindStats = store.stats.kinds
        let section = store.filter.flatMap { k in sections.firstIndex(where:{ $0.kinds.contains(k) }) }
            ?? preferredSection ?? sections.firstIndex(where:{ category in category.kinds.contains(where:{ (kindStats[$0]?.count ?? 0) > 0 }) }) ?? 0
        let current = sections[min(section,sections.count-1)]
        let chosen = store.filter ?? current.kinds.first(where:{(kindStats[$0]?.count ?? 0) > 0}) ?? current.kinds[0]
        let kind = current.kinds.contains(chosen) ? chosen : current.kinds[0]
        let grouped = kind == .duplicate || kind == .similar
        let allLargeOrOld = kind.largeOrOld && store.filter == nil
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:5) {
                ForEach(sections.indices,id:\.self) { i in
                    Button {
                        preferredSection = i
                        store.filter = nil
                        store.group = nil
                        store.search = ""
                        store.pageIndex = 0
                    } label: {
                        HStack {
                            Text(sections[i].name).font(.system(size:12.5,weight:section == i ? .semibold : .regular))
                            Spacer(minLength:2)
                            if sections[i].kinds.contains(where:{ kindStats[$0]?.count ?? 0 > 0 }) {
                                Circle().fill(Color.berry.opacity(0.64)).frame(width:5,height:5)
                            }
                        }.padding(.horizontal,11).frame(height:34)
                            .background(Color(hex:0xdacfe9,opacity:section == i ? 0.72 : 0),in:RoundedRectangle(cornerRadius:7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                Label("Manual review",systemImage:"lock.fill").font(.caption).foregroundStyle(.secondary)
                    .padding(.leading,8)
            }.padding(.horizontal,9).padding(.vertical,19).frame(width:169)
            Divider()
            if grouped {
                ClusterBrowser(kind:kind).id(kind)
            } else {
                VStack(alignment:.leading,spacing:13) {
                    Text(current.name).font(.headline).padding(.horizontal,10)
                    Text(guide(current.name)).font(.system(size:12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true).padding(.horizontal,10)
                    ScrollView {
                        VStack(spacing:3) {
                            if kind.largeOrOld {
                                let size = current.kinds.reduce(Int64(0)) { $0 + (kindStats[$1]?.size ?? 0) }
                                category(nil, size:size, active:allLargeOrOld, section:section)
                            }
                            ForEach(current.kinds) { k in
                                category(k, size:kindStats[k]?.size ?? 0, active:kind == k && !allLargeOrOld, section:section)
                            }
                        }
                    }
                }.padding(.horizontal,10).padding(.top,21).frame(width:220)
                Divider()
                VStack(alignment:.leading,spacing:3) {
                    Text(allLargeOrOld ? "All matches" : kind.rawValue).font(.headline).padding(.leading,21).padding(.top,19)
                    DeferredContent {
                        Results(scope:allLargeOrOld ? nil : kind, largeOrOldOnly:allLargeOrOld)
                            .id(kind.largeOrOld)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .onAppear { preferredSection = section }
    }

    private func category(_ kind: Kind?, size: Int64, active: Bool, section: Int) -> some View {
        Button {
            preferredSection = section
            store.group = nil
            store.filter = kind
            store.search = ""
        } label: {
            HStack(spacing:9) {
                Badge(icon:kind?.symbol ?? "square.grid.2x2.fill", color:store.page.hue)
                VStack(alignment:.leading,spacing:3) {
                    Text(kind?.rawValue ?? "All matches").font(.system(size:12,weight:.medium)).lineLimit(2)
                    Text(bytes(size)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                if kind?.locked == true { Image(systemName:"lock.fill").font(.caption2).foregroundStyle(.secondary) }
            }.padding(.horizontal,9).frame(height:51)
                .background(Color(hex:0xe6e4f0,opacity:active ? 1 : 0),in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    func guide(_ name: String) -> String {
        if !store.criteria.deep && store.page != .files { return "Deep scan is off. Turn it on in Settings to see protected inventory." }
        switch name {
        case "Xcode Junk": return "Folder totals include the old build files shown separately. Quit Xcode and stop builds before cleanup."
        case "System Junk": return "Shared data stays protected. Select older user files individually or by page."
        case "Backups": return "Use Finder to manage device backups. Every backup here is protected."
        case "Large & Old Files": return "Age uses the last modification date. Narrow results by file type or search the path."
        case "Installers": return "Disk images, packages and XIP downloads at least a week old."
        default: return "A missing app or unreadable preference can be a false positive. Check the path in Finder."
        }
    }
}

struct Badge: View {
    let icon: String
    let color: Color
    var body: some View {
        Image(systemName:icon).font(.system(size:15,weight:.semibold)).foregroundStyle(.white)
            .frame(width:30,height:30)
            .background(.linearGradient(colors:[color.opacity(0.54),color],startPoint:.top,endPoint:.bottom),in:Circle())

    }
}

struct ClusterBrowser: View {
    @EnvironmentObject var picks: Picks
    @EnvironmentObject var store: Store
    let kind: Kind
    @State private var selected: Int?
    @State private var focus: Entry?
    @State private var query = ""
    @State private var order = Order.size

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Text(kind.rawValue).font(.headline)
                ResultSearch(title:"Search groups", text:$query)
                Picker("Sort",selection:$order) { ForEach(Order.allCases,id:\.self) { Text($0.rawValue).tag($0) } }.frame(width:160)
            }.padding(14)
            .onChange(of:query) { _,_ in selected = nil; focus = nil }
            .onChange(of:order) { _,_ in selected = nil; focus = nil }
            .onChange(of:store.selection.exclusionVersion) { _,_ in selected = nil; focus = nil }
            Divider()
            if let catalog = store.catalog {
                let excluded = store.selection.exclusions
                let request = FileQuery(page:.files,kind:kind,folder:nil,order:order,text:query)
                let key = QueryKey(id:catalog.id,exclusions:excluded.isEmpty ? 0 : store.selection.exclusionVersion,query:request)
                let fast = key.instant ? try? catalog.families(kind) : nil
                QueryPane(key:key,instant:fast,fetch:{
                    try catalog.families(request.kind!,text:request.text,order:request.order,excluding:excluded)
                }) { result in
                    browser(result)
                }
            }
        }
    }
    func browser(_ results:[Family]) -> some View {
        let current = results.indices.contains(selected ?? -1) ? results[selected!] : results.first
        return HStack(spacing:0) {
            VStack(alignment:.leading,spacing:11) {
                Text(store.criteria.compare ? "\(countLabel(results.count,"group"))  ·  Over \(store.criteria.minimumKB) KB" : "Enable file comparison in Settings and scan again.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                ScrollView {
                    LazyVStack(spacing:4) {
                        ForEach(results.indices,id:\.self) { index in
                            let family = results[index]
                            Button { selected = index; focus = nil } label: {
                                HStack {
                                    Thumbnail(item:family.files[0],size:31)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(family.files[0].name).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                                        Text(bytes(family.size)).foregroundStyle(.secondary)
                                    }.font(.system(size:12))
                                    Spacer(minLength:0)
                                    let count = picks.value.byGroup[family.id] ?? 0
                                    if family.selectableCount > 0 {
                                        Text("\(count)/\(family.selectableCount)").font(.caption).padding(4)
                                            .background(Color.white,in:RoundedRectangle(cornerRadius:5))
                                            .help("\(count) selected out of \(family.selectableCount) reviewable copies")
                                    } else {
                                        Image(systemName:"lock.fill").font(.caption).foregroundStyle(.secondary)
                                    }
                                }.padding(8).contentShape(Rectangle())
                                    .background(Color(hex:0xe5e3f1,opacity:current?.id == family.id ? 1 : 0),in:RoundedRectangle(cornerRadius:8))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(.horizontal,14).padding(.top,18).frame(width:232)
            Divider()
            if let current {
                comparison(current).id(current.id)
            } else {
                Text("No matching groups.").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
    }

    private func comparison(_ group: Family) -> some View {
        let file = focus.flatMap { entry in group.files.first(where:{ $0.path == entry.path }) } ?? group.files[0]
        return GeometryReader { proxy in
            // Keep a pair of thumbnails and their controls visible in the
            // smallest window. Long paths can scroll past the preview.
            let previewHeight = max(148, proxy.size.height - (group.excludedReference == nil ? 164 : 184))
            let thumbnailSize = min(58, (previewHeight - 68) / 2)
            ScrollView {
                VStack(spacing:8) {
                    HStack {
                        if let reference = group.excludedReference {
                            VStack(alignment:.leading,spacing:3) {
                                Label("Excluded reference · \(bytes(reference.size))",systemImage:"lock.fill")
                                    .fontWeight(.medium).foregroundStyle(Color.berry)
                                Text(reference.path).font(.caption).lineLimit(1).truncationMode(.middle)
                                    .help(reference.path).textSelection(.enabled)
                            }
                        } else {
                            Label("Reference protected",systemImage:"checkmark.shield.fill").foregroundStyle(.green)
                        }
                        Spacer()
                        Button("Show in Finder") { store.reveal(file.path) }.help(file.path)
                    }.font(.callout)
                    HStack(spacing:13) {
                        ScrollView {
                            LazyVStack(spacing:10) {
                                ForEach(group.files) { item in
                                    choice(item, focused:file.id == item.id, size:thumbnailSize)
                                }
                            }.padding(4)
                        }.frame(width:82)
                        VStack {
                            Thumbnail(item:file,size:196)
                            Text(file.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            Text("\(bytes(file.size))  ·  \(file.stamp.date.formatted())").font(.caption)
                        }.frame(maxWidth:.infinity)
                    }.frame(height:previewHeight)
                    Divider()
                    FileRow(item:file).id(file.id)
                }.padding(.top,15).padding(.horizontal,12)
            }
        }
    }

    private func choice(_ item: Entry, focused: Bool, size: CGFloat) -> some View {
        VStack(spacing:4) {
            Button { focus = item } label: {
                Thumbnail(item:item,size:size)
                    .overlay(RoundedRectangle(cornerRadius:6).stroke(focused ? Color.berry : .clear,lineWidth:2))
            }.buttonStyle(.plain).help(item.path).accessibilityLabel("Inspect \(item.name)")
            if item.selectable {
                Toggle("Select",isOn:Binding(get:{picks.value.selected.contains(item.id)},set:{ value in
                    guard value != picks.value.selected.contains(item.id) else { return }
                    focus = item
                    store.selection.toggle(item)
                })).toggleStyle(.checkbox).font(.caption).accessibilityLabel("Select \(item.name)")
            } else {
                Label("Keep",systemImage:"lock.fill").font(.caption).foregroundStyle(.green)
            }
        }
    }
}

struct Thumbnail: View {
    let item: Entry
    let size: CGFloat
    @State private var image: CGImage?
    var body: some View {
        ZStack {
            if let image {
                Image(decorative:image,scale:1).resizable().scaledToFit()
            } else {
                Image(systemName:ClutterType.classify(item.path).symbol)
                    .resizable().scaledToFit().foregroundStyle(.cyan.gradient).padding(size*0.15)
            }
        }.frame(maxWidth:size,maxHeight:size).aspectRatio(1,contentMode:.fit)
            .clipShape(RoundedRectangle(cornerRadius:5))
            .task(id:item.path) {
                image = nil
                guard CheckedRead.isPicture(item.path), item.size <= 64_000_000 else { return }
                let target = item
                let pixels = Int(size*2)
                let result = await ThumbnailPool.shared.load(target,pixels:pixels)
                if !Task.isCancelled { image = result }
            }
            .onDisappear { image = nil }
    }
}
