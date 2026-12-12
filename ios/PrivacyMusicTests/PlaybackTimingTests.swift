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
