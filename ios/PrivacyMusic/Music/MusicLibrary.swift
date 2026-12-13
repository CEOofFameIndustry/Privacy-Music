import Foundation

/// A playlist made on this iPhone (or synced from the phone / computer: same uid and change time as there).
struct UserPlaylist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var description: String = ""
    var songs: [Song] = []
    var created: Int64
    var modified: Int64
    /// Initial songs inherit created. Older synced lists may have no per-song dates.
    var addedAt: [String: Int64]? = nil

    mutating func updateDates(previous: Set<String>, now: Int64) {
        let current = Set(songs.map(\.id))
        var dates = (addedAt ?? [:]).filter { current.contains($0.key) }
        for id in current.subtracting(previous) { dates[id] = now }
        addedAt = dates.isEmpty ? nil : dates
    }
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
    static var shared = MusicLibrary(directory: PhoneProfile.currentDirectory)

    private struct Stored: Codable {
        var liked: [Song] = []
        var likedAt: [String: Int64] = [:]
        var playlists: [UserPlaylist] = []
        // Decoded only for the 0.4 migration. Nil values are omitted from all subsequent writes.
        var plays: [PlayRecord]?
        var songs: [String: Song]?
        /// Removals remembered for sync ("like:<id>", "playlist:<uid>" → time), so they spread instead of coming back.
        var tombs: [String: Int64] = [:]
        var statsOn = true
    }

    @Published private(set) var liked: [Song] = [] {
        didSet { likedIDs = Set(liked.map(\.id)) }
    }
    private var likedIDs = Set<String>()
    @Published private(set) var playlists: [UserPlaylist] = []
    @Published private(set) var plays: [PlayRecord] = []
    @Published private(set) var searches: [String] = []
    @Published private(set) var statsUnavailable = false
    @Published var storageError: String?
    @Published var statsOn = true {
        didSet {
            if !statsOn { activePlay = nil }
            if initialized { persistLibrary() }
        }
    }
    private(set) var likedAt: [String: Int64] = [:]
    private(set) var songs: [String: Song] = [:]
    private(set) var tombs: [String: Int64] = [:]
    /// Songs waiting for "Add to playlist" (the sheet is shown by RootView).
    struct Pick: Identifiable { let id = UUID(); let songs: [Song] }
    @Published var addToPlaylist: Pick?
    /// Bumped on every change (the link sends the library again when it changes).
    @Published private(set) var version = 0
    private let musicFile: URL
    private let vault: StatsVault
    private(set) var activePlay: Int?
    private var initialized = false
    private var canSaveLibrary = true

    nonisolated static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    init(directory: URL = Storage.root, vault: StatsVault? = nil) {
        musicFile = directory.appendingPathComponent(Storage.musicFile.lastPathComponent)
        self.vault = vault ?? StatsVault(directory: directory)
        let legacyLikesFile = directory.appendingPathComponent(Storage.likesFile.lastPathComponent)
        let stored = loadLibrary()
        if let s = stored {
            liked = s.liked; likedAt = s.likedAt; playlists = s.playlists; tombs = s.tombs; statsOn = s.statsOn
        } else if canSaveLibrary, let data = try? Data(contentsOf: legacyLikesFile),
                  let list = try? JSONDecoder().decode([Song].self, from: data) {
            liked = list // likes from 0.3.0
        }
        do {
            guard canSaveLibrary else { throw StatsVault.Failure.unavailable }
            try loadPrivateData(in: directory, legacy: stored)
        } catch {
            // If private data is still in music.json, even a like must not overwrite it.
            if stored?.plays != nil || stored?.songs != nil { canSaveLibrary = false }
            statsUnavailable = true
        }
        likedIDs = Set(liked.map(\.id))
        initialized = true
    }

    private func loadPrivateData(in directory: URL, legacy: Stored?) throws {
        let searchesFile = directory.appendingPathComponent(Storage.searchesFile.lastPathComponent)
        let oldSearches = try StatsVault.readIfPresent(searchesFile)
        let hasLegacy = legacy?.plays != nil || legacy?.songs != nil
        let previous = try vault.load()
        var state = previous ?? StatsVault.Contents()
        if hasLegacy || oldSearches != nil {
            if let plays = legacy?.plays { state.plays = plays }
            if let songs = legacy?.songs { state.songs = songs }
            if let data = oldSearches { state.searches = try JSONDecoder().decode([String].self, from: data) }
            // After an interrupted migration the verified vault and any remaining old files must agree.
            if let previous {
                guard previous == state else { throw StatsVault.Failure.unavailable }
            } else {
                try vault.save(state)
                guard try vault.load() == state else { throw StatsVault.Failure.unavailable }
            }
            if hasLegacy { try writeLibrary() }
            if oldSearches != nil { try FileManager.default.removeItem(at: searchesFile) }
        }
        let restored = directory.appendingPathComponent("Restored/backup.json")
        try vault.protectArchive(restored)
        if FileManager.default.fileExists(atPath: directory.path) {
            for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                where url.lastPathComponent.hasPrefix("music.broken-") && url.pathExtension == "json" {
                try vault.protectArchive(url)
            }
        }
        plays = state.plays; songs = state.songs; searches = state.searches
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
            do {
                try vault.protectArchive(musicFile, as: "music.broken-\(UUID().uuidString).json")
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
        persistLibrary()
    }

    private func persistLibrary() {
        do { try writeLibrary() }
        catch { storageError = T("Не вдалося зберегти медіатеку: {0}", error.localizedDescription) }
    }

    private func writeLibrary() throws {
        guard canSaveLibrary else { throw CocoaError(.fileWriteNoPermission) }
        let state = Stored(liked: liked, likedAt: likedAt, playlists: playlists, tombs: tombs, statsOn: statsOn)
        try Storage.write(JSONEncoder().encode(state), to: musicFile)
    }

    // MARK: likes

    func isLiked(_ id: String?) -> Bool { id.map { likedIDs.contains($0) } ?? false }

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
                    album: track.album.map { NameRef(name: $0, id: track.albumID) }, duration: track.duration.map { Int($0) }, thumbnail: track.thumbnail, year: track.year)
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
        var list = playlists[i]
        let previous = Set(list.songs.map(\.id))
        change(&list)
        list.modified = Self.now()
        list.updateDates(previous: previous, now: list.modified)
        playlists[i] = list
        save()
    }

    func add(_ new: [Song], to id: String) {
        edit(id) { p in
            var ids = Set(p.songs.map(\.id))
            p.songs += new.filter { ids.insert($0.id).inserted }
        }
    }

    func deletePlaylist(_ id: String) {
        playlists.removeAll { $0.id == id }
        tombs["playlist:" + id] = Self.now()
        save()
    }

    // MARK: history and statistics (Spotify's rules: a play counts after 30 s)

    /// The token is valid only for this play. A late player callback cannot revive cleared history.
    func startPlay(_ song: Song) -> Int? {
        guard !PhonePolicy.offline, statsOn, !statsUnavailable else { return nil }
        let token = Int.random(in: 0..<Int.max)
        activePlay = token
        songs[song.id] = song
        plays.append(PlayRecord(song: song.id, at: Self.now(), ms: 0))
        if plays.count > 20_000 {
            plays.removeFirst(plays.count - 20_000)
            let used = Set(plays.map(\.song))
            songs = songs.filter { used.contains($0.key) }
        }
        return token
    }

    func updatePlay(_ token: Int, ms: Int64, final: Bool) {
        guard !PhonePolicy.offline, statsOn, !statsUnavailable, token == activePlay, let last = plays.indices.last, ms >= plays[last].ms else { return }
        if plays[last].ms != ms { plays[last].ms = ms }
        if final { persistPrivateData() }
    }

    /// Recently played songs, newest first, each once.
    var history: [Song] {
        var seen = Set<String>()
        return plays.reversed().compactMap { r in seen.insert(r.song).inserted ? songs[r.song] : nil }
    }

    @discardableResult
    func clearHistory() -> Bool {
        guard persistPrivateData(clearing: true) else { return false }
        activePlay = nil
        plays = []
        songs = [:]
        return true
    }

    @discardableResult
    private func persistPrivateData(clearing: Bool = false, queries: [String]? = nil) -> Bool {
        guard !statsUnavailable else { return false }
        do {
            try vault.save(.init(plays: clearing ? [] : plays, songs: clearing ? [:] : songs, searches: queries ?? searches))
            if let queries { searches = queries }
            return true
        } catch {
            statsUnavailable = true
            activePlay = nil
            return false
        }
    }

    // MARK: sync helpers (Link.swift)

    func replaceAll(liked: [Song], likedAt: [String: Int64], playlists: [UserPlaylist], tombs: [String: Int64]) throws {
        guard canSaveLibrary else { throw CocoaError(.fileWriteNoPermission) }
        let state = Stored(liked: liked, likedAt: likedAt, playlists: playlists, tombs: tombs, statsOn: statsOn)
        try Storage.write(JSONEncoder().encode(state), to: musicFile)
        self.liked = liked; self.likedAt = likedAt; self.playlists = playlists; self.tombs = tombs
        touch()
    }

    // MARK: searches

    func addSearch(_ q: String) {
        guard !PhonePolicy.offline, !UserDefaults.standard.bool(forKey: "phone.noSearch") else { return }
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let recent = searches.filter { $0.caseInsensitiveCompare(q) != .orderedSame }
        persistPrivateData(queries: [q] + Array(recent.prefix(19)))
    }

    func clearSearches() {
        persistPrivateData(queries: [])
    }
}

// MARK: - Library sync with the user's computer (Link.swift). Same wire format and rules as the phone's
// Library.syncDump / syncMerge and the computer's db.rs: the newest change wins per like and per playlist.
extension MusicLibrary {
    func syncDump(cats: Set<String>) -> JSONObj {
        var o: JSONObj = ["t": "sync", "cats": Array(cats.subtracting(["stats"]))]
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
        if changed { save() }
        return changed
    }
}

extension MusicLibrary {
    /// Add only missing items. Preserve local playlist edits and order; never apply a backup's deletions.
    func restore(_ backup: BackupLibrary) throws {
        guard canSaveLibrary else { throw CocoaError(.fileWriteNoPermission) }
        let now = Self.now()
        var state = Stored(liked: liked, likedAt: likedAt, playlists: playlists, tombs: tombs, statsOn: statsOn)
        var known = Set(liked.map(\.id))
        for song in backup.liked where known.insert(song.id).inserted {
            state.liked.append(song)
            let key = "like:" + song.id
            state.likedAt[song.id] = state.tombs[key] == nil ? (backup.likedAt[song.id] ?? now) : now
            state.tombs[key] = nil
        }

        var index: [String: Int] = [:]
        for (i, list) in playlists.enumerated() { index[list.id] = i }
        for var list in backup.playlists {
            let key = "playlist:" + list.id
            if let i = index[list.id] {
                var ids = Set(state.playlists[i].songs.map(\.id))
                let additions = list.songs.filter { ids.insert($0.id).inserted }
                if !additions.isEmpty {
                    let previous = Set(state.playlists[i].songs.map(\.id))
                    state.playlists[i].songs.append(contentsOf: additions)
                    state.playlists[i].updateDates(previous: previous, now: now)
                    state.playlists[i].modified = now
                }
            } else {
                if state.tombs[key] != nil { list.modified = now }
                index[list.id] = state.playlists.count
                state.playlists.append(list)
            }
            state.tombs[key] = nil
        }
        // A full disk or unavailable file must leave both the UI and existing file unchanged.
        try Storage.write(JSONEncoder().encode(state), to: musicFile)
        liked = state.liked; likedAt = state.likedAt; playlists = state.playlists; tombs = state.tombs
        version += 1
    }
}
