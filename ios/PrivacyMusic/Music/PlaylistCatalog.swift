import Foundation

extension UserPlaylist {
    var seconds: Double { songs.reduce(0) { $0 + Double(max(0, $1.duration ?? 0)) } }

    func matches(_ text: String) -> Bool {
        text.isEmpty || name.localizedStandardContains(text) || description.localizedStandardContains(text)
            || songs.contains { $0.matchesPlaylistQuery(text) }
    }
}

extension Song {
    func matchesPlaylistQuery(_ query: String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query) || artistText.localizedStandardContains(query)
            || album?.name.localizedStandardContains(query) == true
    }
}

enum PlaylistOrder: String, CaseIterable {
    case updated = "Нещодавно змінені", created = "Спочатку нові", oldest = "Спочатку старі"
    case name = "Назва А–Я", artist = "Перший виконавець", count = "Кількість пісень", duration = "Тривалість"

    func sorted(_ lists: [UserPlaylist]) -> [UserPlaylist] {
        lists.sorted { a, b in
            switch self {
            case .updated: return a.modified > b.modified
            case .created: return a.created > b.created
            case .oldest: return a.created < b.created
            case .name: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .artist:
                let first = a.songs.first?.artistText ?? ""
                return first.localizedStandardCompare(b.songs.first?.artistText ?? "") == .orderedAscending
            case .count: return a.songs.count > b.songs.count
            case .duration: return a.seconds > b.seconds
            }
        }
    }
}

enum PlaylistSongOrder: String, CaseIterable {
    case original = "Власний порядок", latest = "Спочатку нові", oldest = "Спочатку старі"
    case artist = "Виконавець", title = "Назва А–Я", album = "Альбом"
    case shortest = "Спочатку короткі", longest = "Спочатку довгі"

    // Keep source indices, including for repeated tracks in imported playlists.
    func indices(_ list: UserPlaylist, query: String, offline: Set<String>?) -> [Int] {
        let visible = list.songs.indices.filter {
            let song = list.songs[$0]
            return (offline?.contains(song.id) ?? true) && song.matchesPlaylistQuery(query)
        }
        guard self != .original else { return visible }
        return visible.sorted { i, j in
            let a = list.songs[i], b = list.songs[j]
            switch self {
            case .original: return i < j
            case .latest, .oldest:
                let x = list.addedAt?[a.id] ?? list.created
                let y = list.addedAt?[b.id] ?? list.created
                return self == .latest ? x > y : x < y
            case .artist: return a.artistText.localizedStandardCompare(b.artistText) == .orderedAscending
            case .title: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .album: return (a.album?.name ?? "").localizedStandardCompare(b.album?.name ?? "") == .orderedAscending
            case .shortest: return (a.duration ?? .max) < (b.duration ?? .max)
            case .longest: return (a.duration ?? 0) > (b.duration ?? 0)
            }
        }
    }
}

enum PlaylistText {
    // M3U/UTF-8 text: read YouTube IDs only. Never follow arbitrary URLs or open local paths.
    static func videoIDs(_ text: String) -> [String] {
        var seen = Set<String>(), ids: [String] = []
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            guard let url = URLComponents(string: String(word)), url.scheme?.lowercased() == "https",
                  let host = url.host?.lowercased() else { continue }
            let value: String?
            switch host {
            case "youtu.be": value = url.path.split(separator: "/").first.map(String.init)
            case "youtube.com", "music.youtube.com", "www.youtube.com", "m.youtube.com":
                value = url.queryItems?.first { $0.name == "v" }?.value
            default: continue
            }
            if let id = value, id.utf8.count == 11,
               id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil,
               seen.insert(id).inserted { ids.append(id) }
        }
        return ids
    }
}
