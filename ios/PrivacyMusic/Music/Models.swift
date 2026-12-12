import Foundation

typealias JSONObj = [String: Any]

extension Dictionary where Key == String, Value == Any {
    /// Nested object at a key path ("contents", "tabRenderer", …), or nil.
    func o(_ path: String...) -> JSONObj? {
        var cur: JSONObj? = self
        for key in path { cur = cur?[key] as? JSONObj; if cur == nil { return nil } }
        return cur
    }
    /// Array of objects at a key (missing = empty).
    func a(_ key: String) -> [JSONObj] { (self[key] as? [Any])?.compactMap { $0 as? JSONObj } ?? [] }
    /// Non-empty string at a key.
    func s(_ key: String) -> String? { (self[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
}

/// An artist or album reference inside a song ("name", with a browse id when it can be opened).
struct NameRef: Codable, Hashable {
    var name: String
    var id: String?
}

/// A song or video from YouTube Music.
struct Song: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var artists: [NameRef] = []
    var album: NameRef?
    var duration: Int?
    var thumbnail: String?
    var isVideo = false
    var year: Int? = nil

    var artistText: String { artists.map(\.name).joined(separator: ", ") }

    /// The player's track for this song (plays from YouTube Music).
    var track: Track {
        Track(id: "yt:" + id, title: title, artist: artistText.isEmpty ? nil : artistText, album: album?.name,
              duration: duration.map(Double.init), fileName: "", hasCover: false, addedAt: Date(),
              videoId: id, thumbnail: YTParser.resize(thumbnail, 544), artistID: artists.first?.id, albumID: album?.id, year: year)
    }
}

struct AlbumItem: Hashable {
    var browseId: String
    var playlistId: String?
    var title: String
    var subtitle: String
    var thumbnail: String?
}

struct PlaylistItem: Hashable {
    var browseId: String
    var title: String
    var subtitle: String
    var thumbnail: String?
    var playlistId: String?
}

struct ArtistItem: Hashable {
    var browseId: String
    var name: String
    var subtitle: String
    var thumbnail: String?
}

enum Item: Hashable, Identifiable {
    case song(Song)
    case album(AlbumItem)
    case playlist(PlaylistItem)
    case artist(ArtistItem)

    var id: String {
        switch self {
        case .song(let s): return "s:" + s.id
        case .album(let a): return "a:" + a.browseId
        case .playlist(let p): return "p:" + p.browseId
        case .artist(let a): return "r:" + a.browseId
        }
    }
    var title: String {
        switch self {
        case .song(let s): return s.title
        case .album(let a): return a.title
        case .playlist(let p): return p.title
        case .artist(let a): return a.name
        }
    }
    var subtitle: String {
        switch self {
        case .song(let s): return s.artistText
        case .album(let a): return a.subtitle
        case .playlist(let p): return p.subtitle
        case .artist(let a): return a.subtitle
        }
    }
    var thumbnail: String? {
        switch self {
        case .song(let s): return s.thumbnail
        case .album(let a): return a.thumbnail
        case .playlist(let p): return p.thumbnail
        case .artist(let a): return a.thumbnail
        }
    }
    var song: Song? { if case .song(let s) = self { return s }; return nil }
    var isArtist: Bool { if case .artist = self { return true }; return false }
}

enum ShelfStyle { case list, carousel }

struct Shelf: Identifiable {
    let id = UUID()
    var title: String?
    var items: [Item]
    var style: ShelfStyle
    var isTopResult = false
}

enum PageKind { case album, playlist, artist, other }

struct PageHeader {
    var title: String
    var subtitle: String = ""
    var secondSubtitle: String = ""
    var description: String?
    var thumbnail: String?
    var playlistId: String?
    var radioPlaylistId: String?
    var kind: PageKind = .other
}

struct Page {
    var header: PageHeader?
    var shelves: [Shelf]
    var songs: [Song] { shelves.filter { $0.style == .list }.flatMap { $0.items.compactMap(\.song) } }
}

enum Endpoint {
    case browse(id: String, params: String?, pageType: String?)
    case watch(videoId: String?, playlistId: String?, params: String?)
    case search(query: String)
}
