import XCTest
@testable import PrivacyMusic

final class PlaybackTimingTests: XCTestCase {
    func testAudioEndTakesPrecedenceOverEmptyContainerTail() {
        XCTAssertEqual(PlaybackTiming.audioLimit(container: 480, audioEnd: 180), 180)
        XCTAssertNil(PlaybackTiming.audioLimit(container: 480, audioEnd: 480))
        XCTAssertNil(PlaybackTiming.audioLimit(container: 480, audioEnd: .nan))
        XCTAssertNil(PlaybackTiming.audioLimit(container: 480, audioEnd: 0))
        XCTAssertNil(PlaybackTiming.audioLimit(container: 180, audioEnd: 480))
    }

    func testRemoteLengthOverridesInflatedAVPlayerTimeOnlyForMatchingAudio() {
        let observed = 426.131156462585
        XCTAssertEqual(PlaybackTiming.remoteLimit(container: observed, source: 213.066, catalogue: 480), 213.066)
        XCTAssertEqual(PlaybackTiming.remoteLimit(container: 480, source: 180, catalogue: nil), 180)
        XCTAssertEqual(PlaybackTiming.remoteLimit(container: observed, source: nil, catalogue: 213), 213)
        XCTAssertNil(PlaybackTiming.remoteLimit(container: 480, source: nil, catalogue: 180))
        XCTAssertNil(PlaybackTiming.remoteLimit(container: 480, source: 480, catalogue: 240))
        XCTAssertNil(PlaybackTiming.remoteLimit(container: 213, source: 213.06, catalogue: nil))
        XCTAssertNil(PlaybackTiming.remoteLimit(container: 213, source: .nan, catalogue: nil))
    }

    func testClockFreezesAndRecoveryIsBounded() {
        var probe = PlaybackTiming()
        probe.reset(now: 0, position: 0)
        for second in 1...180 {
            let time = Double(second)
            XCTAssertEqual(probe.check(now: time, position: time, resolving: false, retried: false), .play)
        }
        XCTAssertEqual(probe.check(now: 184, position: 180, resolving: false, retried: false), .buffer)
        XCTAssertEqual(probe.check(now: 196, position: 180, resolving: false, retried: false), .retry)
        probe.reset(now: 196, position: 180)
        XCTAssertEqual(probe.check(now: 212, position: 180, resolving: false, retried: true), .fail)
        XCTAssertEqual(probe.check(now: 212, position: 181, resolving: false, retried: true), .play)
    }

    func testAddressResolutionHasItsOwnDeadline() {
        var probe = PlaybackTiming()
        probe.reset(now: 5, position: 0)
        XCTAssertEqual(probe.check(now: 66, position: 0, resolving: true, retried: false), .buffer)
        XCTAssertEqual(probe.check(now: 81, position: 0, resolving: true, retried: false), .fail)
    }
}
