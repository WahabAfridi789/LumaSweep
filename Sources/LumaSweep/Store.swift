import SwiftUI
import ServiceManagement

enum Page: String, Identifiable, CaseIterable {
    case home = "Smart Care", cleanup = "Cleanup", apps = "Applications", space = "Space Lens"
    case files = "My Clutter", login = "Performance"
    case excluded = "My Tools", activity = "My Activity"
    static let primary: [Page] = [.home, .cleanup, .login, .apps, .files, .space]
    static let utilities: [Page] = [.excluded, .activity]
    static let navigation = primary + utilities
    var id: Self { self }
    var symbol: String {
        switch self {
        case .home: return "desktopcomputer"
        case .space: return "internaldrive.fill"
        case .cleanup: return "opticaldisc.fill"
        case .apps: return "square.stack.3d.up.fill"
        case .files: return "folder.fill"
        case .login: return "bolt.fill"
        case .excluded: return "square.3.layers.3d"
        case .activity: return "clock.arrow.circlepath"
        }
    }
    var tint: Color {
        switch self {
        case .home: return Color(hex: 0xff9fdb)
        case .space: return Color(hex: 0xab91ff)
        case .cleanup: return Color(hex: 0x72f6cd)
        case .apps: return Color(hex: 0x8dc5ff)
        case .files: return Color(hex: 0x6eeaff)
        case .login: return Color(hex: 0xffb887)
        default: return Color(hex: 0xdac2ff)
        }
    }
    var kinds: [Kind] {
        switch self {
        case .cleanup: return [.cache,.temp,.logs,.machineCache,.machineLog,.generated,.builds,.modules,.backups,.archives,.languages]
        case .apps: return [.leftover,.broken,.support]
        case .files: return [.large, .old, .both, .installer,.duplicate,.similar]
        case .login: return [.agent,.damagedAgent]
        default: return []
        }
    }
    var title: String {
        switch self {
        case .cleanup: return "Junk Cleanup"
        case .apps: return "App Leftovers"
        case .login: return "Login Items"
        default: return rawValue
        }
    }
    var hue: Color {
        switch self {
        case .cleanup: return Color(hex:0x4caa50)
        case .login: return Color(hex:0xef7931)
        case .apps: return Color(hex:0x4188f3)
        case .files: return Color(hex:0x36bdb0)
        case .space: return Color(hex:0x8852ed)
        default: return Color(hex:0xc643ea)
        }
    }
    var hint: String {
        switch self {
        case .cleanup: return "Review caches, logs and old build files. Locked entries are informational."
        case .apps: return "Review suspected app leftovers and unreadable preferences. All settings and support data stay protected."
        case .files: return "Choose a local folder. Personal files require individual selection and an extra confirmation."
        case .login: return "Login items and startup helpers. Use System Settings to manage third-party apps."
        default: return ""
        }
    }
}

enum Panel: Int, Identifiable {
    case confirm, errors, help, receipt
    var id: Self { self }
}

enum Order: String, CaseIterable { case size = "Largest", age = "Oldest", name = "Name" }

struct LoginHooks {
    var status: () -> SMAppService.Status = { SMAppService.mainApp.status }
    var change: (Bool) throws -> Void = { enabled in
        if enabled { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
    }
}

// Publish checkbox mutations only to views that actually display selections.
// A session exclusion also changes the result set and invalidates its query.
@MainActor
final class Picks: ObservableObject {
    @Published fileprivate(set) var value = Selection()
}

@MainActor
final class Store: ObservableObject {
    @Published var page: Page = .home {
        didSet { if page != oldValue { resetQuery() } }
    }
    private func resetQuery() {
        if !search.isEmpty { search = "" }
        if filter != nil { filter = nil }
        if group != nil { group = nil }
        if pageIndex != 0 { pageIndex = 0 }
    }
    @Published var panel: Panel? {
        didSet { if oldValue == .confirm && panel != .confirm { pending = Plan(items:[]) } }
    }
    let preferences: UserDefaults?
    @Published var settingsQuery = ""
    @Published var settingsSection: SettingsSection? {
        didSet { if settingsSection == nil && !settingsQuery.isEmpty { settingsQuery = "" } }
    }
    @Published var pendingOptions: Criteria?
    @Published var rememberOptions = false {
        didSet { saveScanOptions() }
    }
    @Published var sampleInterval = SampleInterval.fast {
        didSet { preferences?.set(sampleInterval.rawValue, forKey: "performanceInterval") }
    }
    @Published var usageOrder = UsageOrder.memory {
        didSet { preferences?.set(usageOrder.rawValue, forKey: "usageOrder") }
    }
    @Published var projectSize = ""
    @Published var reserveGB = 10 {
        didSet { preferences?.set(reserveGB, forKey: "reserveGB") }
    }
    @Published var sound = true {
        didSet {
            preferences?.set(sound, forKey: "effects")
            if !sound { player.stop() }
        }
    }
    private let player = FeedbackPlayer()
    @Published var volume = 0.32 {
        didSet { preferences?.set(volume, forKey: "cueVolume") }
    }
    @Published var navigationSounds = false {
        didSet { preferences?.set(navigationSounds, forKey: "navigationCues") }
    }
    @Published var animations = true {
        didSet { preferences?.set(animations, forKey: "motion") }
    }
    @Published var startOver = false
    @Published var showingLoginItems = false
    var showingPerformance: Bool { activeTool == nil && page == .login && !showingLoginItems }
    let performance = PerformanceMonitor()
    let updates: UpdateCenter
    @Published var assistantTarget = "5"
    let timeline: StorageTimeline
    @Published private(set) var activeTool: MacTool?
    @Published var toolBusy = false
    var galleryPreview = false
    @Published private var menuBarVisible = false
    var menuBarEnabled: Bool {
        get { menuBarVisible }
        set {
            // MenuBarExtra can write its current visibility back during scene updates.
            // Publishing an unchanged value here restarts that same update.
            guard newValue != menuBarVisible else { return }
            menuBarVisible = newValue
            preferences?.set(newValue, forKey: "menuBarMonitor")
        }
    }
    func showTool(_ tool: MacTool) {
        guard canNavigate else { return }
        settingsSection = nil
        if activeTool != tool { cue(.navigate) }
        activeTool = tool
    }
    var compact: Bool {
        if busy { return false }
        if settingsSection != nil || activeTool != nil { return true }
        if page == .space { return lensCatalog != nil }
        if [.excluded,.login,.activity].contains(page) { return true }
        return report != nil && page != .home && (page != .files || folderIsCurrent)
    }
    func cue(_ event: FeedbackEvent) {
        guard sound, layout == .current, event != .navigate || navigationSounds else { return }
        player.play(event, volume: volume)
    }
    private(set) var comparison = ScanComparison()
    private(set) var afterCleanup = false
    func reset() {
        comparison = ScanComparison()
        afterCleanup = false
        report = nil
        Task { await ThumbnailPool.shared.clear() }
        if lastScan != nil { lastScan = nil }
        resetQuery()
    }
    @Published var error: String?
    @Published var disk: Disk?
    @Published var diskIssue: String?
    // Invalidate synchronously. Changing a threshold can immediately unmount
    // the current results view, before its onChange callback would execute.
    @Published var criteria = Criteria() {
        didSet {
            if !criteria.deep && criteria.wideMap { criteria.wideMap = false }
            if criteria != oldValue && criteria != lastScan { reset() }
            if rememberOptions && criteria.savedOptions != oldValue.savedOptions { saveScanOptions() }
        }
    }
    let picks = Picks()
    var selection: Selection {
        get { picks.value }
        set {
            if newValue.exclusionVersion != picks.value.exclusionVersion {
                objectWillChange.send()
                comparison = ScanComparison()
                stats = catalog?.statistics(excluding:newValue.exclusions) ?? Statistics()
            }
            picks.value = newValue
        }
    }
    @Published private(set) var catalog: Catalog?
    private(set) var stats = Statistics()
    // A folder map never supplies entries to the cleanup plan. Preserve the
    // previous review (including exclusions and selections) while browsing it.
    @Published private(set) var mapRoot: String?
    @Published private(set) var folderCatalog: Catalog?
    let lensHover = LensHover()
    private(set) var folderChanges: FolderChanges?
    private(set) var detective: SpaceDetective?
    private(set) var previousReading: DetectiveReading?
    @Published private(set) var savedReading: DetectiveReading?
    var lensDestination: SpaceNode?

    func saveDetectiveReading() {
        guard let reading = detective?.reading, !reading.sizes.isEmpty,
              let data = try? JSONEncoder().encode(reading) else { return }
        preferences?.set(data, forKey: DetectiveReading.key)
        savedReading = reading
    }

    func forgetDetectiveReading() {
        preferences?.removeObject(forKey: DetectiveReading.key)
        savedReading = nil
    }

    func inspectInLens(_ node: SpaceNode? = nil, changes: Bool = false) {
        guard canNavigate, activeTool == .detective, detective != nil else { return }
        lensDestination = node
        showingFolderChanges = changes && folderChanges != nil
        navigate(.space)
    }

    @Published var showingFolderChanges = false
    func showFolderMap(_ folder: String, catalog: Catalog, changes: FolderChanges? = nil,
                       openChanges: Bool = false, detective: SpaceDetective? = nil) {
        let previous = self.detective?.reading
        mapRoot = folder
        replaceFolderCatalog(catalog)
        self.detective = detective
        previousReading = detective == nil ? nil : previous
        folderChanges = changes
        showingFolderChanges = openChanges && changes != nil
    }
    var lensCatalog: Catalog? { mapRoot == nil ? catalog : folderCatalog }
    var mappingFolder: Bool { activeTool == nil && page == .space && mapRoot != nil }
    var issueCatalog: Catalog? { mappingFolder ? folderCatalog : catalog }
    var issueReport: Report? { issueCatalog?.report }
    func closeFolderMap() {
        guard !busy, mapRoot != nil else { return }
        mapRoot = nil
        replaceFolderCatalog(nil)
    }
    private func replaceFolderCatalog(_ next: Catalog?) {
        showingFolderChanges = false
        folderChanges = nil
        lensDestination = nil
        detective = nil
        previousReading = nil
        let old = folderCatalog
        folderCatalog = next
        old?.retire()
    }
    var report: Report? {
        get { catalog?.report }
        set { install(newValue.map { Catalog($0,layout:layout) }) }
    }
    private func install(_ next: Catalog?) {
        closeFolderMap()
        let old = catalog
        if !selection.selected.isEmpty { selection.clear() }
        if !pending.items.isEmpty { pending = Plan(items:[]) }
        stats = next?.statistics(excluding:selection.exclusions) ?? Statistics()
        catalog = next
        old?.retire()
    }
    let feed = ProgressFeed()
    @Published private(set) var scanning = false
    @Published private(set) var moving = false
    var progress: ProgressUpdate? { scanning ? feed.update : nil }
    var moveCount: Int? { moving ? feed.moved : nil }
    private(set) var movingTotal = 0
    @Published var stopping = false
    @Published var outcome: Outcome?
    @Published var search = "" { didSet { if pageIndex != 0 { pageIndex = 0 } } }
    @Published var group: String? { didSet { if pageIndex != 0 { pageIndex = 0 } } }
    @Published var filter: Kind? { didSet { if pageIndex != 0 { pageIndex = 0 } } }
    @Published var order = Order.size { didSet { if pageIndex != 0 { pageIndex = 0 } } }
    @Published var pageIndex = 0
    @Published var approval: Bool?
    @Published var login: SMAppService.Status = .notFound
    @Published var pending = Plan(items: [])
    @Published var lastScan: Criteria?
    @Published var history: [String] = []

    let layout: HomeLayout
    private var operation: Task<Void, Never>?
    private var token = UUID()
    var busy: Bool { scanning || moving || checkingFolder }
    @Published private(set) var checkingFolder = false
    var plan: Plan { catalog?.plan(for:selection) ?? Plan(items:[]) }
    var folderIsCurrent: Bool { criteria.folder != nil && criteria == lastScan }
    let pageSize = 100

    private let mover: TrashMoving
    private let loginHooks: LoginHooks
    @Published private var memory: PathMemory
    var savedPaths: Set<String> { memory.paths }

    func rememberExclusion(_ item: Entry) {
        guard !busy, panel == nil, !mappingFolder, catalog?.entry(item.path) == item else { return }
        selection.exclude(item)
        keepExclusion(item.path, saved: true)
    }

    func keepExclusion(_ path: String, saved: Bool) {
        guard !busy, panel == nil, selection.exclusions.contains(path) else { return }
        memory.update(path, remember: saved)
    }

    func allowPath(_ path: String) {
        guard !busy, panel == nil else { return }
        memory.update(path, remember: false)
        selection.allow(path)
    }

    init(layout: HomeLayout = .current, mover: TrashMoving = MacTrash(), loginHooks: LoginHooks = LoginHooks(),
         exclusionDefaults: UserDefaults? = nil, preferences: UserDefaults? = nil) {
        let defaults = preferences ?? (layout == .current ? UserDefaults.standard : nil)
        self.preferences = defaults
        self.updates = UpdateCenter(preferences: defaults, enabled: layout == .current)
        self.timeline = StorageTimeline(preferences: defaults)
        self.savedReading = DetectiveReading.load(defaults)
        self.layout = layout
        self.mover = mover
        self.loginHooks = loginHooks
        let saved = PathMemory(preferences: exclusionDefaults ?? (layout == .current ? .standard : nil))
        self.memory = saved
        if let defaults {
            menuBarVisible = defaults.bool(forKey: "menuBarMonitor")
            sound = defaults.object(forKey: "effects") as? Bool ?? true
            navigationSounds = defaults.bool(forKey: "navigationCues")
            animations = defaults.object(forKey: "motion") as? Bool ?? true
            if let level = defaults.object(forKey: "cueVolume") as? Double, (0.05...1).contains(level) { volume = level }
            sampleInterval = SampleInterval(rawValue: defaults.integer(forKey: "performanceInterval")) ?? .fast
            usageOrder = UsageOrder(rawValue: defaults.string(forKey: "usageOrder") ?? "") ?? .memory
            if let reserve = defaults.object(forKey: "reserveGB") as? Int, SpacePlan.reserves.contains(reserve) {
                reserveGB = reserve
            }
            if let saved = defaults.dictionary(forKey: "scanOptions") as? [String: Int] {
                criteria = Criteria.restoring(saved)
                rememberOptions = true
            }
        }
        picks.value = Selection(exclusions: saved.paths)
    }
    /// Tool actions can invalidate general scan candidates and a folder map.
    /// Keep user preferences and exclusions but discard the obsolete results.
    func reconcileToolChange() {
        if hasScanData {
            reset()
            record("Scan results cleared after a file change. Scan again for current sizes.")
        }
        if layout == .current { refresh() }
    }
    func refresh() {
        do {
            let next = try Disk.read(home: layout.home)
            if next.total != disk?.total || next.free != disk?.free { disk = next }
            if diskIssue != nil { diskIssue = nil }
        } catch {
            if disk != nil { disk = nil }
            if diskIssue != error.localizedDescription { diskIssue = error.localizedDescription }
        }
        let status = loginHooks.status()
        if status != login { login = status }
    }
    func record(_ message: String) {
        let time = Date().formatted(date: .omitted, time: .shortened)
        history.insert("\(time)   \(message)", at: 0)
    }
    var canNavigate: Bool { !busy && !toolBusy && pendingOptions == nil && panel == nil && approval == nil && !startOver && error == nil }
    func navigate(_ target: Page, loginItems: Bool = false) {
        guard canNavigate else { return }
        settingsSection = nil
        activeTool = nil
        if target == .login { showingLoginItems = loginItems }
        guard page != target else { return }
        page = target
        cue(.navigate)
    }
    func summary(_ section: Page) -> Summary { stats.pages[section] ?? Summary() }
    var junk: Summary { summary(.cleanup) }
    func hasSelection(_ page: Page) -> Bool {
        page.kinds.contains { (selection.byKind[$0] ?? 0) > 0 }
    }
    func query(_ scope: Kind? = nil) -> FileQuery {
        FileQuery(page:page,kind:scope ?? filter,folder:group,order:order,text:search)
    }
    // Synchronous adapters for model tests. Live views use cancellable QueryPane.
    var groups: [FolderTotal] {
        (try? catalog?.rows(query(),excluding:selection.exclusions).folders) ?? []
    }
    var visibleItems: [Entry] {
        guard let catalog, let rows = try? catalog.rows(query(),excluding:selection.exclusions) else { return [] }
        return rows.indices.map { catalog.report.items[$0] }
    }
    func chooseFolder() {
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = false
        dialog.canChooseDirectories = true
        dialog.allowsMultipleSelection = false
        dialog.resolvesAliases = false
        dialog.prompt = "Choose Folder"
        if page == .space && settingsSection == nil {
            dialog.directoryURL = URL(fileURLWithPath:layout.home,isDirectory:true)
            dialog.showsHiddenFiles = true
            dialog.message = "Choose your home folder or a local subfolder, including hidden folders. Only names and storage metadata will be mapped."
        } else {
            dialog.message = "Choose a subfolder of your home outside projects. With comparison enabled, file contents and image previews are read locally."
        }
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        selectFolder(url.path)
    }
    func selectFolder(_ path: String) {
        guard canNavigate, settingsSection == .files || (settingsSection == nil && (page == .files || page == .space)) else { return }
        let forMap = page == .space && settingsSection == nil
        if !forMap && path == layout.home {
            error = "My Clutter needs a subfolder such as Downloads. To see sizes for your whole home, use Space Lens → Home Folder."
            return
        }
        let policy = Policy(layout:layout,criteria:criteria)
        let id = UUID()
        token = id
        checkingFolder = true
        operation = Task.detached(priority:.userInitiated) { [weak self] in
            do {
                if forMap {
                    _ = try SafeFS.checkMapFolder(path,policy:policy)
                } else {
                    try SafeFS.checkFolder(path,policy:policy,device:SafeFS.homeDevice(policy.layout))
                }
                try Task.checkCancellation()
                await self?.didValidate(id,path,forMap:forMap)
            } catch { await self?.failed(id,error) }
        }
    }
    private func didValidate(_ id: UUID, _ folder: String, forMap: Bool) {
        guard token == id else { return }
        checkingFolder = false
        operation = nil
        if !stopping {
            if forMap {
                replaceFolderCatalog(nil)
                mapRoot = folder
            } else {
                if criteria.folder == folder && settingsSection == nil { invalidatePersonal() }
                else { scanOption(\.folder).wrappedValue = folder }
            }
        }
        stopping = false
    }

    func invalidatePersonal() {
        reset()
    }

    func scanForAssistant() {
        guard canNavigate, activeTool == .assistant else { return }
        navigate(.home)
        scan()
        activeTool = .assistant
    }

    func scan() { scan(compareFolder: false) }

    func scan(compareFolder: Bool) {
        guard canNavigate, settingsSection == nil, activeTool == nil, !showingPerformance else { return }
        if page == .space && mapRoot == nil && catalog == nil && !(criteria.deep && criteria.wideMap) {
            mapRoot = layout.home
        }
        let scope = page == .space ? mapRoot : nil
        startScan(scope: scope, compareFolder: compareFolder, fromDetective: false)
    }

    func investigateHome() {
        guard canNavigate, activeTool == .detective, settingsSection == nil else { return }
        startScan(scope: layout.home, compareFolder: detective != nil, fromDetective: true)
    }

    private func startScan(scope: String?, compareFolder: Bool, fromDetective: Bool) {
        let previous = scope != nil && scope == mapRoot ? folderCatalog : nil
        let policy = Policy(layout: layout, criteria: criteria)
        let id = UUID()
        token = id
        stopping = false
        cue(.start)
        feed.update = ProgressUpdate(label: "Preparing", visited: 0)
        scanning = true
        let gate = ProgressGate()
        let callback: (ProgressUpdate) -> Void = { [weak self] update in
            guard let part = gate.accept(update) else { return }
            Task { @MainActor in
                guard let self, self.token == id, self.scanning else { return }
                self.feed.update = part
            }
        }
        // User-requested scans sleep to enforce their CPU budget. Utility QoS
        // can coalesce those short sleeps into much longer pauses.
        operation = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let result: Report
                if let scope {
                    result = try Inventory.folderMap(scope,layout:policy.layout,progress:callback)
                } else {
                    result = try FolderScanner(policy:policy,progress:callback).run()
                }
                try Task.checkCancellation()
                callback(ProgressUpdate(label:"Preparing results",visited:result.visited))
                let prepared = Catalog(result,layout:policy.layout)
                try Task.checkCancellation()
                let changes: FolderChanges?
                if let scope, let previous {
                    if compareFolder {
                        callback(ProgressUpdate(label: "Comparing files", visited: result.visited,
                                                location: "Checking for changes across both maps…"))
                    }
                    changes = try FolderChanges.compare(previous.report, result, root: scope, includeDeep: compareFolder)
                } else { changes = nil }
                try Task.checkCancellation()
                let detective = scope == policy.layout.home
                    ? try SpaceDetective.analyze(result, home: policy.layout.home, free: try? Disk.read(home: policy.layout.home).free)
                    : nil
                try Task.checkCancellation()
                await self?.finishScan(id, prepared, policy.criteria, map: scope, changes: changes,
                                       openChanges: compareFolder && !fromDetective, detective: detective)
            } catch { await self?.failed(id, error) }
        }
    }
    private func finishScan(_ id: UUID, _ prepared: Catalog, _ settings: Criteria, map: String?,
                            changes: FolderChanges?, openChanges: Bool, detective: SpaceDetective?) {
        guard id == token else { return }
        if stopping { failed(id, CancellationError()); return }
        scanning = false
        operation = nil
        let result = prepared.report
        if let map {
            showFolderMap(map, catalog: prepared, changes: changes, openChanges: openChanges, detective: detective)
            refresh()
            cue(result.problemCount > 0 || result.omitted > 0 ? .attention : .complete)
            record("Mapped \(result.visited.formatted()) entries read-only. \(result.problemCount) issues.")
            return
        }
        publishGeneralScan(prepared, settings: settings)
        cue(result.problemCount > 0 || result.omitted > 0 ? .attention : .complete)
        refresh()
        record("Scanned \(result.visited.formatted()) entries. Found \(result.items.count.formatted()) matches and \(result.problemCount) issues.")
    }

    func publishGeneralScan(_ prepared: Catalog, settings: Criteria) {
        install(prepared)
        afterCleanup = false
        comparison.record(.init(report: prepared.report, stats: stats), scope: settings,
                          exclusions: selection.exclusionVersion)
        if lastScan != settings { lastScan = settings }
        resetQuery()
    }
    func stop() {
        guard busy, !stopping else { return }
        cue(.stop)
        operation?.cancel()
        if moving {
            // A completed Trash move must still be reflected in the receipt.
            stopping = true
            return
        }
        // Read-only work may be waiting in a system permission dialog. Invalidate
        // callbacks now so a late result can't overwrite a new scan or selection.
        let activity = checkingFolder ? "Folder check" : (mappingFolder ? "Map" : "Scan")
        token = UUID()
        operation = nil
        scanning = false
        checkingFolder = false
        record("\(activity) stopped. Previous results kept.")
    }
    private func failed(_ id: UUID, _ failure: Error) {
        guard id == token else { return }
        operation = nil
        stopping = false
        moving = false
        scanning = false
        checkingFolder = false
        if failure is CancellationError { record("Scan stopped. Previous results kept.") }
        else { cue(.attention); error = failure.localizedDescription; record(failure.localizedDescription) }
    }

    func review() {
        guard !busy, !toolBusy, activeTool == nil, !mappingFolder else { return }
        pending = plan
        if !pending.items.isEmpty { panel = .confirm }
    }

    func confirm(personal: Bool) {
        guard !busy, !toolBusy, activeTool == nil, !mappingFolder, panel == .confirm, let settings = lastScan, let current = catalog, !pending.items.isEmpty,
              pending.items == plan.items, pending.personalCount == 0 || (personal && folderIsCurrent) else { return }
        let snapshot = pending
        panel = nil
        movingTotal = snapshot.items.count
        let mover = self.mover
        let policy = Policy(layout: layout, criteria: settings)
        let id = UUID()
        token = id
        stopping = false
        feed.moved = 0
        moving = true
        let gate = ProgressGate()
        let callback: (Int) -> Void = { [weak self] count in
            guard count == snapshot.items.count || gate.ready() else { return }
            Task { @MainActor in
                guard let self, self.token == id, self.moveCount != nil else { return }
                self.feed.moved = count
            }
        }
        operation = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let result = try Cleanup(policy: policy, trash: mover, progress: callback)
                    .perform(snapshot, confirmed: true, personalApproved: personal)
                // A stop can follow successful moves. Always reconcile them on
                // a fresh task, independent of the cancelled worker.
                let updated = await Task.detached(priority:.userInitiated) {
                    result.moved.isEmpty ? current : Catalog(current.report.afterMoving(result.moved,policy:policy),layout:policy.layout)
                }.value
                await self?.finishMove(id, result, updated)
            } catch { await self?.failed(id, error) }
        }
    }
    private func finishMove(_ id: UUID, _ result: Outcome, _ updated: Catalog) {
        guard token == id else { return }
        operation = nil
        stopping = false
        moving = false
        outcome = result
        install(updated)
        if !result.moved.isEmpty { afterCleanup = true }
        cue(result.stopped ? .stop : (result.failures.isEmpty ? .moved : .attention))
        if pageIndex != 0 { pageIndex = 0 }
        refresh()
        record("Moved \(result.moved.count) files to Trash. \(result.failures.count) failed." + (result.stopped ? " Stopped early." : ""))
        panel = .receipt
    }

    var loginText: String {
        switch login {
        case .enabled: return "On"
        case .requiresApproval: return "Needs approval in System Settings"
        case .notRegistered: return "Off"
        case .notFound: return "Unavailable at this location"
        @unknown default: return "Unknown"
        }
    }
    func setLogin(_ enabled: Bool) {
        approval = nil
        do {
            try loginHooks.change(enabled)
            refresh()
            record("Open LumaSweep at login — \(loginText)")
        } catch {
            refresh()
            self.error = "\(error.localizedDescription) Install the app in Applications, then check Login Items & Extensions in System Settings."
        }
    }
    func reveal(_ path: String) {
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else { error = "Finder can’t access this path. The item may have moved. Scan again.\n\(path)" }
    }
}
