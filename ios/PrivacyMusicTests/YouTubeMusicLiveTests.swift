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
}
