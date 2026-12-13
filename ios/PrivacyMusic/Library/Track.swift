import Foundation

/// One audio file in the library. `fileName` is relative to `Storage.music` (or a bundle resource for the test track).
struct Track: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var artist: String?
    var album: String?
    var duration: Double?
    var fileName: String
    var hasCover: Bool
    var addedAt: Date
    /// Set for songs that play from YouTube Music (stage 2); nil for files on the device.
    var videoId: String? = nil
    var thumbnail: String? = nil
    var artistID: String? = nil
    var albumID: String? = nil

    static let testToneID = "bundled:test-tone"

    /// A few seconds of a generated chord shipped inside the app, so playback can be checked offline on first run.
    static let testTone = Track(id: testToneID, title: "Test tone", artist: "Privacy Music", album: nil, duration: 4,
                                fileName: "TestTone.wav", hasCover: false, addedAt: Date(timeIntervalSince1970: 0))

    var isBundled: Bool { id.hasPrefix("bundled:") }
    var isRemote: Bool { videoId != nil }

    var displayTitle: String { id == Track.testToneID ? T("Тестовий трек") : title }
    var displayArtist: String { artist?.isEmpty == false ? artist! : T("Невідомий виконавець") }

    var fileURL: URL? {
        if isRemote { return nil }
        if isBundled {
            let name = (fileName as NSString).deletingPathExtension
            let ext = (fileName as NSString).pathExtension
            return Bundle.main.url(forResource: name, withExtension: ext)
        }
        guard !fileName.isEmpty, !fileName.contains("/"), fileName != ".", fileName != ".." else { return nil }
        return Storage.music.appendingPathComponent(fileName)
    }

    /// A local picture: the cover saved at import, or a YouTube Music cover once it is in the cache.
    var coverURL: URL? {
        if isRemote { return ImageCache.cached(thumbnail) }
        return hasCover && !id.contains("/") ? Storage.covers.appendingPathComponent("\(id).jpg") : nil
    }
}
