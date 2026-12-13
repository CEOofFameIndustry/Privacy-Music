import os

/// Local Instruments events. No track, URL, visitor identity or response content.
struct PlaybackTrace: Sendable {
    private static let log = OSLog(subsystem: "io.github.ceooffameindustry.privacymusic", category: .pointsOfInterest)
    private let id = OSSignpostID(log: log)
    private let start = ContinuousClock.now

    func mark(_ stage: StaticString) {
        guard Self.log.signpostsEnabled else { return }
        let elapsed = start.duration(to: .now).components
        let milliseconds = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
        os_signpost(.event, log: Self.log, name: stage, signpostID: id, "elapsed_ms=%{public}lld", milliseconds)
    }
}
