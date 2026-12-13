import Foundation

/// Where the app keeps things. Everything is inside the app's own container; nothing is uploaded.
/// Imported audio lives in Application Support/Music (the app's storage, never purged by the system), separate from
/// Caches. Audio is excluded from iCloud device backups: it can be large and the user still has the originals.
enum Storage {
    static let root: URL = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }()
    static let music = root.appendingPathComponent("Music", isDirectory: true)
    static let covers = root.appendingPathComponent("Covers", isDirectory: true)
    static let restored = root.appendingPathComponent("Restored", isDirectory: true)
    static let libraryFile = root.appendingPathComponent("library.json")
    static var playerStateFile: URL { PhoneProfile.currentDirectory.appendingPathComponent("player.json") }
    /// Liked songs and recent searches from YouTube Music (on this device only).
    static let likesFile = root.appendingPathComponent("likes.json")
    static let searchesFile = root.appendingPathComponent("searches.json")
    /// Likes with their times, own playlists, listening history / statistics, sync tombstones.
    static let musicFile = root.appendingPathComponent("music.json")
    /// Songs downloaded for listening offline (AAC files) and their list.
    static let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
    static let downloadsFile = root.appendingPathComponent("downloads.json")
    /// The pairing with the user's computer (this device's key and the computer's), see Link.swift.
    static let linkFile = root.appendingPathComponent("link.json")
    /// Song covers from YouTube Music; the system may clear them, they are fetched again when needed.
    static let imageCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Covers", isDirectory: true)
    static let playerJSCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Player", isDirectory: true)

    static func prepare() {
        let fm = FileManager.default
        for dir in [root, music, covers, restored, imageCache, playerJSCache, downloads] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var musicURL = music
        try? musicURL.setResourceValues(excluded)
        var downloadsURL = downloads
        try? downloadsURL.setResourceValues(excluded)
    }

    /// Only a missing file means first launch. Locked, unreadable or corrupt stores must survive.
    static func read<T: Decodable>(_ type: T.Type, from file: URL) throws -> T? {
        do { return try JSONDecoder().decode(type, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    /// Writes atomically with the strongest file protection that still allows background playback to save state.
    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
