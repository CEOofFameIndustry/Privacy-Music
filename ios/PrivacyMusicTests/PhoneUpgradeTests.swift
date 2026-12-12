import AVFoundation
import XCTest
@testable import PrivacyMusic

final class PhoneUpgradeTests: XCTestCase {
    func testTailSamplesBothChannelsAndLeavesSilenceAlone() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96000))
        buffer.frameLength = 96000
        let samples = try XCTUnwrap(buffer.floatChannelData)
        for channel in 0..<2 {
            for frame in 0..<96000 { samples[channel][frame] = 0 }
        }
        func write() throws {
            let writer = try AVAudioFile(forWriting: file, settings: format.settings)
            try writer.write(from: buffer)
        }
        try write()
        XCTAssertNil(QuietTail.end(of: file, duration: 6))
        samples[0][47999] = 0.1
        samples[1][63999] = 0.02
        try write()
        XCTAssertEqual(try XCTUnwrap(QuietTail.end(of: file, duration: 6)), 4.4, accuracy: 0.001)
        samples[0][95999] = 0.001
        try write()
        XCTAssertNil(QuietTail.end(of: file, duration: 6))
    }

    func testTailKeepsFadesAndProtectsShortGaps() {
        XCTAssertNil(QuietTail.cut(duration: 200, lastSound: 199.1))
        XCTAssertNil(QuietTail.cut(duration: 200, lastSound: 0))
        XCTAssertEqual(QuietTail.cut(duration: 200, lastSound: 197), 197.4)
    }

    func testLyricsRespectRealTimestampsAndMarkEstimates() {
        let timed = PhoneLyrics(lines: [.init(text: "A", start: 3), .init(text: "B", start: 10)], source: "")
        XCTAssertFalse(timed.estimated)
        XCTAssertNil(timed.active(at: 2, duration: 20))
        XCTAssertEqual(timed.active(at: 10, duration: 20), 1)
        let plain = PhoneLyrics(lines: [.init(text: "A", start: nil), .init(text: "B", start: nil)], source: "")
        XCTAssertTrue(plain.estimated)
        XCTAssertNil(plain.active(at: 0, duration: 0))
        XCTAssertEqual(plain.time(1, duration: 20), 10)
    }

    func testProfileFolderCannotEscape() {
        XCTAssertEqual(PhoneProfile.directory(for: "../x"), Storage.root)
        XCTAssertEqual(PhoneProfile.directory(for: "main"), Storage.root)
        XCTAssertNotEqual(PhoneProfile.directory(for: UUID().uuidString), Storage.root)
    }

    @MainActor
    func testCollectionTransferPreservesBothPlaylistsAndIsIdempotent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["a","b"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let a = MusicLibrary(directory: root.appendingPathComponent("a"))
        let b = MusicLibrary(directory: root.appendingPathComponent("b"))
        let x = Song(id: "aaaaaaaaaaa", title: "X"), y = Song(id: "bbbbbbbbbbb", title: "Y")
        a.setLiked(x, true)
        b.setLiked(y, true)
        let list = a.createPlaylist("Test", songs: [x])
        try ProfileStore.transfer(from: a, to: b, likes: false, lists: true)
        b.add([y], to: list.id)
        try ProfileStore.transfer(from: a, to: b, likes: false, lists: true)
        XCTAssertEqual(b.liked, [y])
        XCTAssertEqual(b.playlists.first?.songs, [x,y])
        try ProfileStore.transfer(from: b, to: a, likes: true, lists: true)
        try ProfileStore.transfer(from: b, to: a, likes: true, lists: true)
        XCTAssertEqual(Set(a.liked), [x,y])
        XCTAssertEqual(a.playlists.count, 1)
        XCTAssertEqual(a.playlists.first?.songs, [x,y])
        XCTAssertTrue(b.plays.isEmpty)
    }

    @MainActor
    func testSummaryExcludesExpiredAndFutureAndCountsShortTracks() {
        let now: Int64 = 2_000_000_000_000
        let records = [PlayRecord(song: "a", at: now - 86400000 * 8, ms: 32000),
                       PlayRecord(song: "a", at: now + 1000, ms: 32000),
                       PlayRecord(song: "b", at: now, ms: 9000),
                       PlayRecord(song: "a", at: now, ms: 29000),
                       PlayRecord(song: "a", at: now, ms: 30000)]
        let summary = StatsView.calc(plays: records, songs: ["a": Song(id: "a", title: "A", duration: 120),
            "b": Song(id: "b", title: "B", duration: 10)], days: 7, now: now)
        XCTAssertEqual(summary.minutes, 1)
        XCTAssertEqual(summary.streams, 2)
        XCTAssertEqual(summary.hours.reduce(0, +), 68000)
        XCTAssertEqual(summary.streak, 1)
    }

    func testGuestLoginChallengeReportsProviderReason() {
        let reason = "Увійдіть, щоб підтвердити, що ви не бот"
        let blocked: JSONObj = ["playabilityStatus": ["status": "LOGIN_REQUIRED", "reason": reason]]
        XCTAssertThrowsError(try StreamResolver.validatePlayback(blocked)) {
            XCTAssertEqual($0.localizedDescription, reason)
        }
        XCTAssertNoThrow(try StreamResolver.validatePlayback(["playabilityStatus": ["status": "OK"]]))
    }

    func testLoginMessageDoesNotInventAgeRestriction() {
        XCTAssertEqual(StreamResolver.accessReason("Sign in to confirm you’re not a bot"), "Sign in to confirm you’re not a bot")
        XCTAssertEqual(StreamResolver.accessReason("Sign in to confirm your age"), "Sign in to confirm your age")
        XCTAssertFalse(StreamResolver.accessReason(nil).contains("віком"))
    }

    @MainActor
    func testSleepAndShuffleNeverResumePausedQueue() throws {
        let player = try XCTUnwrap(PlayerController.shared)
        player.play([.testTone,.testTone,.testTone], startAt: 1)
        player.pause()
        let original = player.queue
        player.toggleShuffle()
        XCTAssertTrue(player.shuffled)
        player.toggleShuffle()
        XCTAssertEqual(player.queue, original)
        XCTAssertEqual(player.index, 1)
        player.setSleepTimer(10)
        XCTAssertEqual(player.sleepMinutes, 10)
        player.setSleepTimer(0)
        XCTAssertEqual(player.sleepMinutes, 0)
        XCTAssertFalse(player.isPlaying)
    }
}
