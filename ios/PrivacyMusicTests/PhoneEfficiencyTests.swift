import XCTest
import Combine
@testable import PrivacyMusic

final class PhoneEfficiencyTests: XCTestCase {
    func testAccessMessagesDistinguishBotAndAge() {
        XCTAssertTrue(StreamResolver.ageCheck("Sign in to confirm your age"))
        XCTAssertTrue(StreamResolver.ageCheck("Увійдіть, щоб підтвердити свій вік"))
        XCTAssertFalse(StreamResolver.ageCheck("Sign in to confirm you're not a bot"))
        XCTAssertFalse(StreamResolver.ageCheck("LOGIN_REQUIRED"))
    }

    func testOfflineCacheCannotReadOtherFiles() {
        XCTAssertNil(TripCache.file("../player.json"))
        XCTAssertNil(TripCache.file("/tmp/file"))
        XCTAssertNotNil(TripCache.file("dQw4w9WgXcQ"))
    }

    @MainActor
    func testPrivateSessionLeavesNoRecords() throws {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "phone.offline")
        defer { defaults.set(original, forKey: "phone.offline") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let music = MusicLibrary(directory: directory)
        defaults.set(true, forKey: "phone.offline")
        music.addSearch("test")
        XCTAssertTrue(music.searches.isEmpty)
        XCTAssertNil(music.startPlay(Song(id: "test", title: "private")))
        XCTAssertTrue(music.plays.isEmpty)
    }

    @MainActor
    func testClockDoesNotInvalidateWholeController() throws {
        let player = try XCTUnwrap(PlayerController.shared)
        let before = player.position
        var invalidations = 0
        let observation = player.objectWillChange.sink { invalidations += 1 }
        player.clock.position = before + 0.25
        XCTAssertEqual(player.position, before + 0.25)
        player.clock.position = before
        withExtendedLifetime(observation) { XCTAssertEqual(invalidations, 0) }
    }

    func testBeatMatchingRejectsUnrelatedAndAmbiguousPulses() {
        XCTAssertNil(BeatGrid.period([Double](repeating: 0, count: 700)))
        var pulses = [Double](repeating: 0, count: 700)
        for i in stride(from: 15, to: 700, by: 50) { pulses[i] = 1 }
        XCTAssertEqual(BeatGrid.period(pulses) ?? -1, 50)
        XCTAssertNil(BeatGrid.overlap(tail: pulses, head: pulses, maximum: 0))
        XCTAssertNil(BeatGrid.overlap(tail: pulses, head: pulses, maximum: 4))
    }
}
