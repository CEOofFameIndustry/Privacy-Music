import XCTest
@testable import PrivacyMusic

final class PhoneTasteTests: XCTestCase {
    func testMixBalancesSourcesAndExcludesHiddenLocalDuplicateAndVideo() {
        let recent = [Song(id: "local:demo", title: "Demo"), song("a"), song("b")]
        let liked = [song("a"), song("blocked"), song("c"), song("e")]
        let chosen = [Song(id: "video", title: "Video", isVideo: true), song("d")]
        let mixed = TasteMix.weave([recent, liked, chosen], excluding: ["blocked"], limit: 4)
        XCTAssertEqual(mixed.map(\.id), ["a", "c", "d", "b"])
        XCTAssertTrue(TasteMix.weave([recent], excluding: [], limit: 0).isEmpty)
        XCTAssertTrue(TasteMix.weave([[]], excluding: [], limit: 4).isEmpty)
    }

    func testLocalDiscoveryAndCatalogueDeduplication() throws {
        let seed = try XCTUnwrap(TasteArtist.seeds.first)
        let neighbours = TasteArtist.neighbours(of: seed)
        XCTAssertFalse(neighbours.isEmpty)
        XCTAssertFalse(neighbours.contains(seed))
        let artist = ArtistItem(browseId: "UC123", name: seed.name.uppercased(), subtitle: "", thumbnail: "art")
        let other = Song(id: "two", title: "Title", artists: [NameRef(name: "Guest", id: "UC456")])
        let shelves = [Shelf(items: [.artist(artist), .artist(artist), .song(other)], style: .list)]
        let found = TasteArtist.catalogue(shelves)
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(try XCTUnwrap(found.first).matches(seed))
        XCTAssertEqual(TasteArtist.catalogue(shelves, includeCredits: true).map(\.browseID), ["UC123", "UC456"])
        XCTAssertEqual(TasteArtist.unique(found + [seed, TasteArtist(name: "Alias", browseID: "UC123")]), found)
    }

    @MainActor func testProfileIsolationAndMutuallyExclusivePinHide() async throws {
        let suite = "test.taste." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var profile = "first"
        let taste = PhoneTaste(defaults: defaults, currentProfile: { profile })
        let a = song("a"), b = song("b")
        taste.togglePin(a)
        taste.toggleHidden(a)
        XCTAssertFalse(taste.isPinned(a.id))
        XCTAssertTrue(taste.isHidden(a.id))
        taste.togglePin(a)
        taste.toggleHidden(b)
        taste.setArtists([TasteArtist(name: "Band")])
        profile = "second"
        taste.reload()
        XCTAssertTrue(taste.artists.isEmpty && taste.pins.isEmpty && taste.hidden.isEmpty)
        taste.togglePin(b)
        profile = "first"
        taste.reload()
        XCTAssertEqual(taste.pins, [a])
        XCTAssertEqual(taste.hidden, [b])
        XCTAssertEqual(taste.artists.map(\.name), ["Band"])
        taste.togglePin(a)
        taste.setArtists([], restoring: [b.id])
        XCTAssertTrue(taste.pins.isEmpty && taste.hidden.isEmpty && taste.artists.isEmpty)
    }

    private func song(_ id: String) -> Song { Song(id: id, title: id) }
}
