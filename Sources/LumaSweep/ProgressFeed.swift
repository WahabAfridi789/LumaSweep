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
    private var lastPhase: String?
    private var size: Int64?
    func ready(now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Bool {
        guard last == 0 || now &- last >= 100_000_000 else { return false }
        last = now
        return true
    }
    func accept(_ event: ProgressUpdate, now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> ProgressUpdate? {
        if let new = event.routineBytes { size = new }
        // Each phase may emit only once. Throttle repeated updates within
        // a phase so comparison can never inherit the folder wait message.
        if lastPhase != event.label {
            lastPhase = event.label
            last = now
        } else if !ready(now:now) { return nil }
        var next = event
        next.routineBytes = size
        return next
    }
}
