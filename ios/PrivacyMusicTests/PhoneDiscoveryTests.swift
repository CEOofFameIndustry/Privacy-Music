import XCTest
@testable import PrivacyMusic

final class PhoneDiscoveryTests: XCTestCase {
    func testArtistPageMustMatchTheTappedPortrait() {
        let billie = TasteArtist(name: "Billie Eilish", browseID: "UC1")
        XCTAssertFalse(billie.accepts(PageHeader(title: "Lana Del Rey", kind: .artist)))
        XCTAssertFalse(billie.accepts(PageHeader(title: billie.name, kind: .album)))
        XCTAssertFalse(billie.matches(TasteArtist(name: billie.name, browseID: "UC2")))
        XCTAssertTrue(billie.accepts(PageHeader(title: " BILLIE EILISH ", kind: .artist)))
        XCTAssertTrue(billie.matches(TasteArtist(name: billie.name.lowercased())))
    }

    func testAllSelectedArtistsContributeEvenWhenRequestsFinishBackwards() {
        let artists = TasteArtist.seeds
        XCTAssertGreaterThan(artists.count, 6)
        let reverse = artists.reversed().map {
            TasteMix(artist: $0, songs: [Song(id: $0.id, title: $0.name)], related: [])
        }
        let result = TasteMix.ordered(reverse, for: artists)
        XCTAssertEqual(result.map(\.artist), artists)
        XCTAssertEqual(TasteMix.recommendations(from: result, familiar: [], hidden: []).map(\.id),
                       artists.map(\.id))
    }

    func testMixAlternatesArtistWithNewAndFamiliarSongs() {
        let known = Song(id: "known", title: "Known")
        let fresh = Song(id: "new", title: "New")
        let blocked = Song(id: "blocked", title: "Blocked")
        let own = Song(id: "artist", title: "Artist")
        let mix = TasteMix(artist: TasteArtist(name: "Artist"), songs: [own, blocked, known],
                           related: [], discoveries: [blocked, known, fresh])
        let songs = TasteMix.recommendations(from: [mix], familiar: [[known]], hidden: [blocked.id])
        XCTAssertEqual(songs, [own, fresh, known])
    }

    func testGenreSearchSpecifiesPlaylistsOnlyOnce() {
        XCTAssertEqual(PhoneGenre.playlistQuery(" Jazz "), "Jazz playlist")
        XCTAssertEqual(PhoneGenre.playlistQuery("Jazz Playlist"), "Jazz Playlist")
        XCTAssertEqual(PhoneGenre.playlistQuery("плейлист для сну"), "плейлист для сну")
    }
}
