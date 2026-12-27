import SwiftUI

// Only the two text readouts observe scan updates. The sidebar, gradients and
// repeating animation aren't invalidated by every directory or completed move.
@MainActor
final class ProgressFeed: ObservableObject {
    @Published var update = ProgressUpdate(label:"Preparing",visited:0)
    @Published var moved = 0
}

// Used by one serial scan/move worker. Limit main queue submissions even when
// comparing thousands of tiny files, and carry forward the last known total.
final class ProgressGate {
    private var last: UInt64 = 0
    private var size: Int64?
    func ready(now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Bool {
        guard last == 0 || now &- last >= 100_000_000 else { return false }
        last = now
        return true
    }
    func accept(_ event: ProgressUpdate) -> ProgressUpdate? {
        if let new = event.routineBytes { size = new }
        guard ready() else { return nil }
        var next = event
        next.routineBytes = size
        return next
    }
}
