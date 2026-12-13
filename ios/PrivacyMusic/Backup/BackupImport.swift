import CryptoKit
import Foundation

/// What a backup contained, counted the same way as the desktop's restore() (desktop/src/backup.rs).
struct RestoreSummary: Equatable {
    var songs = 0
    var liked = 0
    var playlists = 0
    var saved = 0
    var history = 0
    var plays = 0
    var searches = 0
    var settings = 0
    /// Songs that were local files on the phone: their audio is not in the backup.
    var phoneFiles = 0
    var playlistNames: [String] = []
    /// Language recorded by the source app. Restoring the library leaves preferences alone.
    var language: String?

    init() {}

    init(payload: [String: Any]) {
        let library = payload["library"] as? [String: Any] ?? [:]
        func rows(_ table: String) -> [[String: Any]] { library[table] as? [[String: Any]] ?? [] }
        func present(_ value: Any?) -> Bool { value != nil && !(value is NSNull) }

        var known = Set<String>()
        for row in rows("songs") {
            guard let json = row["json"] as? String,
                  let song = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
                  let id = song["id"] as? String else { continue }
            if id.hasPrefix("content:") || id.hasPrefix("file:") { phoneFiles += 1; continue }
            known.insert(id)
            songs += 1
            if present(row["liked_at"]) { liked += 1 }
        }
        history = rows("history").filter { known.contains($0["song_id"] as? String ?? "") }.count
        plays = rows("plays").filter { known.contains($0["song_id"] as? String ?? "") }.count
        let playlistRows = rows("playlists")
        playlists = playlistRows.count
        playlistNames = playlistRows.map { $0["name"] as? String ?? "Playlist" }
        saved = rows("saved").filter { ["album", "playlist", "artist"].contains($0["kind"] as? String ?? "") }.count
        searches = rows("searches").count
        let prefs = payload["settings"] as? [String: Any] ?? [:]
        settings = prefs.count
        if let lang = prefs["ui_lang"] as? String, I18n.isSupported(lang) { language = lang }
    }
}

/// Deliberate allowlist shared by both export modes and by the restore preview.
struct BackupLibrary: Equatable {
    var liked: [Song]
    var likedAt: [String: Int64]
    var playlists: [UserPlaylist]

    @MainActor
    init(_ music: MusicLibrary) {
        liked = music.liked.filter(Self.portable)
        likedAt = music.likedAt
        playlists = music.playlists.map { original in
            var value = original
            value.songs = value.songs.filter(Self.portable)
            return value
        }
    }

    private static func portable(_ song: Song) -> Bool {
        !song.id.isEmpty && !song.id.contains(":")
    }

    /// Only the songs referenced by likes and playlists. Never enumerate the statistics song cache.
    func json() throws -> Data {
        var songs: [JSONObj] = [], lists: [JSONObj] = [], positions: [JSONObj] = []
        var seen = Set<String>()
        func include(_ song: Song, liked: Bool) throws {
            guard seen.insert(song.id).inserted else { return }
            var metadata = PlaylistShare.wire(song)
            if song.isVideo { metadata["isVideo"] = true }
            let bytes = try JSONSerialization.data(withJSONObject: metadata)
            var row: JSONObj = ["id": song.id, "json": String(decoding: bytes, as: UTF8.self)]
            if liked { row["liked_at"] = likedAt[song.id] ?? 0 }
            songs.append(row)
        }
        for song in liked { try include(song, liked: true) }
        for (i, list) in playlists.enumerated() {
            lists.append(["id": i + 1, "uid": list.id, "name": list.name, "description": list.description,
                          "created_at": list.created, "modified": list.modified])
            for (position, song) in list.songs.enumerated() {
                try include(song, liked: false)
                var row: JSONObj = ["playlist_id": i + 1, "position": position, "song_id": song.id]
                if let added = list.addedAt?[song.id] { row["added_at"] = added }
                positions.append(row)
            }
        }
        let library: JSONObj = ["songs": songs, "playlists": lists, "playlist_songs": positions]
        let payload: JSONObj = ["format": 1, "source": "ios", "created": MusicLibrary.now(), "library": library]
        return try JSONSerialization.data(withJSONObject: payload)
    }

    fileprivate init(payload: JSONObj) throws {
        guard payload["format"] as? Int == 1, let library = payload["library"] as? JSONObj,
              let rows = library["songs"] as? [JSONObj], let lists = library["playlists"] as? [JSONObj],
              let entries = library["playlist_songs"] as? [JSONObj] else { throw BackupError.notABackup }

        var known: [String: Song] = [:]
        var likes: [Song] = [], times: [String: Int64] = [:]
        for row in rows {
            guard let json = row.s("json"),
                  let metadata = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? JSONObj,
                  var song = PlaylistShare.song(metadata), Self.portable(song),
                  row["local"] as? Int != 1, known[song.id] == nil else { continue }
            song.isVideo = metadata["isVideo"] as? Bool ?? false
            known[song.id] = song
            if let at = row["liked_at"] as? Int64 {
                likes.append(song)
                times[song.id] = at
            }
        }
        if payload.s("source") != "ios" {
            likes.sort { (times[$0.id] ?? 0) > (times[$1.id] ?? 0) }
        }

        var positions: [Int64: [(Int, Song)]] = [:]
        var dates: [Int64: [String: Int64]] = [:]
        for entry in entries {
            guard let id = entry["playlist_id"] as? Int64, let songID = entry.s("song_id"),
                  let song = known[songID], let index = entry["position"] as? Int else { continue }
            positions[id, default: []].append((index, song))
            if let added = entry["added_at"] as? Int64 { dates[id, default: [:]][songID] = added }
        }
        var result: [UserPlaylist] = []
        var seen = Set<String>()
        for row in lists {
            guard let id = row["id"] as? Int64, let name = row["name"] as? String else { throw BackupError.badPayload }
            let created = row["created_at"] as? Int64 ?? 0
            // Older Android versions have numeric IDs only. Keep re-importing such files idempotent.
            let identity = Data("\(id):\(created):\(name)".utf8)
            let uid = row.s("uid") ?? SHA256.hash(data: identity).prefix(16).map { String(format: "%02x", $0) }.joined()
            guard seen.insert(uid).inserted else { throw BackupError.badPayload }
            let songs = (positions[id] ?? []).sorted { $0.0 < $1.0 }.map { $0.1 }
            result.append(UserPlaylist(id: uid, name: name, description: row.s("description") ?? "", songs: songs,
                                       created: created, modified: row["modified"] as? Int64 ?? created, addedAt: dates[id]))
        }
        liked = likes
        likedAt = times
        playlists = result
    }
}

enum BackupImport {
    /// Does not write any bytes or modify the library. File type is determined by the authenticated header.
    static func preview(file: Data, key: Data? = nil) throws -> BackupLibrary {
        let json: Data
        if file.starts(with: Backup.magic) {
            guard let key else { throw BackupError.wrongKeyOrDamaged }
            json = try Backup.decrypt(file, key: key)
        } else {
            guard key == nil else { throw BackupError.notABackup }
            json = file
        }
        guard let payload = try? JSONSerialization.jsonObject(with: json) as? JSONObj else { throw BackupError.badPayload }
        return try BackupLibrary(payload: payload)
    }
}
