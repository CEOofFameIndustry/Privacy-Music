import XCTest
@testable import PrivacyMusic

final class PlaylistCatalogTests: XCTestCase {
    private let first = Song(id: "aaaaaaaaaa1", title: "B", artists: [NameRef(name: "Jane")], duration: 210)
    private let second = Song(id: "aaaaaaaaaa2", title: "A", artists: [NameRef(name: "Anna")], album: NameRef(name: "XX"))

    func testSortingAndFilteringPreserveOriginalIndicesAndDuplicates() {
        let list = UserPlaylist(id: "mix", name: "Mix", songs: [first, second, first], created: 1, modified: 2,
                                addedAt: [second.id: 2])
        XCTAssertEqual(PlaylistSongOrder.artist.indices(list, query: "", offline: nil), [1, 0, 2])
        XCTAssertEqual(PlaylistSongOrder.latest.indices(list, query: "", offline: nil), [1, 0, 2])
        XCTAssertEqual(PlaylistSongOrder.shortest.indices(list, query: "", offline: nil), [0, 2, 1])
        XCTAssertEqual(PlaylistSongOrder.original.indices(list, query: "xx", offline: nil), [1])
        XCTAssertEqual(PlaylistSongOrder.original.indices(list, query: "Jane", offline: [first.id]), [0, 2])
        XCTAssertEqual(PlaylistSongOrder.title.indices(list, query: "Jane", offline: [second.id]), [])
        XCTAssertTrue(list.matches("ANNA"))
    }

    func testTextPlaylistRecognizesYouTubeOnly() {
        let text = """
        #EXTM3U
        file:///track.mp3
        https://music.youtube.com/watch?v=aaaaaaaaaa1&list=X
        https://youtu.be/aaaaaaaaaa2
        https://www.youtube.com/watch?v=aaaaaaaaaa1
        https://example.org/watch?v=aaaaaaaaaa3
        https://youtu.be/bad
        """
        XCTAssertEqual(PlaylistText.videoIDs(text), [first.id, second.id])
        XCTAssertEqual(PlaylistText.videoIDs(PlaylistShare.asText(name: "Mix", songs: [first, second])), [first.id, second.id])
    }

    @MainActor
    func testLikesAndSongDatesSurviveReorderAndBackup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let music = MusicLibrary(directory: dir)
        music.setLiked(first, true)
        XCTAssertEqual(music.likedPlaylist.songs, [first])
        XCTAssertTrue(music.playlists.isEmpty)
        music.setLiked(first, false)
        XCTAssertTrue(music.likedPlaylist.songs.isEmpty)
        let list = music.createPlaylist("Mix", songs: [first])
        music.add([second, second], to: list.id)
        let date = try XCTUnwrap(music.playlist(list.id)?.addedAt?[second.id])
        music.edit(list.id) { $0.songs.reverse() }
        let snapshot = BackupLibrary(music)
        let restored = try BackupImport.preview(file: snapshot.json())
        XCTAssertEqual(restored.playlists.first?.addedAt?[second.id], date)
        XCTAssertEqual(restored.playlists.first?.songs, [second, first])
        music.edit(list.id) { $0.songs.removeFirst() }
        XCTAssertNil(music.playlist(list.id)?.addedAt?[second.id])
    }
}
