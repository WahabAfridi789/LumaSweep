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
                Label("Review only",systemImage:"lock.fill").font(.caption).foregroundStyle(.secondary)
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
                            ForEach(current.kinds) { k in
                                Button {
                                    store.group = nil
                                    store.filter = k
                                    store.search = ""
                                } label: {
                                    HStack(spacing:9) {
                                        Badge(icon:k.symbol,color:store.page.hue)
                                        VStack(alignment:.leading,spacing:3) {
                                            Text(k.rawValue).font(.system(size:12,weight:.medium)).lineLimit(2)
                                            Text(bytes(kindStats[k]?.size ?? 0)).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength:0)
                                        if k.locked { Image(systemName:"lock.fill").font(.caption2).foregroundStyle(.secondary) }
                                    }.padding(.horizontal,9).frame(height:51)
                                        .background(Color(hex:0xe6e4f0,opacity:kind == k ? 1 : 0),in:RoundedRectangle(cornerRadius:8))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(.horizontal,10).padding(.top,21).frame(width:220)
                Divider()
                VStack(alignment:.leading,spacing:3) {
                    Text(kind.rawValue).font(.headline).padding(.leading,21).padding(.top,19)
                    DeferredContent { Results(scope:kind) }
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    func guide(_ name: String) -> String {
        if !store.criteria.deep && store.page != .files { return "Deep scan is off. Turn it on in Settings to see protected inventory." }
        switch name {
        case "Xcode Junk": return "Folder totals include the old build files shown separately. Quit Xcode and stop builds before cleanup."
        case "System Junk": return "Shared data stays protected. Select older user files individually or by page."
        case "Backups": return "Use Finder to manage device backups. Every backup here is protected."
        case "Large & Old Files": return "Age uses the last modification date. Review personal files one by one."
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
                TextField("Search groups",text:$query).textFieldStyle(.roundedBorder)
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
                                    Text("\(count)/\(family.files.count)").font(.caption).padding(4)
                                        .background(Color.white,in:RoundedRectangle(cornerRadius:5))
                                }.padding(8).contentShape(Rectangle())
                                    .background(Color(hex:0xe5e3f1,opacity:current?.id == family.id ? 1 : 0),in:RoundedRectangle(cornerRadius:8))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(.horizontal,14).padding(.top,18).frame(width:232)
            Divider()
            if let current {
                let file = focus.flatMap { entry in current.files.first(where:{ $0.path == entry.path }) } ?? current.files[0]
                VStack(spacing:10) {
                    HStack {
                        Label("Reference protected",systemImage:"checkmark.shield.fill").foregroundStyle(.green)
                        Spacer()
                        Button("Show in Finder") { store.reveal(file.path) }
                    }.font(.callout)
                    HStack(spacing:13) {
                        ScrollView {
                            LazyVStack(spacing:10) {
                                ForEach(current.files) { item in
                                    VStack(spacing:4) {
                                        Button { focus = item } label: {
                                            Thumbnail(item:item,size:58)
                                                .overlay(RoundedRectangle(cornerRadius:6).stroke(file.id == item.id ? Color.berry : .clear,lineWidth:2))
                                        }.buttonStyle(.plain).help(item.path)
                                        if item.selectable {
                                            Toggle("Move",isOn:Binding(get:{picks.value.selected.contains(item.id)},set:{ _ in store.selection.toggle(item) }))
                                                .toggleStyle(.checkbox).font(.caption)
                                        } else { Label("Keep",systemImage:"lock.fill").font(.caption).foregroundStyle(.green) }
                                    }
                                }
                            }.padding(4)
                        }.frame(width:82)
                        VStack {
                            Thumbnail(item:file,size:196)
                            Text(file.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            Text("\(bytes(file.size))  ·  \(file.stamp.date.formatted())").font(.caption)
                        }.frame(maxWidth:.infinity)
                    }.frame(minHeight:135)
                    Divider()
                    FileRow(item:file)
                }.padding(.top,15).padding(.horizontal,12)
            } else {
                Text("No matching groups.").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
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
                Image(systemName:CheckedRead.isPicture(item.path) ? "photo.fill" : "doc.fill")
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
    }
}
