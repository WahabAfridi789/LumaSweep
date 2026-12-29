import SwiftUI

struct Welcome: View {
    @EnvironmentObject var store: Store
    var page: Page { store.page }
    var message: String {
        switch page {
        case .home: return "Check your Mac for clutter and see what’s taking up space."
        case .cleanup: return "Review old caches, logs and developer files before cleaning up."
        case .apps: return "Check for damaged settings and data left behind by removed apps."
        case .files: return "Choose a local folder for a private comparison of your files and photos."
        case .space:
            if store.mapRoot != nil { return "Measure local storage in this folder, including hidden files and packages." }
            if store.criteria.deep && store.criteria.wideMap { return "Run the general scan with a wider map, or choose a folder for a read-only map." }
            return "Scan your entire home folder, including Library and hidden files, or choose a subfolder."
        default: return ""
        }
    }
    var features: [(String,String)] {
        switch page {
        case .cleanup: return store.criteria.deep ? [("externaldrive.fill","System Junk"),("hammer.fill","Xcode Junk"),("globe","Language Files"),("iphone","Device Backups")] : [("externaldrive.fill","User Caches"),("doc.text","User Logs")]
        case .apps: return [("shippingbox.fill","App Leftovers"),("shield.fill","Protected app data")]
        case .files: return store.criteria.compare ? [("doc.on.doc.fill","Duplicates"),("photo.stack.fill","Similar Images"),("folder.fill","Large & Old Files")] : [("folder.fill","Large & Old Files"),("shippingbox.fill","Installers")]
        case .space: return [("chart.pie.fill","Folder sizes"),("magnifyingglass","Interactive map")]
        default: return [("magnifyingglass","Quick Scan"),("opticaldisc.fill","Cleanup Review"),("externaldrive.fill","Storage Map")]
        }
    }
    var body: some View {
        let features = self.features
        VStack(spacing:0) {
            HStack {
                Spacer()
                Button { store.panel = .settings } label: {
                    Image(systemName:"slider.horizontal.3").frame(width:29,height:29).background(.white.opacity(0.12),in:Circle())
                }.buttonStyle(.plain).help("Scan settings")
            }.padding(.trailing,19).padding(.top,16)
            Spacer()
            HStack(spacing:18) {
                Sculpture(page:page)
                VStack(alignment:.leading,spacing:15) {
                    Text(page.title).font(.system(size:36,weight:.light))
                    Text(message).font(.system(size:15)).foregroundStyle(.white.opacity(0.8)).lineSpacing(2)
                        .fixedSize(horizontal:false,vertical:true).padding(.bottom,12)
                    ForEach(features.indices,id:\.self) { i in
                        HStack(spacing:14) {
                            Image(systemName:features[i].0).frame(width:24,height:24)
                                .background(.linearGradient(colors:[page.tint.opacity(0.72),page.hue.opacity(0.38)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:7))
                            Text(features[i].1).font(.system(size:13,weight:.medium))
                        }
                    }
                    if page == .space {
                        if let folder = store.mapRoot {
                            HStack {
                                Label(folder,systemImage:"folder.fill").lineLimit(1).truncationMode(.middle).help(folder)
                                Spacer()
                                Button("Clear") { store.closeFolderMap() }
                            }
                        } else if store.criteria.deep {
                            Toggle("Include apps and shared folders",isOn:$store.criteria.wideMap)
                                .help("Extend the general scan. Choosing a folder instead maps only that location.")
                        }
                        HStack(spacing:10) {
                            Button { store.selectFolder(store.layout.home) } label: {
                                Label("Home Folder",systemImage:"house.fill")
                            }.help(store.layout.home)
                            Button("Choose Folder…") { store.chooseFolder() }
                        }.controlSize(.large)
                        if store.mapRoot != nil || !store.criteria.wideMap {
                            Text("Read-only. macOS may ask for access. Unreadable folders are marked in the map.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    if page == .files {
                        HStack(spacing:10) {
                            Picker("Size",selection:$store.criteria.megabytes) {
                                ForEach([10,50,100,500,1000,5000],id:\.self) { Text("≥ \($0) MB").tag($0) }
                            }.labelsHidden().frame(width:124)
                            Text("or")
                            Picker("Age",selection:$store.criteria.days) {
                                ForEach([30,90,180,365,730],id:\.self) { Text("≥ \($0) days").tag($0) }
                            }.labelsHidden().frame(width:124)
                        }
                        Button { store.chooseFolder() } label: {
                            Label(store.criteria.folder ?? "Choose Folder…",systemImage:"folder.badge.plus").lineLimit(1).truncationMode(.middle)
                        }.help(store.criteria.folder ?? "Choose a folder to include").controlSize(.large)
                    }
                }.frame(width:318,alignment:.leading)
            }
            Spacer()
            ZStack(alignment:.bottom) {
                ScanButton(text:page == .files && store.criteria.folder == nil ? "Choose" : "Scan") {
                    if page == .files && store.criteria.folder == nil { store.chooseFolder() } else { store.scan() }
                }
                HStack {
                    if let disk = store.disk {
                        Button { store.refresh() } label: {
                            VStack(alignment:.leading,spacing:6) {
                                Text("\(bytes(disk.free)) free of \(bytes(disk.total))").monospacedDigit()
                                ZStack(alignment:.leading) {
                                    Capsule().fill(.white.opacity(0.19))
                                    Capsule().fill(.white.opacity(0.72)).frame(width:159*disk.fraction)
                                }.frame(width:159,height:4)
                            }
                        }.buttonStyle(.plain).help("Refresh Mac storage")
                    } else { Text(store.diskIssue ?? "").lineLimit(1) }
                    Spacer()
                    Label("Read-only scan",systemImage:"lock.fill")
                }.font(.system(size:11)).foregroundStyle(.white.opacity(0.75)).padding(.horizontal,26).padding(.bottom,13)
            }.padding(.bottom,12)
        }.foregroundStyle(.white).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

struct PreferencesPane: View {
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Settings").font(.title.bold())
            GroupBox {
                VStack(alignment:.leading,spacing:12) {
                    Toggle("Deep scan",isOn:$store.criteria.deep)
                    Text("Inventory shared caches and logs, Xcode output, device backups and app languages. Check user preferences and login configurations locally. Protected results cannot be moved.")
                    Toggle("Wider Space Lens map",isOn:$store.criteria.wideMap).disabled(!store.criteria.deep)
                    Text("Also measure home, hidden files, Applications, shared Library and developer tools during general scans. macOS may ask for folder access. Mapping alone never makes an item eligible for cleanup.").font(.caption)
                    Divider()
                    Toggle("Compare files and images in My Clutter",isOn:$store.criteria.compare)
                    Text("Reads local file data for exact matches and decodes thumbnails for image comparison. Leave off for a metadata-only check of this folder.")
                    Picker("Compare files larger than",selection:$store.criteria.minimumKB) {
                        Text("0 bytes").tag(0)
                        Text("100 KB").tag(100)
                        Text("1 MB").tag(1000)
                    }.disabled(!store.criteria.compare)
                    HStack {
                        Text(store.criteria.folder ?? "No personal folder selected").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if store.criteria.folder != nil { Button("Remove Folder") { store.criteria.folder = nil } }
                    }
                }.padding(9).frame(maxWidth:.infinity,alignment:.leading)
            }
            GroupBox {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Toggle("Play sound effects",isOn:$store.sound)
                        Spacer()
                        Toggle("Animate transitions",isOn:$store.animations)
                    }
                    HStack(spacing:10) {
                        Image(systemName:"speaker.fill")
                        Slider(value:$store.volume, in:0.05...1, step:0.01)
                            .accessibilityLabel("Effect volume")
                        Text(store.volume.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().frame(width:42)
                        Button("Test sound") { store.cue(.complete) }
                    }.disabled(!store.sound)
                    Toggle("Soft click on sidebar navigation",isOn:$store.navigationSounds)
                        .disabled(!store.sound)
                }.padding(8).frame(maxWidth:.infinity,alignment:.leading)
            }
            Text("Changing scan options clears results and selections. Sound, motion and saved exclusions stay on this Mac.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Spacer()
        }
    }
}
