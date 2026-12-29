import AppKit

enum FeedbackEvent: String, CaseIterable {
    case start, complete, stop, attention, moved, navigate
    var duration: Double {
        switch self {
        case .navigate: return 0.060
        case .start: return 0.155
        case .stop: return 0.115
        case .attention: return 0.225
        case .complete: return 0.305
        case .moved: return 0.245
        }
    }
}

/// Small original, non-musical UI sounds. Each is a single damped physical
/// gesture with a short attack and release. No media files or network access.
enum FeedbackSample {
    static let rate = 44_100
    static func render(_ event: FeedbackEvent) -> Data {
        let count = Int(event.duration * Double(rate))
        var wave = Data(capacity: 44 + count * 2)
        func text(_ string: String) { wave.append(contentsOf: string.utf8) }
        func append<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { wave.append(contentsOf: $0) }
        }
        text("RIFF")
        append(UInt32(36 + count * 2))
        text("WAVEfmt ")
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(rate))
        append(UInt32(rate * 2))
        append(UInt16(2))
        append(UInt16(16))
        text("data")
        append(UInt32(count * 2))

        let tau = 2 * Double.pi
        var seed: UInt32 = 713
        var filteredNoise = 0.0
        for i in 0..<count {
            let t = Double(i) / Double(rate)
            let x = Double(i) / Double(count - 1)
            let window = min(1, t / 0.004) * min(1, (1 - x) * 12)
            seed = 1_664_525 &* seed &+ 1_013_904_223
            filteredNoise += 0.14 * (Double(seed) / Double(UInt32.max) * 2 - 1 - filteredNoise)
            let value: Double
            switch event {
            case .start:
                value = (sin(tau * t * (330 + 230 * x)) + filteredNoise * 0.24) * exp(-4.5 * x)
            case .complete:
                let body = sin(tau * t * (816 + 48 * x))
                let shimmer = 0.27 * sin(tau * t * 2071) * exp(-5 * x)
                value = (body + shimmer) * exp(-5 * x)
            case .stop:
                value = sin(tau * t * (510 - 166 * x)) * exp(-5 * x)
            case .attention:
                value = (sin(tau * t * 335) + 0.25 * sin(tau * t * 797)) * exp(-5 * x)
            case .moved:
                let impact = sin(tau * t * (365 - 142 * x)) * exp(-7 * x)
                value = impact + filteredNoise * sin(.pi * x) * exp(-2.2 * x)
            case .navigate:
                value = (sin(tau * t * (582 - 155 * x)) + filteredNoise * 0.6) * 0.65 * exp(-6 * x)
            }
            append(Int16(clamping: Int(value * window * 18_000)))
        }
        return wave
    }
}

/// Prepare all samples off the main thread. Suppress stale events while warming
/// up and never stack voices when the user changes pages quickly.
@MainActor
final class FeedbackPlayer {
    private var sounds: [FeedbackEvent: NSSound] = [:]
    private var preparing: Task<Void, Never>?
    private var queued: (FeedbackEvent, Double)?
    private var active: NSSound?
    private var lastCue: TimeInterval = -.infinity

    func stop() {
        queued = nil
        active?.stop()
        active = nil
    }

    func play(_ event: FeedbackEvent, volume: Double) {
        guard volume.isFinite, volume > 0 else { stop(); return }
        let now = ProcessInfo.processInfo.systemUptime
        if event == .navigate && now - lastCue < 0.28 { return }
        if sounds.isEmpty {
            queued = (event, volume)
            guard preparing == nil else { return }
            preparing = Task { [weak self] in
                let samples = await Task.detached(priority: .userInitiated) {
                    FeedbackEvent.allCases.map { ($0, FeedbackSample.render($0)) }
                }.value
                guard let self else { return }
                for (cue, data) in samples { sounds[cue] = NSSound(data: data) }
                preparing = nil
                guard let (cue, level) = queued, sounds[cue] != nil else { queued = nil; return }
                queued = nil
                play(cue, volume: level)
            }
            return
        }
        guard let sound = sounds[event] else { return }
        stop()
        sound.currentTime = 0
        sound.volume = Float(min(1, volume)) * (event == .navigate ? 0.45 : 0.75)
        if sound.play() {
            active = sound
            lastCue = now
        }
    }
}
