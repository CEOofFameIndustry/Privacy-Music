import MediaPlayer
import XCTest
@testable import PrivacyMusic

final class PlaybackRegressionTests: XCTestCase {
    @MainActor
    func testPhoneUsesJustTheSystemPlayer() {
        XCTAssertFalse(LiveActivity.isEnabled)
    }

    @MainActor
    func testClockDoesNotAdvanceWhileResolving() throws {
        let player = try XCTUnwrap(PlayerController.shared)
        defer { player.pause() }
        player.play([Song(id: "dQw4w9WgXcQ", title: "Waiting", duration: 180).track], startAt: 0)
        XCTAssertTrue(player.isBuffering)
        XCTAssertTrue(player.isPlaying)
        let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0)
        player.pause()
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(player.isBuffering)
    }

    @MainActor
    func testSkipAtRepeatBoundaryWrapsToFirstTrack() throws {
        let player = try XCTUnwrap(PlayerController.shared)
        let mode = player.repeatMode
        defer {
            player.pause()
            while player.repeatMode != mode { player.cycleRepeat() }
        }
        while player.repeatMode != .all { player.cycleRepeat() }
        player.play([.testTone, .testTone], startAt: 1)
        player.skipFailed()
        XCTAssertEqual(player.index, 0)
        XCTAssertNotNil(player.current)
    }

    // Exercise real AVPlayer transitions, including identical track IDs and an incorrect catalogue length.
    @MainActor
    func testFourConsecutiveTracksOnSimulator() async throws {
        let player = try XCTUnwrap(PlayerController.shared)
        defer { player.pause() }
        let previous = player.repeatMode
        defer { while player.repeatMode != previous { player.cycleRepeat() } }
        while player.repeatMode != .off { player.cycleRepeat() }
        var tone = Track.testTone
        tone.duration = 480
        player.play(Array(repeating: tone, count: 4), startAt: 0)
        var heard = Set<Int>()
        for _ in 0..<350 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if let failure = player.failure { return XCTFail(failure.message) }
            if player.position > 0.5 && player.isPlaying && !player.isBuffering {
                XCTAssertLessThan(player.duration, 5)
                XCTAssertLessThan(player.position, 5)
                heard.insert(player.index)
            }
            if heard.count == 4 { break }
        }
        XCTAssertEqual(heard, [0, 1, 2, 3])
    }
}
