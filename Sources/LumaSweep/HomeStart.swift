import SwiftUI

struct HomeStart: View {
    @EnvironmentObject private var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var over = false
    private var motion: Bool { store.animations && !reduce }

    private var scope: String {
        if let folder = store.criteria.folder {
            return "Includes \((folder as NSString).lastPathComponent)" + (store.criteria.compare ? " and file comparisons" : "")
        }
        return store.criteria.deep && store.criteria.wideMap ? "Includes the wider storage map" : "No personal folder selected"
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 16) {
                Text("Smart Care").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button { store.showTool(.detective) } label: {
                    Label("Space Detective", systemImage: MacTool.detective.symbol)
                }.buttonStyle(.plain).foregroundStyle(.cyan).help("Find out where your space went")
                Button { store.showTool(.assistant) } label: {
                    Label("Make Room", systemImage: "wand.and.stars")
                }.buttonStyle(.plain).foregroundStyle(.mint).help("Set a goal in Cleanup Assistant")
                PlanShortcut()
                    .foregroundStyle(Color(hex: 0xA1F2DD)).font(.callout.weight(.medium))
                Button { store.openSettings(.scans) } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 32, height: 32)
                        .background(.white.opacity(0.1), in: Circle())
                }.buttonStyle(.plain).help("Scan settings")
            }
            Spacer(minLength: 0)
            HStack(spacing: 46) {
                UsageDial(disk: store.disk, error: store.diskIssue, motion: motion) { store.refresh() }
                    .frame(width: 295, height: 295)
                VStack(alignment: .leading, spacing: 13) {
                    Text("Make room\non your Mac").font(.system(size: 40, weight: .semibold, design: .rounded))
                        .lineSpacing(-4).fixedSize(horizontal: false, vertical: true)
                    Text(store.criteria.deep
                         ? "Check caches, logs and developer files. Review backups and app leftovers."
                         : "Check user caches and logs without the extra system and developer inventory.")
                        .font(.system(size: 15)).lineSpacing(2).foregroundStyle(.white.opacity(0.8))
                        .frame(height: 61, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
                    Picker("Scan depth", selection: store.scanOption(\.deep)) {
                        Text("Quick").tag(false)
                        Text("Deep").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(width: 232)
                    Button { store.scan() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "viewfinder").font(.system(size: 19, weight: .semibold))
                                .rotationEffect(.degrees(over && motion ? 90 : 0))
                            Text("Start scan").font(.system(size: 16, weight: .semibold))
                            Text("⌘R").font(.system(size: 12, weight: .medium)).opacity(0.67)
                        }
                        .frame(width: 232, height: 46).foregroundStyle(Color(hex: 0x17163F))
                        .background(.linearGradient(colors: [Color(hex: 0xB2FBE9), Color(hex: 0x83E0FF)],
                                                    startPoint: .leading, endPoint: .trailing), in: Capsule())
                        .shadow(color: .cyan.opacity(over ? 0.32 : 0.12), radius: 12, y: 4)
                        .scaleEffect(over && motion ? 1.025 : 1)
                        .animation(motion ? .snappy(duration: 0.22) : nil, value: over)
                    }.buttonStyle(.plain).onHover { over = $0 }
                    Button { store.openSettings(store.criteria.wideMap && store.criteria.folder == nil ? .scans : .files) } label: {
                        Label(scope, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                            .font(.callout).foregroundStyle(.white.opacity(0.73))
                    }.buttonStyle(.plain).help(store.criteria.folder ?? "Change scan options")
                }.frame(maxWidth: 330, alignment: .leading)
            }
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                ShortcutTile(page: .space, hint: "Folder sizes", motion: motion)
                ShortcutTile(page: .files, hint: "Duplicates & large files", motion: motion)
                ShortcutTile(page: .login, hint: "Memory & CPU", motion: motion)
            }
            Label("Scans are read-only. You choose what goes to Trash.", systemImage: "checkmark.shield")
                .font(.callout).foregroundStyle(.white.opacity(0.72))
        }.padding(.horizontal, 36).padding(.vertical, 26).frame(maxWidth: 940)
            .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.white)
    }
}

private struct UsageDial: View {
    let disk: Disk?
    let error: String?
    let motion: Bool
    let refresh: () -> Void
    @State private var appeared = false
    @State private var hovering = false

    var body: some View {
        let amount = disk?.fraction ?? 0
        let accent = Color(hex: 0x84F3E3)
        let gradient = AngularGradient(colors: [accent, .cyan, Color(hex: 0xA292FF), Color(hex: 0xFAAAEB), accent], center: .center)
        ZStack {
            Circle().fill(.linearGradient(colors: [.black.opacity(0.1), .white.opacity(0.05)],
                                         startPoint: .top, endPoint: .bottom))
                .overlay(Circle().stroke(.white.opacity(0.16)))
            Circle().stroke(.white.opacity(0.39), style: StrokeStyle(lineWidth: 6, dash: [1, 6])).padding(12)
            Circle().stroke(.black.opacity(0.21), lineWidth: 14).padding(31)
            Circle().trim(from: 0, to: appeared || !motion ? amount : 0)
                .stroke(gradient, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90)).padding(31)
                .shadow(color: accent.opacity(0.27), radius: 8)
                .animation(motion ? .easeOut(duration: 0.56) : nil, value: appeared)
                .animation(motion ? .easeOut(duration: 0.3) : nil, value: amount)
            Circle().fill(.linearGradient(colors: [Color(hex: 0x292D6F), Color(hex: 0x191738)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().stroke(.white.opacity(0.15))).padding(46)
            VStack(spacing: 6) {
                Text("Mac storage").font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                if let disk {
                    Text(amount.formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(size: 43, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("\(bytes(disk.used)) of \(bytes(disk.total)) used").lineLimit(1).minimumScaleFactor(0.75)
                    Text("\(bytes(disk.free)) free").fontWeight(.semibold).foregroundStyle(accent)
                } else {
                    Text(error ?? "Checking capacity…").font(.callout).lineLimit(3).multilineTextAlignment(.center)
                }
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold))
                        .rotationEffect(.degrees(hovering && motion ? 48 : 0))
                        .frame(width: 25, height: 25).background(.white.opacity(hovering ? 0.16 : 0.06), in: Circle())
                }.buttonStyle(.plain).onHover { hovering = $0 }.help("Refresh disk usage")
                    .animation(motion ? .easeOut(duration: 0.18) : nil, value: hovering)
            }.frame(width: 176)
        }.onAppear { appeared = true }
    }
}

private struct ShortcutTile: View {
    let page: Page
    let hint: String
    let motion: Bool
    @EnvironmentObject private var store: Store
    @State private var over = false

    var body: some View {
        Button { store.navigate(page) } label: {
            HStack(spacing: 10) {
                Image(systemName: page.symbol).font(.system(size: 22)).foregroundStyle(page.tint)
                    .frame(width: 36, height: 36).background(page.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 5) {
                    Text(page.rawValue).font(.system(size: 15, weight: .semibold))
                    Text(hint).font(.callout).foregroundStyle(.white.opacity(0.78)).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 2)
                Image(systemName: "arrow.up.right").foregroundStyle(over ? page.tint : .white.opacity(0.7))
                    .offset(x: over && motion ? 2 : 0, y: over && motion ? -2 : 0)
            }.padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 86)
                .background(.white.opacity(over ? 0.14 : 0.075), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(page.tint.opacity(over ? 0.7 : 0.24)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }
            .animation(motion ? .easeOut(duration: 0.17) : nil, value: over)
    }
}
