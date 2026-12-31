import Darwin

/// Pace only sustained, CPU-bound stretches on the serial scan worker.
/// Thread CPU time excludes I/O waits, so a blocked read needs no extra delay.
struct MapPacing {
    private var wall = clock_gettime_nsec_np(CLOCK_MONOTONIC)
    private var cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    private var oversleep: UInt64 = 0

    // Aim for 32% of one core, leaving room for progress and rendering.
    // A late wakeup pays down the next pause once. Never bank idle time
    // across a long filesystem call or a macOS permission prompt.
    static func delayMicros(used: UInt64, elapsed: UInt64, oversleep: UInt64) -> UInt32 {
        let deficit = Double(used) / 0.32 - Double(elapsed) - Double(min(oversleep, 18_000_000))
        return deficit < 500_000 ? 0 : UInt32(min(18_000, deficit / 1_000))
    }

    mutating func yieldIfBusy() {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        let elapsed = now &- wall
        guard elapsed >= 7_000_000 else { return }
        let used = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) &- cpu
        let micros = Self.delayMicros(used: used, elapsed: elapsed, oversleep: oversleep)
        if micros > 0 { usleep(useconds_t(micros)) }
        wall = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let expected = now &+ UInt64(micros) * 1_000
        oversleep = micros > 0 && wall > expected ? wall - expected : 0
    }
}
