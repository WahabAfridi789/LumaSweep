import SwiftUI
import AppKit

#if !LUMA_PROBE
@main
struct LumaSweep: App {
    @StateObject private var store = Store()
    var body: some Scene {
        Window("LumaSweep", id: "main") {
            RootView().environmentObject(store)
                .onAppear { store.refresh(); store.timeline.start(); store.updates.checkIfDue(); NSApp.activate(ignoringOtherApps: true) }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.refresh(); store.updates.checkIfDue() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 670)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    store.showTool(.updates)
                    store.updates.check()
                }.disabled(!store.canNavigate)
            }
            CommandGroup(replacing: .newItem) {
                Button("Scan") { store.scan() }.keyboardShortcut("r")
                    .disabled(!store.canNavigate || store.showingPerformance || store.settingsSection != nil || store.activeTool != nil)
            }
            CommandMenu("Go") {
                ForEach(Array(Page.navigation.enumerated()), id: \.element.id) { index, target in
                    Button(target.rawValue) { store.navigate(target) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                        .disabled(!store.canNavigate)
                }
                Divider()
                ForEach(MacTool.allCases) { tool in
                    Button(tool.title) { store.showTool(tool) }
                        .keyboardShortcut(tool.key, modifiers: [.command, .shift])
                        .disabled(!store.canNavigate)
                }
                if store.settingsSection != nil {
                    Divider()
                    Button(store.settingsQuery.isEmpty ? "Back from Settings" : "Clear Settings Search") {
                        store.exitSettings()
                    }.disabled(!store.canNavigate)
                }
            }
            CommandGroup(replacing:.appSettings) {
                Button("Settings…") { store.openSettings() }.keyboardShortcut(",")
                    .disabled(!store.canNavigate)
            }
            CommandGroup(replacing: .help) {
                Button("How LumaSweep Works") { store.panel = .help }.disabled(!store.canNavigate)
            }
        }
        MenuBarExtra("LumaSweep", systemImage: "speedometer", isInserted: $store.menuBarEnabled) {
            StatusPanel().environmentObject(store)
        }
        .menuBarExtraStyle(.window)
    }
}

#endif

struct RootView: View {
    @EnvironmentObject var store: Store

    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        let motion = !reduce && store.animations
        ZStack {
            // Keep a single background. Crossfading two full-screen gradient
            // stacks is unnecessary behind the opaque results browser.
            Surface(page: store.settingsSection == nil ? (store.activeTool?.background ?? store.page) : .home)
            HStack(spacing: 0) {
                Sidebar().frame(width: store.compact ? 72 : 210).disabled(store.busy || store.toolBusy)
                Group {
                if store.busy {
                    Working()
                } else if let section = store.settingsSection {
                    SettingsView(section: section)
                } else if let tool = store.activeTool {
                    ToolWorkspace(tool: tool)
                } else if store.page == .home, store.report != nil {
                    Dashboard()
                } else if store.page == .home {
                    HomeStart()
                } else if store.showingPerformance {
                    PerformanceView(monitor: store.performance)
                } else if !store.compact {
                    Welcome()
                } else if store.page == .space {
                    DeferredContent { SpaceLens() }.id(store.lensCatalog?.id)

                } else {
                    BrowserPane()
                        .background(Color(hex: 0xfcfbff), in: RoundedRectangle(cornerRadius: 17))
                        .buttonStyle(PanelButtonStyle())
                        .padding([.top,.bottom,.trailing],10)
                        .environment(\.colorScheme, .light)
                        .foregroundStyle(Color.ink)
                        .tint(.berry)
                }
                }
                .modifier(Reveal(motion:motion && !store.compact))
                .id(store.compact && store.page != .space ? "browser" : "\(store.page.rawValue)-\(store.busy)-\(store.report != nil)")
            }
        }
        .frame(minWidth: 1000, minHeight: 625)
        .ignoresSafeArea()
        .environmentObject(store.picks)
        .preferredColorScheme(.dark)
        .sheet(item: $store.panel) { which in
            SheetView(which: which).environmentObject(store)
        }
        .alert((store.showingPerformance || store.settingsSection != nil) ? "Clear scan data from memory?" : "Start over?",isPresented:$store.startOver) {
            Button("Cancel",role:.cancel) {}
            Button((store.showingPerformance || store.settingsSection != nil) ? "Clear Scan Data" : "Start Over") { store.reset() }
        } message: {
            Text("Clear LumaSweep’s scan results, map, comparisons, previews and selections? Your files, exclusions and folder choice stay in place.")
        }
        .alert("Change scan options?", isPresented: Binding(
            get: { store.pendingOptions != nil }, set: { if !$0 { store.pendingOptions = nil } }
        ), presenting: store.pendingOptions) { next in
            Button("Cancel", role: .cancel) {}
            Button("Apply and Clear Results", role: .destructive) { store.criteria = next }
        } message: { _ in
            Text("This clears the current results, map, comparisons and selections. Your files and exclusions stay in place.")
        }
        .alert("LumaSweep couldn’t finish", isPresented: Binding(get:{store.error != nil},set:{if !$0 { store.error = nil }})) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.error ?? "") }
        .alert(store.approval == true ? "Open LumaSweep at login?" : "Stop opening LumaSweep at login?",
               isPresented: Binding(get:{store.approval != nil},set:{ if !$0 { store.approval = nil } }),
               presenting: store.approval) { value in
            Button("Cancel", role: .cancel) {}
            Button(value ? "Enable" : "Disable") { store.setLogin(value) }
        } message: { _ in Text("This changes only LumaSweep’s login setting. Storage Timeline can take readings automatically if you enable it.") }
    }
}

struct Sidebar: View {
    @EnvironmentObject var store: Store
    @State private var hovering: Page?
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        let compact = store.compact
        VStack(alignment:.leading,spacing:4) {
            ForEach(Page.primary) { row($0) }
            toolLink(.downloads, compact: compact)
            toolLink(.developer, compact: compact)
            toolLink(.health, compact: compact)
            Spacer(minLength:12)
            ForEach(Page.utilities) { row($0) }
            HStack(spacing:8) {
                Button { store.openSettings() } label: { Image(systemName:"gearshape").frame(width:22,height:21) }
                    .background(.white.opacity(store.settingsSection == nil ? 0 : 0.16),
                                in: RoundedRectangle(cornerRadius: 14).inset(by: -10))
                    .accessibilityLabel("Settings").accessibilityAddTraits(store.settingsSection == nil ? [] : .isSelected)
                    .help("Settings (⌘,)")
                UpdateIndicator(center: store.updates)
                if !compact {
                    Button { store.panel = .help } label: { Image(systemName:"questionmark.circle").frame(width:22,height:21) }
                        .help("How LumaSweep works")
                    Spacer()
                    Button { store.sound.toggle(); store.cue(.complete) } label: {
                        Image(systemName:store.sound ? "speaker.wave.2" : "speaker.slash").frame(width:23,height:21)
                    }.help(store.sound ? "Mute sounds" : "Enable sounds")
                }
            }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.75)).padding(.horizontal,11).padding(.top,3)
        }
        .foregroundStyle(.white).padding(.horizontal,14).padding(.top,compact ? 58 : 48).padding(.bottom,15)
        .overlay(alignment:.trailing) { Rectangle().fill(.white.opacity(compact ? 0 : 0.065)).frame(width:1) }
    }
    private func toolLink(_ tool: MacTool, compact: Bool) -> some View {
        let active = store.settingsSection == nil && store.activeTool == tool
        return Button { store.showTool(tool) } label: {
            HStack(spacing: 13) {
                Image(systemName: tool.symbol).font(.system(size: 16, weight: .medium))
                    .frame(width: 21).foregroundStyle(active ? Color.mint : Color.white.opacity(0.86))
                if !compact {
                    Text(tool.short).font(.system(size:12.5,weight:.medium))
                    Spacer(minLength: 0)
                }
            }.frame(maxWidth: .infinity).padding(.horizontal, compact ? 8 : 15).frame(height: 40)
                .background(.white.opacity(active ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(tool.title)
            .accessibilityAddTraits(active ? .isSelected : []).help(tool.title)
    }

    func row(_ item: Page) -> some View {
        let active = store.settingsSection == nil && store.activeTool == nil && store.page == item
        return Button { store.navigate(item) } label: {
            HStack(spacing:13) {
                Image(systemName:item.symbol).font(.system(size:16,weight:.medium))
                    .scaleEffect(store.animations && !reduce && hovering == item ? 1.12 : 1)
                    .foregroundStyle(.linearGradient(colors:[.white, active ? item.tint : .white.opacity(0.58)],startPoint:.top,endPoint:.bottom))
                    .shadow(color:active ? item.tint.opacity(0.6) : .black.opacity(0.35),radius:active ? 6 : 1,y:2)
                    .frame(width:21)
                    .overlay(alignment:.topTrailing) {
                        SelectionDot(item:item)
                    }
                if !store.compact {
                    Text(item.rawValue).font(.system(size:12.5,weight:.medium)).lineLimit(1)
                    Spacer(minLength:0)
                }
            }.frame(maxWidth:.infinity).padding(.horizontal,store.compact ? 8 : 15).frame(height:40)
                .background(.white.opacity(active ? 0.135 : (hovering == item ? 0.075 : 0)),in:RoundedRectangle(cornerRadius:14))
                .overlay(RoundedRectangle(cornerRadius:14).stroke(.white.opacity(active ? 0.17 : 0)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .animation(store.animations && !reduce ? .easeOut(duration: 0.16) : nil, value: hovering == item)
        .onHover { on in
            if on { hovering = item } else if hovering == item { hovering = nil }
        }
            .accessibilityLabel(item.rawValue).accessibilityAddTraits(active ? .isSelected : []).help(item.rawValue)
    }
}

private struct SelectionDot: View {
    let item: Page
    @EnvironmentObject var picks: Picks
    var body: some View {
        if item.kinds.contains(where:{ (picks.value.byKind[$0] ?? 0) > 0 }) {
            Circle().fill(item.tint).frame(width:7,height:7).offset(x:4,y:-3)
        }
    }
}

struct Working: View {
    @EnvironmentObject var store: Store
    @State private var waitingForAccess = false
    var body: some View {
        VStack(spacing:13) {
            Spacer()
            // While macOS is waiting for a choice, avoid rendering idle frames.
            Sculpture(page:store.page,running:!store.checkingFolder && !store.stopping &&
                      (!store.scanning || !waitingForAccess))
            if store.checkingFolder {
                VStack(spacing:10) {
                    Text("Checking folder access…").font(.title2)
                    Text("If macOS asks for folder access, choose Allow or Don’t Allow to continue.").font(.callout)
                }.frame(height:112)
            } else if store.scanning {
                ScanReadout(mapOnly:store.mappingFolder || store.activeTool == .detective,
                            waitingForAccess:$waitingForAccess,feed:store.feed)
            } else {
                MoveReadout(feed:store.feed,total:store.movingTotal)
            }
            Spacer()
            ScanButton(text:store.stopping ? "Stopping" : "Stop") { store.stop() }.disabled(store.stopping)
        }.padding(.bottom,14).frame(maxWidth:.infinity,maxHeight:.infinity).foregroundStyle(.white)
    }
}

private struct ScanReadout: View {
    let mapOnly: Bool
    @Binding var waitingForAccess: Bool
    @ObservedObject var feed: ProgressFeed
    var body: some View {
        let progress = feed.update
        VStack(spacing:9) {
            Text(progress.label).font(.system(size:24,weight:.medium)).lineLimit(1)
            Text(progress.location.isEmpty ? "Checking local files…" : progress.location)
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).frame(maxWidth:590)
            HStack(spacing:9) {
                if waitingForAccess {
                    Image(systemName:"hourglass").accessibilityHidden(true)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text("\(progress.visited.formatted()) entries checked  ·  Read-only scan").monospacedDigit()
            }
            Text(mapOnly ? "Folder sizes only  ·  No cleanup" : "Caches & logs found   \(bytes(progress.routineBytes ?? 0))")
                .font(.system(size:15,weight:.semibold)).monospacedDigit()
                .foregroundStyle(Color(hex:0x9af6dc))
        }.frame(height:112).transaction { $0.animation = nil }
        .overlay(alignment:.bottom) {
            if waitingForAccess {
                Label("Still waiting for a folder. If macOS asks for access, choose Allow or Don’t Allow to continue.",systemImage:"hand.raised")
                    .font(.callout).foregroundStyle(.yellow).offset(y:29)
            }
        }
        .task(id:progress) {
            if waitingForAccess { waitingForAccess = false }
            guard progress.label == "Measuring storage" || (mapOnly && progress.label == "Preparing") else { return }
            do {
                try await Task.sleep(for:.seconds(5))
                try Task.checkCancellation()
                waitingForAccess = true
            } catch { /* Progress resumed, or the view closed. */ }
        }
    }
}

private struct MoveReadout: View {
    @ObservedObject var feed: ProgressFeed
    let total: Int
    var body: some View {
        VStack(spacing:10) {
            Text("Moving files to Trash").font(.largeTitle)
            Text("\(feed.moved) of \(total) checked").monospacedDigit()
            ProgressView(value:Double(feed.moved),total:Double(max(1,total))).frame(width:290)
            Text("Stopping leaves any completed moves in Trash.").foregroundStyle(.secondary)
        }.frame(height:112)
    }
}

// Animate a compositor transform after the new page has its final width.
// Never tween the split layout, lists, text wrapping or sidebar width.
struct Reveal: ViewModifier {
    let motion: Bool
    @State private var ready: Bool
    init(motion: Bool) {
        self.motion = motion
        _ready = State(initialValue: !motion)
    }
    func body(content: Content) -> some View {
        content.opacity(ready || !motion ? 1 : 0.72)
            .offset(y:ready || !motion ? 0 : 5)
            .onAppear {
                guard !ready else { return }
                withAnimation(motion ? .easeOut(duration:0.17) : nil) { ready = true }
            }
    }
}

struct PanelButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    var emphasis = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:emphasis ? 13 : 12,weight:emphasis ? .semibold : .medium))
            .foregroundStyle(emphasis ? Color.white : Color.ink)
            .padding(.horizontal,emphasis ? 15 : 9).frame(height:emphasis ? 34 : 24)
            .background(emphasis ? Color.berry : Color(hex:0xeae7f2),in:RoundedRectangle(cornerRadius:emphasis ? 10 : 7))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.42)
    }
}
