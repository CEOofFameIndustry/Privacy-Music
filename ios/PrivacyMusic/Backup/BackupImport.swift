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
    /// The phone's interface language, applied when the user leaves the import screen.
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

/// Import of a phone backup (tester's report item 34). Stage 1 keeps the decrypted library on the device so later
/// stages (YouTube Music catalogue, sync) can use it. Audio files are never inside a backup.
enum BackupImport {
    static let restoredFile = Storage.restored.appendingPathComponent("backup.json")

    static func run(file: Data, key: Data) throws -> RestoreSummary {
        let (json, payload) = try Backup.open(file, key: key)
        let summary = RestoreSummary(payload: payload)
        do {
            try Storage.write(json, to: restoredFile)
        } catch {
            throw BackupError.badPayload
        }
        // Remember the key that worked, like the phone does, so the next import needs no typing.
        KeyStore.save(key)
        return summary
    }
}
