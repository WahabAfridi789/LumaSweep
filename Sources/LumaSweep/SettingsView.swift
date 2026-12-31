import SwiftUI
import AppKit
import ServiceManagement

private extension SettingsSection {
    var color: Color {
        switch self {
        case .general: return Color(hex: 0x6657C9)
        case .scans: return Color(hex: 0x228970)
        case .files: return Color(hex: 0x2084CA)
        case .performance: return Color(hex: 0xC25D36)
        case .storage: return Color(hex: 0x9444BE)
        case .privacy: return Color(hex: 0x4968B9)
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "Control startup, motion and sound effects."
        case .scans: return "Decide what to include and how to explore the results."
        case .files: return "Find large files, older items and possible duplicates in one folder."
        case .performance: return "Tune live memory and CPU readings for your workload."
        case .storage: return "Check if a download or project fits on your Mac."
        case .privacy: return "Manage what stays on this Mac between scans."
        }
    }
}

struct SettingsView: View {
    let section: SettingsSection
    @EnvironmentObject private var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("lensLayout") private var mapLayout: LensLayout = .bubbles
    @FocusState private var searching: Bool
    @State private var escapeMonitor: Any?
    private var matches: [SettingsSection] { SettingsSection.matching(store.settingsQuery) }
    private var previous: String { store.activeTool?.title ?? (store.page == .login && store.showingLoginItems ? "Login Items" : store.page.rawValue) }

    var body: some View {
        HStack(spacing: 0) {
            navigation
            Divider()
            if matches.isEmpty {
                ContentUnavailableView {
                    Label("No matching settings", systemImage: "magnifyingglass")
                } description: {
                    Text("Try “sound”, “duplicates” or “RAM”.")
                } actions: {
                    Button("Clear search") { store.settingsQuery = ""; searching = true }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 14) {
                            symbol(section, size: 46)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(section.rawValue).font(.system(size: 24, weight: .semibold, design: .rounded))
                                    .accessibilityAddTraits(.isHeader)
                                Text(section.subtitle).foregroundStyle(Color.ink.opacity(0.72))
                            }
                            Spacer(minLength: 0)
                        }.padding(.bottom, 3)
                        switch section {
                        case .general: general
                        case .scans: scans
                        case .files: files
                        case .performance: performance
                        case .storage: SpacePlanner()
                        case .privacy: privacy
                        }
                    }.padding(.horizontal, 32).padding(.vertical, 30)
                        .frame(maxWidth: 800).frame(maxWidth: .infinity)
                }.id(section)
            }
        }
        .foregroundStyle(Color.ink).tint(.berry)
        .toggleStyle(.switch).controlSize(.regular)
        .background(Color(hex: 0xFAF9FE))
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .padding([.top, .bottom, .trailing], 10)
        .environment(\.colorScheme, .light)
        .onAppear {
            // SwiftUI sends onExitCommand only to a focused control. Also
            // handle Escape with focus on the window, scoped to this page.
            guard escapeMonitor == nil else { return }
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                      event.window?.isMainWindow == true, event.window?.isKeyWindow == true,
                      event.window?.attachedSheet == nil, NSApp.modalWindow == nil,
                      store.canNavigate, store.settingsSection != nil else { return event }
                if let input = event.window?.firstResponder as? NSTextView, input.hasMarkedText() { return event }
                if !event.isARepeat {
                    store.exitSettings()
                    searching = false
                }
                return nil
            }
        }
        .onDisappear {
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
            escapeMonitor = nil
        }
        .onChange(of: store.settingsQuery) { _, _ in
            if !matches.contains(section), let first = matches.first { store.openSettings(first) }
        }
    }

    private func symbol(_ item: SettingsSection, size: CGFloat) -> some View {
        Image(systemName: item.symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white).frame(width: size, height: size)
            .background(item.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 10) {
                Button { store.closeSettings() } label: {
                    Image(systemName: "chevron.left").font(.headline).frame(width: 27, height: 27)
                        .background(.white, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityLabel("Back to \(previous)").help("Back to \(previous) (Esc)")
                Text("Settings").font(.system(size: 21, weight: .semibold))
            }.padding(.horizontal, 7)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search settings", text: $store.settingsQuery).textFieldStyle(.plain).focused($searching)
                    .onExitCommand { store.exitSettings(); searching = false }
                if !store.settingsQuery.isEmpty {
                    Button { store.settingsQuery = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                }
            }.padding(.horizontal, 10).frame(height: 34)
                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(searching ? Color.berry : Color.ink.opacity(0.09)))
                .padding(.horizontal, 5)
                .background { Button("") { searching = true }.keyboardShortcut("f").hidden() }
            VStack(spacing: 4) {
                ForEach(matches) { item in
                    let active = item == section
                    Button {
                        searching = false
                        store.settingsQuery = ""
                        store.openSettings(item)
                    } label: {
                        HStack(spacing: 10) {
                            symbol(item, size: 25)
                            Text(item.rawValue).font(.system(size: 13, weight: active ? .semibold : .medium))
                                .lineLimit(1).minimumScaleFactor(0.9)
                            Spacer(minLength: 0)
                            if active { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(item.color) }
                        }.padding(.horizontal, 10).frame(height: 44)
                            .background(active ? item.color.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 11))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .leading, spacing: 10) {
                Button { store.panel = .help } label: {
                    Label("How LumaSweep works", systemImage: "questionmark.circle")
                }.buttonStyle(.plain).font(.callout.weight(.medium))
                if Bundle.main.bundleIdentifier == "local.lumasweep.mac",
                   let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    Text("LumaSweep \(version)  ·  Build \(build)").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.leading, 9)
        }.padding(.horizontal, 13).padding(.vertical, 26)
            .frame(width: 234).frame(maxHeight: .infinity)
            .background(Color(hex: 0xF1EFF8))
    }

    @ViewBuilder private var general: some View {
        let enabled = store.login == .enabled || store.login == .requiresApproval
        SettingsGroup("Startup & appearance") {
            SettingRow("Open at login", store.loginText) {
                if store.login == .requiresApproval || store.login == .notFound {
                    Button("Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
                Toggle("Open at login", isOn: Binding(get: { enabled }, set: { store.approval = $0 }))
                    .labelsHidden().disabled(store.login == .notFound)
            }
            Divider()
            SettingRow("Menu bar monitor", "Read live Mac stats while the menu is open.") {
                Toggle("Menu bar monitor", isOn: $store.menuBarEnabled).labelsHidden()
            }
            Divider()
            SettingRow("Storage Guardian", "Track folder growth and low space in Timeline.") {
                Button("Open Timeline") { store.showTool(.timeline) }
            }
            Divider()
            UpdateSettingsRow(center: store.updates)
            Divider()
            SettingRow("Animate transitions", reduceMotion ? "Reduce Motion is active in macOS." : "Animate navigation and hover effects.") {
                Toggle("Animate transitions", isOn: $store.animations).labelsHidden()
            }
        }
        SettingsGroup("Sound") {
            SettingRow("Sound effects", "Play short cues for scans and cleanup.") {
                Toggle("Sound effects", isOn: $store.sound).labelsHidden()
            }
            Divider()
            SettingRow("Effect volume") {
                Slider(value: $store.volume, in: 0.05...1, step: 0.01)
                    .frame(maxWidth: 180).accessibilityLabel("Effect volume")
                Text(store.volume.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().frame(width: 42)
                Button("Test sound") { store.cue(.complete) }
            }.disabled(!store.sound)
            Divider()
            SettingRow("Navigation clicks", "Play a soft click when switching sections.") {
                Toggle("Navigation clicks", isOn: $store.navigationSounds).labelsHidden()
            }.disabled(!store.sound)
        }
    }

    @ViewBuilder private var scans: some View {
        SettingsGroup("Smart Care") {
            SettingRow("Scan depth", "Deep also checks developer files, backups, app data and shared caches.") {
                Picker("Scan depth", selection: store.scanOption(\.deep)) {
                    Text("Quick").tag(false)
                    Text("Deep").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 152)
            }
            Divider()
            SettingRow("Remember scan options", "Save depth, file thresholds and comparison preferences. Choose a folder and wider mapping separately each session.") {
                Toggle("Remember scan options", isOn: $store.rememberOptions).labelsHidden()
            }
        }
        SettingsGroup("Space Lens") {
            SettingRow("Map layout", "Switch layouts here or directly on the map.") {
                Picker("Map layout", selection: $mapLayout) {
                    ForEach(LensLayout.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 172)
            }
            Divider()
            SettingRow("Wider map", store.criteria.deep
                       ? "Include home, hidden files, apps and shared folders in general scans. macOS may ask for access."
                       : "Choose Deep to include more locations in the map.") {
                Toggle("Wider map", isOn: store.scanOption(\.wideMap)).labelsHidden().disabled(!store.criteria.deep)
            }
        }
        SettingsNote("Mapping a location never makes its files eligible for cleanup.")
    }

    @ViewBuilder private var files: some View {
        SettingsGroup("Personal folder") {
            SettingRow("My Clutter", store.criteria.folder ?? "No folder selected. Choose a local folder inside your home.") {
                if store.criteria.folder != nil {
                    Button("Remove") { store.scanOption(\.folder).wrappedValue = nil }
                }
                Button(store.criteria.folder == nil ? "Choose folder…" : "Change…") { store.chooseFolder() }
            }
            Divider()
            SettingRow("Large files", "Include files at least this size.") {
                Picker("Large files", selection: store.scanOption(\.megabytes)) {
                    ForEach(Criteria.sizes, id: \.self) { Text(bytes(Int64($0) * 1_000_000)).tag($0) }
                }.labelsHidden().frame(width: 135)
            }
            Divider()
            SettingRow("Older files", "Also include files unmodified for this long.") {
                Picker("Older files", selection: store.scanOption(\.days)) {
                    ForEach(Criteria.ages, id: \.self) { Text("\($0) days").tag($0) }
                }.labelsHidden().frame(width: 135)
            }
        }
        SettingsGroup("Duplicates & similar images") {
            SettingRow("Compare file contents", "Read local files and decode image previews. Turn off for a metadata-only check.") {
                Toggle("Compare file contents", isOn: store.scanOption(\.compare)).labelsHidden()
            }
            Divider()
            SettingRow("Compare files larger than") {
                Picker("Compare files larger than", selection: store.scanOption(\.minimumKB)) {
                    ForEach(Criteria.minimums, id: \.self) { Text(bytes(Int64($0) * 1000)).tag($0) }
                }.labelsHidden().frame(width: 135)
            }.disabled(!store.criteria.compare)
        }
    }

    @ViewBuilder private var performance: some View {
        SettingsGroup("Live readings") {
            SettingRow("Update interval", "Longer intervals take fewer samples and can miss short spikes.") {
                Picker("Update interval", selection: $store.sampleInterval) {
                    ForEach(SampleInterval.allCases, id: \.self) { Text("\($0.rawValue) sec").tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 195)
            }
            Divider()
            SettingRow("Sort running apps by", "Sorting the live list updates this choice too.") {
                Picker("Sort running apps by", selection: $store.usageOrder) {
                    ForEach(UsageOrder.allCases, id: \.self) { Text($0 == .growth ? "Memory change" : $0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 155)
            }
        }
        SettingsGroup("Memory & CPU") {
            SettingRow("Investigate a slowdown", "Set a baseline, repeat the slow task, then sort by Change to see which apps grew.") {
                Button("Open Performance") { store.navigate(.login) }
            }
        }
        SettingsNote("Performance, Mac Health and the menu bar sample only while visible. App usage history stays in memory.")
    }

    @ViewBuilder private var privacy: some View {
        SettingsGroup("Cleanup protection") {
            SettingRow("Excluded paths", "\(store.savedPaths.count) saved on this Mac  ·  \(store.selection.exclusions.count - store.savedPaths.count) for this session") {
                Button("Manage exclusions") { store.navigate(.excluded) }
            }
        }
        SettingsNote("Excluded files stay out of cleanup selections. Scans can still measure them and compare their contents.")
        SettingsGroup("This session") {
            SettingRow("Clear scan data", "Release Smart Care results, maps, selections and previews. Saved Detective baselines, Timeline and archive history are managed separately.") {
                Button("Clear scan data…") { store.startOver = true }.disabled(!store.hasScanData)
            }
        }
        SettingsNote("Scans run locally. LumaSweep sends no file lists, performance readings or analytics.", icon: "lock.shield")
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .padding(.horizontal, 17)
                .background(.white, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.ink.opacity(0.085)))
                .shadow(color: Color.ink.opacity(0.025), radius: 5, y: 2)
        }
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    let detail: String?
    let control: Control

    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(Color.ink.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }.frame(minHeight: 34).padding(.vertical, 13)
    }
}

struct SettingsNote: View {
    let text: String
    let icon: String
    init(_ text: String, icon: String = "info.circle") { self.text = text; self.icon = icon }

    var body: some View {
        Label(text, systemImage: icon).font(.callout).foregroundStyle(Color.ink.opacity(0.72))
            .fixedSize(horizontal: false, vertical: true)
    }
}
