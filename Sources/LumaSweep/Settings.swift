import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General", scans = "Scan & map", files = "My Clutter"
    case performance = "Performance", storage = "Space planner", privacy = "Privacy & exclusions"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .scans: return "viewfinder"
        case .files: return "folder.fill"
        case .performance: return "waveform.path.ecg"
        case .storage: return "internaldrive.fill"
        case .privacy: return "hand.raised.fill"
        }
    }

    private var keywords: String {
        switch self {
        case .general: return "open login startup launch menu bar battery network guardian timeline alerts software updates release check automatic history undo motion animate animations transitions sounds effects audio volume mute clicks navigation"
        case .scans: return "quick deep depth wider space lens layout bubbles treemap coverage inventory cache remember defaults scans options"
        case .files: return "personal folders downloads duplicates photos similar images files comparison compare larger older size age days unmodified thresholds minimum"
        case .performance: return "cpu ram memory growth change usage sort order sample sampling update intervals refresh rate seconds activity monitor"
        case .storage: return "storage disk space free reserve buffer keep available download project capacity size goal trash space planner"
        case .privacy: return "exclude exclusions saved paths manage protected clear reset scan data results selections history privacy"
        }
    }

    static func matching(_ query: String) -> [Self] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return allCases.filter { section in
            let text = section.rawValue + " " + section.keywords
            return words.allSatisfy { text.localizedStandardContains(String($0)) }
        }
    }
}

enum SampleInterval: Int, CaseIterable {
    case fast = 2, balanced = 5, relaxed = 10
}

extension Criteria {
    static let sizes = [10, 50, 100, 500, 1000, 5000]
    static let ages = [30, 90, 180, 365, 730]
    static let minimums = [0, 100, 1000]

    // No folder path or permission to extend mapping survives a restart.
    var savedOptions: [String: Int] {
        ["deep": deep ? 1 : 0, "compare": compare ? 1 : 0, "size": megabytes, "age": days, "minimum": minimumKB]
    }

    static func restoring(_ options: [String: Int]) -> Self {
        var value = Criteria()
        value.deep = options["deep"] != 0
        value.compare = options["compare"] != 0
        if let size = options["size"], sizes.contains(size) { value.megabytes = size }
        if let age = options["age"], ages.contains(age) { value.days = age }
        if let minimum = options["minimum"], minimums.contains(minimum) { value.minimumKB = minimum }
        return value
    }
}

extension Store {
    func openSettings(_ section: SettingsSection = .general) {
        guard canNavigate else { return }
        if layout == .current && (settingsSection == nil || section == .storage) { refresh() }
        if !SettingsSection.matching(settingsQuery).contains(section) { settingsQuery = "" }
        settingsSection = section
    }

    func closeSettings() {
        guard canNavigate else { return }
        settingsSection = nil
    }

    func exitSettings() {
        guard canNavigate, settingsSection != nil else { return }
        if settingsQuery.isEmpty { closeSettings() }
        else { settingsQuery = "" }
    }

    var hasScanData: Bool {
        catalog != nil || folderCatalog != nil || mapRoot != nil || !comparison.points.isEmpty
    }

    func scanOption<T>(_ key: WritableKeyPath<Criteria, T>) -> Binding<T> {
        Binding(get: { self.criteria[keyPath: key] }, set: { value in
            var next = self.criteria
            next[keyPath: key] = value
            self.requestOptions(next)
        })
    }

    func requestOptions(_ next: Criteria) {
        guard canNavigate, criteria != next else { return }
        if hasScanData { pendingOptions = next }
        else { criteria = next }
    }

    func saveScanOptions() {
        preferences?.set(rememberOptions ? criteria.savedOptions : nil, forKey: "scanOptions")
    }

    func reviewCategory(_ kind: Kind) {
        guard canNavigate, settingsSection == .storage, suggestedKinds.contains(kind) else { return }
        navigate(.cleanup)
        search = ""
        group = nil
        filter = kind
        pageIndex = 0
    }

    var suggestedKinds: [Kind] {
        let kinds: [Kind] = [.cache, .temp, .logs, .generated]
        return kinds.filter { (stats.kinds[$0]?.estimate ?? 0) > 0 }
            .sorted { (stats.kinds[$0]?.estimate ?? 0) > (stats.kinds[$1]?.estimate ?? 0) }
    }
}
