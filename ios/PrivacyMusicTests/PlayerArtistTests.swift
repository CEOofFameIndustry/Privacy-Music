import XCTest
@testable import PrivacyMusic

final class PlayerArtistTests: XCTestCase {
    private let song = Song(id: "aaaaaaaaaa1", title: "Song", artists: [NameRef(name: "Billie Eilish", id: "UC1")],
                            album: NameRef(name: "Test", id: "MPRE1"))

    func testArtistAndAlbumFollowTappedTrackEvenWhenCreditsAreStale() throws {
        let stale = Song(id: "bbbbbbbbbb2", title: "Other", artists: [NameRef(name: "Lana Del Rey", id: "UC2")])
        let artist = try XCTUnwrap(PlayerCredit(.artist, track: song.track, credits: stale))
        XCTAssertEqual(artist.name, "Billie Eilish")
        XCTAssertEqual(artist.channel, "UC1")
        XCTAssertFalse(artist.artist.accepts(PageHeader(title: "Lana Del Rey", kind: .artist)))
        XCTAssertEqual(PlayerCredit(.album, track: song.track)?.channel, "MPRE1")
    }

    func testMissingChannelUsesExactNameAndUnknownHasNoButton() throws {
        var track = song.track
        track.artistID = nil
        let credit = try XCTUnwrap(PlayerCredit(.artist, track: track))
        XCTAssertNil(credit.channel)
        XCTAssertTrue(credit.artist.accepts(PageHeader(title: "  BILLIE EILISH ", kind: .artist)))
        track.artist = "   "
        XCTAssertNil(PlayerCredit(.artist, track: track))
        XCTAssertEqual(PlayerCredit(.artist, track: track, credits: song)?.channel, "UC1")
    }

    func testPrivateAndImportedTracksStayLocal() throws {
        let credit = try XCTUnwrap(PlayerCredit(.artist, track: song.track))
        XCTAssertTrue(credit.useLocal(offline: true))
        XCTAssertFalse(credit.useLocal(offline: false))
        var local = song.track
        local.videoId = nil
        XCTAssertTrue(try XCTUnwrap(PlayerCredit(.artist, track: local)).useLocal(offline: false))
        XCTAssertTrue(credit.matches(local))
        local.artistID = "UC2"
        XCTAssertFalse(credit.matches(local))
    }

    func testCommaInStageNameIsNotAnArtistSeparator() throws {
        var duo = song
        duo.artists = [NameRef(name: "Tyler, The Creator", id: "UC3"), NameRef(name: "Guest", id: "UC4")]
        let credit = try XCTUnwrap(PlayerCredit(.artist, track: duo.track, credits: duo))
        XCTAssertEqual(credit.name, "Tyler, The Creator")
        XCTAssertEqual(credit.channel, "UC3")
    }
}
