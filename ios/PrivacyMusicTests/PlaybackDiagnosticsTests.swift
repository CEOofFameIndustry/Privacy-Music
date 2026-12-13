import XCTest
@testable import PrivacyMusic

final class PlaybackDiagnosticsTests: XCTestCase {
    func testNearestRankPercentiles() {
        let times = (1...20).reversed().map { Double($0) / 10 }
        XCTAssertNil(StartupSample.percentile([], 0.95))
        XCTAssertNil(StartupSample.percentile(times, .nan))
        XCTAssertEqual(StartupSample.percentile(times, 0.5), 1)
        XCTAssertEqual(StartupSample.percentile(times, 0.95), 1.9)
    }

    @MainActor
    func testMetricsAreOptInBoundedAndClearOnDisable() {
        let metrics = PlaybackDiagnostics()
        metrics.begin()
        metrics.attaching(prepared: false)
        metrics.ready()
        metrics.progress()
        XCTAssertTrue(metrics.samples.isEmpty)
        metrics.enabled = true
        metrics.begin()
        metrics.attaching(prepared: false)
        metrics.ready()
        metrics.cancel()
        metrics.progress()
        XCTAssertTrue(metrics.samples.isEmpty)
        for _ in 0..<70 {
            metrics.begin()
            metrics.attaching(prepared: true)
            metrics.ready()
            metrics.playing()
            metrics.progress()
            metrics.progress()
        }
        XCTAssertEqual(metrics.samples.count, 64)
        XCTAssertTrue(metrics.samples.allSatisfy { $0.source == .prepared && $0.ready <= $0.playing && $0.playing <= $0.progress })
        metrics.enabled = false
        XCTAssertTrue(metrics.samples.isEmpty)
    }

    @MainActor
    func testRapidReplacementAndPauseNeverResumeObsoleteAudio() async throws {
        let player = try XCTUnwrap(PlayerController.shared)
        let waiting = Song(id: "dQw4w9WgXcQ", title: "A", duration: 213).track
        var middle = Track.testTone
        middle.id = "bundled:second"
        let queue = [waiting, middle, Track.testTone]
        // No suspension while changing the selection. The abandoned network
        // request must be discarded even before it gets a chance to start.
        player.play(queue, startAt: 0)
        player.seek(to: 35)
        player.jump(to: 1)
        player.jump(to: 2)
        player.pause()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(player.index, 2)
        XCTAssertEqual(player.current?.id, Track.testTone.id)
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(player.isBuffering)
        XCTAssertNil(player.failure)
        XCTAssertLessThan(player.position, 1)
    }
}
