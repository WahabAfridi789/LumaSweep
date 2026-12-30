import Combine
import Darwin
import Foundation
import UserNotifications

/// Persist one identity per explicitly chosen folder. Children are never written to history.
struct TimelineFolder: Codable, Identifiable, Equatable {
    let id: UUID
    let path: String
    let inode: ino_t
    let device: dev_t

    static func validate(_ path: String, layout: HomeLayout = .current) throws -> TimelineFolder {
        guard path != layout.home else { throw SweepError("Choose a smaller folder inside your home.") }
        let device = try SafeFS.checkMapFolder(path, policy: Policy(layout: layout, criteria: Criteria()))
        let fd = try SafeFS.openPath(path, directory: true)
        defer { close(fd) }
        let info = try SafeFS.info(fd)
        guard info.directory, info.device == device, info.uid == getuid(),
              info.flags & UInt32(SF_DATALESS) == 0,
              try URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem != true
        else { throw SweepError("Choose a local folder owned by your account.") }
        return TimelineFolder(id: UUID(), path: path, inode: info.inode, device: device)
    }

    /// Descriptor-relative traversal. Fail the whole reading on unavailable subtrees,
    /// so losing access never looks like a successful cleanup or subsequent growth.
    func measure(layout: HomeLayout = .current, limit: Int = 100_000,
                 deadline: ContinuousClock.Instant = .now + .seconds(8)) throws -> Int64 {
        try Task.checkCancellation()
        let current = try Self.validate(path, layout: layout)
        guard current.device == device, current.inode == inode else { throw SweepError("Folder replaced.") }
        var remaining = limit
        var seen = Set<ino_t>()
        var total: Int64 = 0
        func visit(_ fd: Int32, expected: ino_t, depth: Int) throws {
            guard fd >= 0 else { throw SafeFS.failure() }
            guard let stream = fdopendir(fd) else {
                let error = SafeFS.failure()
                close(fd)
                throw error
            }
            defer { closedir(stream) }
            let root = try SafeFS.info(fd)
            guard depth <= 64, root.device == device, root.inode == expected,
                  root.flags & UInt32(SF_DATALESS) == 0 else { throw SweepError("Folder unavailable.") }
            while true {
                try Task.checkCancellation()
                errno = 0
                guard let pointer = readdir(stream) else {
                    if errno != 0 { throw SafeFS.failure() }
                    break
                }
                var entry = pointer.pointee
                let length = Int(entry.d_namlen)
                guard let name = withUnsafeBytes(of: &entry.d_name, { String(bytes: $0.prefix(length), encoding: .utf8) })
                else { throw SweepError("Unreadable name.") }
                if name == "." || name == ".." { continue }
                remaining -= 1
                guard remaining >= 0, ContinuousClock.now < deadline else { throw SweepError("Scan limit reached.") }
                let item = try SafeFS.child(name, in: fd)
                guard item.device == device, item.flags & UInt32(SF_DATALESS) == 0
                else { throw SweepError("Incomplete local folder.") }
                if item.directory {
                    try visit(openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC),
                              expected: item.inode, depth: depth + 1)
                } else if item.regular, item.links <= 1 || seen.insert(item.inode).inserted {
                    let (next, overflow) = total.addingReportingOverflow(item.allocated)
                    guard !overflow else { throw SweepError("Folder too large.") }
                    total = next
                }
            }
        }
        try visit(SafeFS.openPath(path, directory: true), expected: inode, depth: 0)
        return total
    }
}

struct TimelinePoint: Codable, Identifiable {
    let date: Date
    let free: Int64
    var sizes: [UUID: Int64]
    var sources: [String: GuardianSource.Reading]?
    var id: Date { date }
}

struct TimelineHistory: Codable {
    var retention = 30
    var folders: [TimelineFolder] = []
    var points: [TimelinePoint] = []
    var alerts = false
    var lastAlert: Date?
    var guardian: Bool?

    mutating func prune(now: Date) {
        if ![1, 7, 30].contains(retention) { retention = 30 }
        points.removeAll {
            $0.date > now || now.timeIntervalSince($0.date) > Double(retention) * 86_400 ||
                $0.free < 0 || $0.sizes.values.contains(where: { $0 < 0 })
        }
        if points.count > 900 { points.removeFirst(points.count - 900) }
    }

    mutating func forget(_ id: UUID) {
        folders.removeAll { $0.id == id }
        for i in points.indices { points[i].sizes.removeValue(forKey: id) }
    }

    var alert: String? {
        guard let latest = points.last else { return nil }
        if latest.free < 10_000_000_000 { return "Less than 10 GB free on your Mac." }
        if let leader = sourceTrends.first, leader.unusual {
            return "A monitored source grew by at least 2 GB in 24 hours. Review Storage Guardian."
        }
        guard let prior = points.dropLast().last else { return nil }
        for (id, size) in latest.sizes {
            if let old = prior.sizes[id], size - old >= 2_000_000_000 {
                return "A tracked folder grew by at least 2 GB since the previous reading."
            }
        }
        return nil
    }

    /// Only show an estimate after a sustained decline rather than a single large install.
    static func daysLeft(_ samples: [TimelinePoint]) -> Int? {
        guard samples.count >= 4, let first = samples.first, let last = samples.last else { return nil }
        let days = last.date.timeIntervalSince(first.date) / 86_400
        let decline = first.free - last.free
        guard days >= 0.5, decline >= 1_000_000_000,
              zip(samples, samples.dropFirst()).filter({ $0.free > $1.free }).count >= 3 else { return nil }
        let estimate = Double(last.free) / Double(decline) * days
        guard estimate.isFinite, estimate > 0, estimate <= 90 else { return nil }
        return Int(estimate.rounded(.up))
    }

    static func change(_ samples: [TimelinePoint], id: UUID) -> (delta: Int64?, regrew: Bool) {
        guard let end = samples.last?.sizes[id] else { return (nil, false) }
        var first: Int64?
        var previous: Int64?
        var low: Int64?
        // Never infer a drop or rebound across a missed measurement.
        for sample in samples {
            guard let value = sample.sizes[id] else { previous = nil; low = nil; continue }
            if let prior = previous {
                if prior - value >= 500_000_000 { low = value }
                else if let minimum = low { low = min(minimum, value) }
            }
            if first == nil { first = value }
            previous = value
        }
        let earlier = samples.dropLast().contains { $0.sizes[id] != nil }
        return (earlier ? first.map { end - $0 } : nil, low.map { end - $0 >= 500_000_000 } ?? false)
    }
}

@MainActor
final class StorageTimeline: ObservableObject {
    static let key = "localStorageHistory.v1"
    private static let notification = "localStorageAlert"
    private let preferences: UserDefaults?
    @Published private(set) var history: TimelineHistory?
    @Published private(set) var measuring = false
    @Published private(set) var message: String?
    private var clock: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private var generation = UUID()
    private var alertRequest = UUID()

    var enabled: Bool { history != nil }
    var summaryAlert: String? { history?.alert }

    init(preferences: UserDefaults?) {
        self.preferences = preferences
        if let data = preferences?.data(forKey: Self.key) {
            guard var saved = try? JSONDecoder().decode(TimelineHistory.self, from: data),
                  saved.folders.count <= 4, Set(saved.folders.map(\.id)).count == saved.folders.count else {
                preferences?.removeObject(forKey: Self.key)
                return
            }
            saved.prune(now: Date())
            history = saved
            persist()
        }
    }

    deinit { worker?.cancel(); clock?.cancel() }

    private func persist() {
        if let history, let data = try? JSONEncoder().encode(history) { preferences?.set(data, forKey: Self.key) }
        else { preferences?.removeObject(forKey: Self.key) }
    }

    func start() {
        guard enabled, clock == nil else { return }
        if history?.points.last.map({ Date().timeIntervalSince($0.date) >= 3600 }) ?? true { refresh() }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3600)) } catch { break }
                guard let self, !Task.isCancelled else { return }
                self.history?.prune(now: Date())
                self.persist()
                self.refresh()
            }
        }
    }

    func enable() {
        guard !enabled else { return }
        history = TimelineHistory()
        persist()
        start()
    }

    func disable() {
        cancel()
        clock?.cancel()
        clock = nil
        setAlerts(false)
        history = nil
        persist()
        message = nil
    }

    func setGuardian(_ on: Bool) {
        guard var data = history, (data.guardian == true) != on else { return }
        cancel()
        data.guardian = on
        if !on {
            for index in data.points.indices { data.points[index].sources = nil }
        }
        history = data
        persist()
        if on { refresh() }
    }

    func setRetention(_ days: Int) {
        guard [1,7,30].contains(days) else { return }
        history?.retention = days
        history?.prune(now: Date())
        persist()
    }

    func remove(_ id: UUID) {
        cancel()
        history?.forget(id)
        persist()
    }

    func cancel() {
        generation = UUID()
        worker?.cancel()
        worker = nil
        measuring = false
    }

    /// Capture only values. Cancellation invalidates the generation before the worker can publish.
    func refresh(adding path: String? = nil) {
        guard let previous = history, !measuring else { return }
        measuring = true
        message = nil
        let token = UUID()
        generation = token
        worker = Task.detached(priority: .utility) { [weak self, folders = previous.folders, guardian = previous.guardian == true] in
            do {
                var watched = folders
                if let path {
                    let folder = try TimelineFolder.validate(path)
                    guard watched.count < 4,
                          !watched.contains(where: { $0.path == folder.path || ($0.device == folder.device && $0.inode == folder.inode) })
                    else { throw SweepError("Choose up to four different folders.") }
                    watched.append(folder)
                }
                var sizes = [UUID: Int64]()
                for folder in watched {
                    try Task.checkCancellation()
                    sizes[folder.id] = try? folder.measure()
                }
                try Task.checkCancellation()
                let sources = guardian ? try GuardianSource.measure(watched: watched, sizes: sizes) : nil
                try Task.checkCancellation()
                let point = TimelinePoint(date: Date(), free: try Disk.read().free, sizes: sizes, sources: sources)
                await self?.finish(token, folders: watched, point: point)
            } catch {
                await self?.fail(token, error.localizedDescription)
            }
        }
    }

    private func fail(_ token: UUID, _ reason: String) {
        guard generation == token else { return }
        measuring = false
        worker = nil
        message = reason
    }

    private func finish(_ token: UUID, folders: [TimelineFolder], point: TimelinePoint) {
        guard generation == token, var data = history else { return }
        measuring = false
        worker = nil
        data.folders = folders
        data.points.removeAll { $0.date >= point.date }
        data.points.append(point)
        data.prune(now: point.date)
        history = data
        persist()
        if data.alerts { notify() }
    }

    private var canNotify: Bool { Bundle.main.bundleURL.pathExtension == "app" && preferences != nil }

    func setAlerts(_ on: Bool) {
        guard enabled else { return }
        alertRequest = UUID()
        let request = alertRequest
        history?.alerts = false
        persist()
        guard canNotify else {
            if on { message = "Launch the installed app to enable notifications." }
            return
        }
        let center = UNUserNotificationCenter.current()
        guard on else {
            center.removePendingNotificationRequests(withIdentifiers: [Self.notification])
            center.removeDeliveredNotifications(withIdentifiers: [Self.notification])
            return
        }
        Task { [weak self] in
            let allowed = (try? await center.requestAuthorization(options: [.alert])) == true
            guard let self, self.enabled, self.alertRequest == request else { return }
            self.history?.alerts = allowed
            self.persist()
            self.message = allowed ? nil : "Allow LumaSweep notifications in System Settings to receive alerts."
            if allowed { self.notify() }
        }
    }

    private func notify() {
        guard canNotify, history?.alerts == true, let body = summaryAlert,
              history?.lastAlert.map({ Date().timeIntervalSince($0) >= 86_400 }) ?? true else { return }
        let content = UNMutableNotificationContent()
        content.title = "Storage Guardian"
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notification,
            content: content, trigger: nil), withCompletionHandler: nil)
        history?.lastAlert = Date()
        persist()
    }
}
