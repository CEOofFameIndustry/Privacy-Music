import Foundation

/// Liked YouTube Music songs and recent searches. Kept only on this device (Application Support), never uploaded.
@MainActor
final class MusicLibrary: ObservableObject {
    @Published private(set) var liked: [Song] = []
    @Published private(set) var searches: [String] = []

    init() {
        if let data = try? Data(contentsOf: Storage.likesFile), let list = try? JSONDecoder().decode([Song].self, from: data) { liked = list }
        if let data = try? Data(contentsOf: Storage.searchesFile), let list = try? JSONDecoder().decode([String].self, from: data) { searches = list }
    }

    func isLiked(_ id: String?) -> Bool { id.map { id in liked.contains { $0.id == id } } ?? false }

    func toggleLike(_ song: Song) {
        if let i = liked.firstIndex(where: { $0.id == song.id }) { liked.remove(at: i) } else { liked.insert(song, at: 0) }
        if let data = try? JSONEncoder().encode(liked) { try? Storage.write(data, to: Storage.likesFile) }
    }

    /// The song behind a player track (for the like button in the player).
    static func song(from track: Track) -> Song? {
        guard let id = track.videoId else { return nil }
        return Song(id: id, title: track.title, artists: track.artist.map { [NameRef(name: $0, id: track.artistID)] } ?? [],
                    album: track.album.map { NameRef(name: $0, id: track.albumID) }, duration: track.duration.map { Int($0) }, thumbnail: track.thumbnail)
    }

    func addSearch(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searches.removeAll { $0.caseInsensitiveCompare(q) == .orderedSame }
        searches.insert(q, at: 0)
        searches = Array(searches.prefix(20))
        if let data = try? JSONEncoder().encode(searches) { try? Storage.write(data, to: Storage.searchesFile) }
    }

    func clearSearches() {
        searches = []
        try? FileManager.default.removeItem(at: Storage.searchesFile)
    }
}
