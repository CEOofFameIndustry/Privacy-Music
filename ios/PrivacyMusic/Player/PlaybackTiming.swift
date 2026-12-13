import Foundation

/// Independent of periodic media callbacks, which may stop entirely when a stream stalls.
struct PlaybackTiming {
    enum Action { case play, buffer, retry, fail }
    private var lastProgress = 0.0
    private var lastPosition = 0.0

    mutating func reset(now: Double, position: Double) {
        lastProgress = now
        lastPosition = position
    }

    mutating func check(now: Double, position: Double, resolving: Bool, retried: Bool) -> Action {
        let idle = now - lastProgress
        // A fresh address can include up to 60 seconds of initial server wait.
        if resolving { return idle >= 75 ? .fail : .buffer }
        if position.isFinite, abs(position - lastPosition) >= 0.05 {
            reset(now: now, position: position)
            return .play
        }
        if idle >= 15 { return retried ? .fail : .retry }
        return idle >= 3 ? .buffer : .play
    }

    // Old offline downloads may have only rounded catalogue seconds. Only use that
    // weaker hint when the native clock matches the observed twofold error.
    static func remoteLimit(container: Double, source: Double?, catalogue: Double?) -> Double? {
        if let source { return audioLimit(container: container, audioEnd: source) }
        guard let catalogue, catalogue >= 10, abs(container - 2 * catalogue) <= 2 else { return nil }
        return audioLimit(container: container, audioEnd: catalogue)
    }

    /// Use only the actual audio track's end. Search results are often for a different cut.
    static func audioLimit(container: Double, audioEnd: Double) -> Double? {
        guard container.isFinite, audioEnd.isFinite, audioEnd > 0, container - audioEnd > 1 else { return nil }
        return audioEnd
    }
}
