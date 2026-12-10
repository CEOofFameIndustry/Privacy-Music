import Foundation

/// A playlist made on this iPhone (or synced from the phone / computer: same uid and change time as there).
struct UserPlaylist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var description: String = ""
    var songs: [Song] = []
    var created: Int64
    var modified: Int64
}

/// One listening session of a song: when it started and how long it was actually heard.
struct PlayRecord: Codable, Hashable {
    var song: String
    var at: Int64
    var ms: Int64
}

/// The YouTube Music side of the library: likes, own playlists, listening history and statistics, recent searches.
/// Everything is kept only on this device (Application Support), never uploaded (sync with the user's own phone or
/// computer goes over the local network, end-to-end encrypted, see Link.swift).
@MainActor
final class MusicLibrary: ObservableObject {
    static let shared = MusicLibrary()

    private struct Stored: Codable {
        var liked: [Song] = []
        var likedAt: [String: Int64] = [:]
        var playlists: [UserPlaylist] = []
        var plays: [PlayRecord] = []
        var songs: [String: Song] = [:]
        /// Removals remembered for sync ("like:<id>", "playlist:<uid>" → time), so they spread instead of coming back.
        var tombs: [String: Int64] = [:]
        var statsOn = true
    }

    @Published private(set) var liked: [Song] = []
    @Published private(set) var playlists: [UserPlaylist] = []
    @Published private(set) var plays: [PlayRecord] = []
    @Published private(set) var searches: [String] = []
    @Published var statsOn = true { didSet { save() } }
    private(set) var likedAt: [String: Int64] = [:]
    private(set) var songs: [String: Song] = [:]
    private(set) var tombs: [String: Int64] = [:]
    /// Songs waiting for "Add to playlist" (the sheet is shown by RootView).
    struct Pick: Identifiable { let id = UUID(); let songs: [Song] }
    @Published var addToPlaylist: Pick?
    /// Bumped on every change (the link sends the library again when it changes).
    @Published private(set) var version = 0
    private let musicFile: URL
    private let searchesFile: URL
    private var canSaveLibrary = true

    nonisolated static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    init(directory: URL = Storage.root) {
        musicFile = directory.appendingPathComponent(Storage.musicFile.lastPathComponent)
        searchesFile = directory.appendingPathComponent(Storage.searchesFile.lastPathComponent)
        let legacyLikesFile = directory.appendingPathComponent(Storage.likesFile.lastPathComponent)
        if let s = loadLibrary() {
            liked = s.liked; likedAt = s.likedAt; playlists = s.playlists; plays = s.plays; songs = s.songs; tombs = s.tombs; statsOn = s.statsOn
        } else if let data = try? Data(contentsOf: legacyLikesFile), let list = try? JSONDecoder().decode([Song].self, from: data) {
            liked = list // likes from 0.3.0
        }
        if let data = try? Data(contentsOf: searchesFile), let list = try? JSONDecoder().decode([String].self, from: data) { searches = list }
    }

    private func loadLibrary() -> Stored? {
        let data: Data
        do {
            data = try Data(contentsOf: musicFile)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            canSaveLibrary = false
            return nil
        }

        do {
            return try JSONDecoder().decode(Stored.self, from: data)
        } catch {
            let recovery = musicFile.deletingLastPathComponent()
                .appendingPathComponent("music.broken-\(UUID().uuidString).json")
            do {
                try FileManager.default.moveItem(at: musicFile, to: recovery)
            } catch {
                canSaveLibrary = false
            }
            return nil
        }
    }

    /// Something that syncs changed outside this store (equalizer presets).
    func touch() { version += 1 }

    func save() {
        version += 1
        guard canSaveLibrary else { return }
        let s = Stored(liked: liked, likedAt: likedAt, playlists: playlists, plays: plays, songs: songs, tombs: tombs, statsOn: statsOn)
        if let data = try? JSONEncoder().encode(s) { try? Storage.write(data, to: musicFile) }
    }

    // MARK: likes

    func isLiked(_ id: String?) -> Bool { id.map { id in liked.contains { $0.id == id } } ?? false }

    func toggleLike(_ song: Song) { setLiked(song, !isLiked(song.id)) }

    func setLiked(_ song: Song, _ on: Bool, at: Int64 = MusicLibrary.now()) {
        liked.removeAll { $0.id == song.id }
        if on { liked.insert(song, at: 0); likedAt[song.id] = at; tombs["like:" + song.id] = nil }
        else { likedAt[song.id] = nil; tombs["like:" + song.id] = at }
        save()
    }

    /// The song behind a player track (for the like button in the player).
    static func song(from track: Track) -> Song? {
        guard let id = track.videoId else { return nil }
        return Song(id: id, title: track.title, artists: track.artist.map { [NameRef(name: $0, id: track.artistID)] } ?? [],
                    album: track.album.map { NameRef(name: $0, id: track.albumID) }, duration: track.duration.map { Int($0) }, thumbnail: track.thumbnail)
    }

    // MARK: playlists

    @discardableResult
    func createPlaylist(_ name: String, songs: [Song] = [], description: String = "") -> UserPlaylist {
        let now = Self.now()
        let p = UserPlaylist(id: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(), name: name.trimmingCharacters(in: .whitespaces),
                             description: description, songs: songs, created: now, modified: now)
        playlists.insert(p, at: 0)
        save()
        return p
    }

    func playlist(_ id: String) -> UserPlaylist? { playlists.first { $0.id == id } }

    func edit(_ id: String, _ change: (inout UserPlaylist) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        change(&playlists[i])
        playlists[i].modified = Self.now()
        save()
    }

    func add(_ new: [Song], to id: String) {
        edit(id) { p in for s in new where !p.songs.contains(where: { $0.id == s.id }) { p.songs.append(s) } }
    }

    func deletePlaylist(_ id: String) {
        playlists.removeAll { $0.id == id }
        tombs["playlist:" + id] = Self.now()
        save()
    }

    // MARK: history and statistics (Spotify's rules: a play counts after 30 s)

    /// Starts a listening record; returns its index for updates.
    func startPlay(_ song: Song) -> Int? {
        guard statsOn else { return nil }
        songs[song.id] = song
        plays.append(PlayRecord(song: song.id, at: Self.now(), ms: 0))
        if plays.count > 20_000 { plays.removeFirst(plays.count - 20_000) }
        return plays.count - 1
    }

    func updatePlay(_ index: Int, ms: Int64, final: Bool) {
        guard plays.indices.contains(index) else { return }
        plays[index].ms = ms
        if final { save() }
    }

    /// Recently played songs, newest first, each once.
    var history: [Song] {
        var seen = Set<String>()
        return plays.reversed().compactMap { r in seen.insert(r.song).inserted ? songs[r.song] : nil }
    }

    func clearHistory() { plays = []; save() }

    // MARK: sync helpers (Link.swift)

    func mergeSong(_ s: Song) { if songs[s.id] == nil { songs[s.id] = s } }

    /// Plays from another device that are not here yet (same song, start within a second); longer listening wins.
    func mergePlays(_ list: [PlayRecord], songs new: [String: Song]) -> Bool {
        var changed = false
        var index: [String: [Int]] = [:]
        for (i, p) in plays.enumerated() { index[p.song, default: []].append(i) }
        for p in list where p.ms > 0 {
            if let i = index[p.song]?.first(where: { abs(plays[$0].at - p.at) <= 1000 }) {
                if p.ms > plays[i].ms { plays[i].ms = p.ms; changed = true }
                continue
            }
            guard let s = new[p.song] ?? songs[p.song] else { continue }
            songs[s.id] = s
            plays.append(p)
            changed = true
        }
        if changed { plays.sort { $0.at < $1.at }; save() }
        return changed
    }

    func replaceAll(liked: [Song], likedAt: [String: Int64], playlists: [UserPlaylist], tombs: [String: Int64]) {
        self.liked = liked; self.likedAt = likedAt; self.playlists = playlists; self.tombs = tombs
        save()
    }

    // MARK: searches

    func addSearch(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searches.removeAll { $0.caseInsensitiveCompare(q) == .orderedSame }
        searches.insert(q, at: 0)
        searches = Array(searches.prefix(20))
        if let data = try? JSONEncoder().encode(searches) { try? Storage.write(data, to: searchesFile) }
    }

    func clearSearches() {
        searches = []
        try? FileManager.default.removeItem(at: searchesFile)
    }
}

// MARK: - Library sync with the user's computer (Link.swift). Same wire format and rules as the phone's
// Library.syncDump / syncMerge and the computer's db.rs: the newest change wins per like and per playlist.
extension MusicLibrary {
    func syncDump(cats: Set<String>) -> JSONObj {
        var o: JSONObj = ["t": "sync", "cats": Array(cats)]
        if cats.contains("likes") {
            o["likes"] = liked.map { s -> [Any] in [PlaylistShare.wire(s), likedAt[s.id] ?? 0] }
            o["unlikes"] = tombs.filter { $0.key.hasPrefix("like:") }.map { k, at -> [Any] in [String(k.dropFirst(5)), at] }
        }
        if cats.contains("playlists") {
            o["playlists"] = playlists.map { p -> JSONObj in
                ["uid": p.id, "name": p.name, "desc": p.description, "created": p.created, "modified": p.modified, "songs": p.songs.map(PlaylistShare.wire)]
            }
            o["pldel"] = tombs.filter { $0.key.hasPrefix("playlist:") }.map { k, at -> [Any] in [String(k.dropFirst(9)), at] }
        }
        if cats.contains("stats") {
            var used: JSONObj = [:]
            for p in plays where p.ms > 0 { if used[p.song] == nil, let s = songs[p.song] { used[p.song] = PlaylistShare.wire(s) } }
            o["pl_songs"] = used
            o["plays"] = plays.filter { $0.ms > 0 && used[$0.song] != nil }.map { p -> [Any] in [p.song, p.at, p.ms] }
        }
        return o
    }

    /// Applies the computer's library (only kinds it sent and this iPhone accepts). True if anything changed.
    func syncMerge(_ o: JSONObj, accept: Set<String>) -> Bool {
        let sent = Set((o["cats"] as? [String]) ?? ["likes", "playlists", "saved"])
        let take = sent.intersection(accept)
        func pairs(_ k: String) -> [[Any]] { (o[k] as? [Any])?.compactMap { $0 as? [Any] } ?? [] }
        func num(_ x: Any?) -> Int64 { (x as? NSNumber)?.int64Value ?? 0 }
        var changed = false
        if take.contains("likes") {
            for p in pairs("likes") where p.count == 2 {
                guard let w = p[0] as? JSONObj, let s = PlaylistShare.song(w) else { continue }
                let at = num(p[1])
                if isLiked(s.id) || (tombs["like:" + s.id] ?? -1) >= at { continue }
                liked.insert(s, at: 0); likedAt[s.id] = at; tombs["like:" + s.id] = nil; changed = true
            }
            for p in pairs("unlikes") where p.count == 2 {
                guard let id = p[0] as? String else { continue }
                let at = num(p[1])
                if let when = likedAt[id], isLiked(id) {
                    if when <= at { liked.removeAll { $0.id == id }; likedAt[id] = nil; tombs["like:" + id] = at; changed = true }
                } else {
                    tombs["like:" + id] = max(tombs["like:" + id] ?? 0, at)
                }
            }
        }
        if take.contains("playlists") {
            for p in (o["playlists"] as? [Any])?.compactMap({ $0 as? JSONObj }) ?? [] {
                guard let uid = p.s("uid") else { continue }
                let modified = num(p["modified"])
                let list = UserPlaylist(id: uid, name: p.s("name") ?? "", description: p.s("desc") ?? "",
                                        songs: p.a("songs").compactMap(PlaylistShare.song), created: num(p["created"]), modified: modified)
                if let i = playlists.firstIndex(where: { $0.id == uid }) {
                    if playlists[i].modified >= modified { continue }
                    playlists[i] = list; changed = true
                } else {
                    if (tombs["playlist:" + uid] ?? -1) >= modified { continue }
                    playlists.insert(list, at: 0); tombs["playlist:" + uid] = nil; changed = true
                }
            }
            for p in pairs("pldel") where p.count == 2 {
                guard let uid = p[0] as? String else { continue }
                let at = num(p[1])
                if let i = playlists.firstIndex(where: { $0.id == uid }) {
                    if playlists[i].modified <= at { playlists.remove(at: i); tombs["playlist:" + uid] = at; changed = true }
                } else {
                    tombs["playlist:" + uid] = max(tombs["playlist:" + uid] ?? 0, at)
                }
            }
        }
        if take.contains("stats") {
            var newSongs: [String: Song] = [:]
            for (k, v) in (o["pl_songs"] as? JSONObj) ?? [:] { if let w = v as? JSONObj, let s = PlaylistShare.song(w) { newSongs[k] = s } }
            let list = pairs("plays").compactMap { p -> PlayRecord? in
                guard p.count == 3, let id = p[0] as? String else { return nil }
                return PlayRecord(song: id, at: num(p[1]), ms: num(p[2]))
            }
            if mergePlays(list, songs: newSongs) { changed = true }
        }
        if changed { save() }
        return changed
    }
}
