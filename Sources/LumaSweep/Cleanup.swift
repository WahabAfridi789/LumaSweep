import Foundation
import Darwin

protocol TrashMoving {
    func move(_ url: URL) throws
    func move(_ url: URL, estimatedBytes: Int64) throws
}

extension TrashMoving {
    func move(_ url: URL, estimatedBytes: Int64) throws { try move(url) }
}

struct MacTrash: TrashMoving {
    private let batch = UUID()

    func move(_ url: URL) throws { try move(url, estimatedBytes: 0) }

    func move(_ url: URL, estimatedBytes: Int64) throws {
        try CleanupHistory.shared.trackMove(url.path, batch: batch, estimatedBytes: estimatedBytes) {
            var destination: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
            return destination?.path
        }
    }
}

struct Cleanup {
    let policy: Policy
    var trash: TrashMoving = MacTrash()
    var cancelled: () -> Bool = { Task.isCancelled }
    var progress: (Int) -> Void = { _ in }

    func perform(_ plan: Plan, confirmed: Bool, personalApproved: Bool) throws -> Outcome {
        guard confirmed, !plan.items.isEmpty, plan.paths.count == plan.items.count else {
            throw SweepError("A nonempty, unique selection and explicit confirmation are required.")
        }
        guard plan.personalCount == 0 || personalApproved else {
            throw SweepError("Please confirm that you reviewed the personal files.")
        }
        let device = try SafeFS.homeDevice(policy.layout)
        let paths = plan.paths
        guard !plan.items.contains(where:{ file in file.match.map { paths.contains($0.anchor) } ?? false }) else {
            throw SweepError("A reference copy must stay in each group.")
        }
        var developerApproved = Set<String>()
        if plan.items.contains(where:{ $0.kind == .generated }) {
            var state = Report()
            var verification = policy.criteria
            verification.wideMap = false
            let inventory = Inventory(policy:Policy(layout:policy.layout,criteria:verification,now:policy.now),device:device,appFound:{_ in true},cancelled:cancelled,progress:{_ in})
            do {
                if cancelled() { return Outcome(stopped:true) }
                let scanned = try inventory.collect(report:&state)
                developerApproved = Set(scanned.filter { $0.kind == .generated }.map(\.path))
            } catch is CancellationError { return Outcome(stopped:true) }
        }
        // Store can reuse its mover across plans. Each plan gets its own receipt group.
        let operation: TrashMoving = trash is MacTrash ? MacTrash() : trash
        var result = Outcome()
        for (i, item) in plan.items.enumerated() {
            if cancelled() { result.stopped = true; break }
            do {
                if item.kind == .generated && (!developerApproved.contains(item.path) || Guardrails.developerBusy()) {
                    throw SweepError("Project may be active. Quit Xcode, stop all builds and scan again.")
                }
                try autoreleasepool { try moveIfUnchanged(item, device: device, trash: operation) }
                result.moved.append(item)
            } catch is CancellationError {
                result.stopped = true
                break
            } catch {
                result.failures.append(Notice(path: item.path, message: error.localizedDescription))
            }
            if i % 16 == 0 || i == plan.items.count - 1 { progress(i + 1) }
        }
        return result
    }

    private func moveIfUnchanged(_ item: Entry, device: dev_t, trash: TrashMoving) throws {
        let path = item.path
        let changed = SweepError("This file changed or is protected. Scan again before moving it.")
        let matched = item.kind == .similar || item.kind == .duplicate
        guard item.selectable, item.measured == nil,
              matched ? policy.personalCandidate(path,item.stamp) : policy.classify(path, item.stamp) == item.kind,
              item.stamp.device == device else { throw changed }
        let parent = (path as NSString).deletingLastPathComponent
        if item.kind.personal {
            try SafeFS.checkFolder(parent, policy: policy, device: device, cancelled: cancelled)
        } else {
            let root = item.kind == .generated ? (policy.developerRoot(path) ?? "") :
                (item.kind == .logs ? policy.layout.logs : policy.layout.caches)
            guard let parts = policy.relative(path, to: root) else { throw changed }
            var dir = root
            for component in [""] + parts.dropLast() {
                dir += component.isEmpty ? "" : "/" + component
                let fd = try SafeFS.openPath(dir, directory: true)
                defer { close(fd) }
                guard try SafeFS.allowedDirectory(SafeFS.info(fd), device: device),
                      try !Guardrails.project(fd,cancelled:cancelled),
                      try SafeFS.ordinary(dir, directory: true) else { throw changed }
            }
        }
        guard try SafeFS.ordinary(path, directory: false) else { throw changed }
        // A parent may have become a project or a sync location since the
        // scan. Check both paths before reading either file for comparison.
        var reference: Int32?
        defer { if let reference { close(reference) } }
        if matched {
            guard let link = item.match, !link.keep, link.anchor != path, link.stamp.inode != item.stamp.inode,
                  policy.personalCandidate(link.anchor,link.stamp), link.stamp.device == device,
                  link.exact == (item.kind == .duplicate),
                  link.exact || (CheckedRead.isPicture(path) && CheckedRead.isPicture(link.anchor)) else { throw changed }
            let anchorParent = (link.anchor as NSString).deletingLastPathComponent
            if anchorParent != parent {
                try SafeFS.checkFolder(anchorParent,policy:policy,device:device,cancelled:cancelled)
            }
            guard try SafeFS.ordinary(link.anchor,directory:false) else { throw changed }
            if link.exact {
                guard try CheckedRead.same(item,path:link.anchor,stamp:link.stamp,cancelled:cancelled) else { throw changed }
            } else {
                // A plan is not proof that two pictures resemble each other.
                // Reuse the scanner's bounded, descriptor-checked comparison.
                if cancelled() { throw CancellationError() }
                let image = try autoreleasepool { try ImageSignature(item) }
                if cancelled() { throw CancellationError() }
                let anchor = try autoreleasepool { try ImageSignature(path:link.anchor,stamp:link.stamp) }
                guard image.resembles(anchor) else { throw changed }
            }
            // Resolve the reference again after a potentially long comparison
            // and retain its descriptor through the move.
            let fd = try SafeFS.openPath(link.anchor,directory:false)
            reference = fd
            guard try SafeFS.info(fd) == link.stamp else {
                throw SweepError("The reference file changed. Rescan before moving this copy.")
            }
        }
        let folder = try SafeFS.openPath(parent, directory: true)
        defer { close(folder) }
        let descriptor = try SafeFS.openPath(path, directory: false)
        defer { close(descriptor) }
        guard try SafeFS.info(folder).inode == item.parent,
              try SafeFS.info(descriptor) == item.stamp,
              try SafeFS.child(item.name, in: folder) == item.stamp else { throw changed }
        // Stop may arrive while the last metadata check or comparison is running.
        if cancelled() { throw CancellationError() }
        // Hold the descriptors through the call. macOS Trash still takes a URL.
        try trash.move(URL(fileURLWithPath: path, isDirectory: false))
    }
}
