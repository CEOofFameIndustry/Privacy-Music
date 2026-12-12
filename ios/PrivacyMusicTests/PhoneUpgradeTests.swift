import XCTest
@testable import PrivacyMusic

final class PhoneUpgradeTests: XCTestCase {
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
