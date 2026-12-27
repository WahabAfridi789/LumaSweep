import SwiftUI

struct Dashboard: View {
    @EnvironmentObject var picks: Picks
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { store.startOver = true } label: { Label("Start Over",systemImage:"chevron.left") }
                Spacer()
                Text("Smart Care").opacity(0.75)
                Spacer()
                Button { store.panel = .settings } label: { Image(systemName:"slider.horizontal.3").frame(width:79,alignment:.trailing) }
            }.buttonStyle(.plain).padding(.top,19)
            disk.padding(.top,18)
            if let report = store.report {
                Spacer(minLength: 13)
                HStack {
                    VStack(alignment: .leading, spacing:3) {
                        Text("Here’s what we found").font(.system(size:28,weight:.medium))
                        Text("\(report.visited.formatted()) entries checked  ·  \(report.completed.formatted(date:.abbreviated,time:.shortened))")
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    Button { store.scan() } label: { Label("Rescan",systemImage:"arrow.clockwise") }
                    if report.problemCount > 0 || report.omitted > 0 {
                        Button { store.panel = .errors } label: { Label("Partial scan", systemImage:"exclamationmark.triangle.fill") }
                            .foregroundStyle(.yellow)
                    }
                }.padding(.bottom,16)
                LazyVGrid(columns:[GridItem(.flexible(),spacing:14), GridItem(.flexible())],spacing:14) {
                    ForEach([Page.cleanup, .apps, .files, .login]) { item in
                        tile(item)
                    }
                }
                Spacer(minLength: 12)
                HStack {
                    Button { store.page = .space } label: { Label("Explore Space Lens",systemImage:"circle.grid.2x2.fill") }
                        .buttonStyle(.plain)
                    Spacer()
                    if !picks.value.selected.isEmpty {
                        Text("\(picks.value.selected.count) selected   ·   Up to \(bytes(picks.value.totals.estimate))")
                        Button("Review selection") { store.review() }.controlSize(.large).buttonStyle(.borderedProminent).tint(.berry)
                    } else {
                        Text("Select individual items in Review.").foregroundStyle(.white.opacity(0.8))
                    }
                }.frame(height:46)
            }
        }
        .frame(maxWidth:920,maxHeight:.infinity)
        .padding(.horizontal,26).padding(.bottom,30)
        .frame(maxWidth:.infinity,maxHeight:.infinity).foregroundStyle(.white)
    }

    var disk: some View {
        HStack(spacing:16) {
            Image(systemName:"internaldrive.fill").font(.system(size:27)).foregroundStyle(.white.opacity(0.9))
            VStack(alignment:.leading,spacing:9) {
                if let disk = store.disk {
                    HStack {
                        Text("Mac storage").font(.system(size:14,weight:.semibold))
                        Spacer()
                        Text("\(bytes(disk.used)) of \(bytes(disk.total)) used").foregroundStyle(.white.opacity(0.78))
                        Text("·").opacity(0.65)
                        Text("\(bytes(disk.free)) free").fontWeight(.semibold)
                    }
                    GeometryReader { g in
                        ZStack(alignment:.leading) {
                            Capsule().fill(.white.opacity(0.19))
                            Capsule().fill(LinearGradient(colors:[Color(hex:0x84defd),Color(hex:0xc189fd),Color(hex:0xff99cd)],startPoint:.leading,endPoint:.trailing))
                                .frame(width: g.size.width * disk.fraction)
                        }
                    }.frame(height:7)
                } else {
                    Text(store.diskIssue ?? "Reading storage…").frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            Button { store.refresh() } label: { Image(systemName:"arrow.clockwise").padding(6) }
                .buttonStyle(.plain).help("Refresh disk usage")
        }
        .padding(.horizontal,21).frame(height:63)
        .background(.white.opacity(0.085),in:RoundedRectangle(cornerRadius:18))
        .overlay(RoundedRectangle(cornerRadius:18).stroke(.white.opacity(0.15)))
    }

    func tile(_ item: Page) -> some View {
        let info = store.summary(item)
        let needsFolder = item == .files && !store.folderIsCurrent
        let action = store.criteria.folder == nil ? "Choose a folder" : "Ready to scan"
        return Button { store.page = item } label: {
            ZStack(alignment:.topTrailing) {
                RadialGradient(colors:[item.tint.opacity(0.46),.clear],center:UnitPoint(x:0.95,y:0.1),startRadius:5,endRadius:145)
                Image(systemName:item.symbol)
                    .font(.system(size:76, weight:.medium))
                    .foregroundStyle(.linearGradient(colors:[.white,item.tint,item.tint.opacity(0.55)],startPoint:.topLeading,endPoint:.bottomTrailing))
                    .rotationEffect(.degrees(-12)).shadow(color:.black.opacity(0.27),radius:7,y:9).offset(x:16,y:-12)
                VStack(alignment:.leading,spacing:5) {
                    Text(item == .cleanup ? "Junk size" : item.title).font(.system(size:15,weight:.semibold))
                    Spacer()
                    Text(needsFolder ? action : (item == .login ? countLabel(info.count,"agent") : bytes(info.size)))
                        .font(.system(size:24,weight:.medium))
                    HStack {
                        Text(needsFolder ? "Optional scan" : (item == .login ? "Startup settings" : (item == .cleanup ? "\(countLabel(info.count, "file")) · Up to \(bytes(info.estimate))" : "\(countLabel(info.count, "item")) for review")))
                            .foregroundStyle(.white.opacity(0.76))
                        Spacer()
                        Text(item == .login ? "Manage" : "Review").fontWeight(.medium).padding(.horizontal,13).padding(.vertical,5)
                            .background(.white.opacity(0.18),in:RoundedRectangle(cornerRadius:7))
                    }
                }.padding(18)
            }
            .frame(height:134).background(.white.opacity(0.087))
            .clipShape(RoundedRectangle(cornerRadius:17))
            .overlay(RoundedRectangle(cornerRadius:17).stroke(.white.opacity(0.18)))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
