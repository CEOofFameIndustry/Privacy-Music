import XCTest
@testable import PrivacyMusic

final class HomeRecommendationsTests: XCTestCase {
    func testCountsCompletePlaysAndFiltersUnavailableSongs() {
        let songs = [
            "repeat": song("repeat", duration: 150),
            "short": song("short", duration: 20),
            "skipped": song("skipped", duration: 200),
        ]
        let plays = [
            PlayRecord(song: "repeat", at: 1, ms: 30_000),
            PlayRecord(song: "repeat", at: 2, ms: 31_000),
            PlayRecord(song: "short", at: 3, ms: 17_999),
            PlayRecord(song: "short", at: 4, ms: 18_000),
            PlayRecord(song: "skipped", at: 5, ms: 29_999),
            PlayRecord(song: "missing", at: 6, ms: 80_000),
        ]

        XCTAssertEqual(HomeRecommendations.frequentSongs(plays: plays, songs: songs, limit: 6).map(\.id), ["repeat", "short"])
    }

    func testTiesPreferLatestQualifiedPlayThenIDAndRespectLimit() {
        let songs = Dictionary(uniqueKeysWithValues: ["a", "b", "c"].map { ($0, song($0)) })
        let plays = [
            PlayRecord(song: "c", at: 1, ms: 35_000),
            PlayRecord(song: "c", at: 9, ms: 3_000),
            PlayRecord(song: "b", at: 2, ms: 40_000),
            PlayRecord(song: "a", at: 2, ms: 32_000),
        ]

        XCTAssertEqual(HomeRecommendations.frequentSongs(plays: plays, songs: songs, limit: 2).map(\.id), ["a", "b"])
        XCTAssertTrue(HomeRecommendations.frequentSongs(plays: plays, songs: songs, limit: 0).isEmpty)
    }

    private func song(_ id: String, duration: Int? = nil) -> Song {
        Song(id: id, title: id, artists: [], album: nil, duration: duration, thumbnail: nil)
    }
}
