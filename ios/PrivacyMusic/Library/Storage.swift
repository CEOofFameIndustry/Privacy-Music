import Foundation

/// Where the app keeps things. Everything is inside the app's own container; nothing is uploaded.
/// Imported audio lives in Application Support/Music (the app's storage, never purged by the system), separate from
/// Caches. Audio is excluded from iCloud device backups: it can be large and the user still has the originals.
enum Storage {
    static let root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    static let music = root.appendingPathComponent("Music", isDirectory: true)
    static let covers = root.appendingPathComponent("Covers", isDirectory: true)
    static let restored = root.appendingPathComponent("Restored", isDirectory: true)
    static let libraryFile = root.appendingPathComponent("library.json")
    static let playerStateFile = root.appendingPathComponent("player.json")

    static func prepare() {
        let fm = FileManager.default
        for dir in [root, music, covers, restored] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var musicURL = music
        try? musicURL.setResourceValues(excluded)
    }

    /// Writes atomically with the strongest file protection that still allows background playback to save state.
    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
