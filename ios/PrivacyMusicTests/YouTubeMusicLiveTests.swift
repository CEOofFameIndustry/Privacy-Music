import XCTest
@testable import PrivacyMusic

/// Live checks against YouTube Music (the CI runner is online): the catalogue answers parse, and a song's audio
/// address really opens and serves bytes from the middle of the file (what AVPlayer does when seeking).
/// They need the network; on a machine without it they are skipped.
final class YouTubeMusicLiveTests: XCTestCase {
    private func online() async throws {
        do { _ = try await Net.data(URLRequest(url: URL(string: "https://music.youtube.com/")!)) }
        catch { throw XCTSkip("no network: \(error.localizedDescription)") }
    }

    func testSearchFindsSongsAndArtists() async throws {
        try await online()
        let shelves = try await YTMusic.shared.search("Rick Astley Never Gonna Give You Up")
        let items = shelves.flatMap(\.items)
        XCTAssertTrue(items.contains { $0.song?.id == "dQw4w9WgXcQ" }, "the song itself is in the results")
        XCTAssertTrue(items.contains { $0.isArtist }, "an artist is in the results")
        XCTAssertTrue(items.compactMap(\.song).allSatisfy { !$0.title.isEmpty && $0.id.count == 11 })
    }

    func testHomeHasShelves() async throws {
        try await online()
        let page = try await YTMusic.shared.home()
        XCTAssertGreaterThan(page.shelves.count, 1)
        XCTAssertTrue(page.shelves.contains { !$0.items.isEmpty })
    }

    func testAlbumArtistAndQueue() async throws {
        try await online()
        let shelves = try await YTMusic.shared.search("Queen A Night at the Opera")
        guard case .album(let album)? = shelves.flatMap(\.items).first(where: { if case .album = $0 { return true }; return false }) else {
            return XCTFail("no album in the results")
        }
        let page = try await YTMusic.shared.browse(album.browseId)
        XCTAssertEqual(page.header?.kind, .album)
        XCTAssertGreaterThan(page.songs.count, 5, "album tracks")
        XCTAssertNotNil(page.songs.first?.album)
        let radio = try await YTMusic.shared.radio("dQw4w9WgXcQ")
        XCTAssertGreaterThan(radio.count, 5, "a song's radio")
    }

    func testStreamAddressServesTheWholeFile() async throws {
        try await online()
        let started = Date()
        let url = try await StreamResolver.shared.url(for: "dQw4w9WgXcQ")
        print("resolved in \(Date().timeIntervalSince(started)) s")
        for range in ["bytes=0-99999", "bytes=2000000-2099999"] {
            var r = URLRequest(url: url)
            r.setValue("AppleCoreMedia/1.0.0.21E236 (iPhone; U; CPU OS 17_4 like Mac OS X; en_us)", forHTTPHeaderField: "User-Agent")
            r.setValue(range, forHTTPHeaderField: "Range")
            let (data, response) = try await Net.session.data(for: r)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 206, range)
            XCTAssertEqual(data.count, 100_000, range)
        }
        // A second call is answered from the cache at once.
        let again = Date()
        _ = try await StreamResolver.shared.url(for: "dQw4w9WgXcQ")
        XCTAssertLessThan(Date().timeIntervalSince(again), 0.5)
    }

    @MainActor
    func testTimeToFirstMediaProgress() async throws {
        try await online()
        let player = try XCTUnwrap(PlayerController.shared)
        // Use the same guest-playable control as the byte-range and transition checks.
        let song = Song(id: "dQw4w9WgXcQ", title: "Start latency")
        defer { player.pause() }
        player.clearPreloading()
        await StreamResolver.shared.forget(song.id)
        for mode in ["uncached URL", "cached URL", "prepared audio"] {
            if mode == "prepared audio" {
                let before = player.position
                player.preheat([song])
                for _ in 0..<450 {
                    if player.hasPreparedAudio(song.id) { break }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                XCTAssertTrue(player.hasPreparedAudio(song.id))
                XCTAssertFalse(player.isPlaying)
                XCTAssertEqual(player.position, before, accuracy: 0.15)
            }
            let start = ProcessInfo.processInfo.systemUptime
            player.playSongs([song], startAt: 0)
            var elapsed: Double { ProcessInfo.processInfo.systemUptime - start }
            while elapsed < 75 && (player.isBuffering || player.position <= 0) {
                if let failure = player.failure { return XCTFail(failure.message) }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTAssertGreaterThan(player.position, 0)
            XCTAssertFalse(player.isBuffering)
            if mode == "prepared audio" { XCTAssertTrue(player.usedPreparedAudio) }
            print("First media progress (\(mode)): \(elapsed) s at \(player.position)")
            player.pause()
        }
    }

    /// Exercise the native media stack as well as the HTTP client. Seek near each
    /// natural end so the test crosses three boundaries without playing full songs.
    @MainActor
    func testStreamContinuesThroughThreeBoundaries() async throws {
        try await online()
        let id = "dQw4w9WgXcQ"
        let source = try await StreamResolver.shared.stream(for: id)
        let expected = try XCTUnwrap(source.duration)
        print("Audio duration from the stream: \(expected)")
        XCTAssertTrue((200...225).contains(expected), "Reference video length is about 213 seconds")
        let player = try XCTUnwrap(PlayerController.shared)
        let previous = player.repeatMode
        defer {
            player.pause()
            while player.repeatMode != previous { player.cycleRepeat() }
        }
        while player.repeatMode != .off { player.cycleRepeat() }
        let song = Song(id: id, title: "Stream transition test", duration: 480)
        player.playSongs(Array(repeating: song, count: 4), startAt: 0)
        var verified = Set<Int>()
        for _ in 0..<900 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if let error = player.failure { return XCTFail(error.message) }
            guard !player.isBuffering, player.isPlaying, player.position > 0.5,
                  player.position < 30, player.duration > 30, player.duration < 480,
                  verified.insert(player.index).inserted else { continue }
            XCTAssertEqual(player.duration, expected, accuracy: 1)
            print("Streaming item #\(player.index + 1) at \(player.position) of \(player.duration)")
            if player.index == 3 { break }
            player.seek(to: player.duration - 2)
        }
        XCTAssertEqual(verified, [0, 1, 2, 3])
    }
}
