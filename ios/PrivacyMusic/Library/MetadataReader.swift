import AVFoundation

struct TrackMetadata {
    var playable = false
    var title: String?
    var artist: String?
    var album: String?
    var duration: Double?
    var artwork: Data?
}

/// Reads tags and the embedded cover with AVAsset (ID3, iTunes/MP4, and whatever AVFoundation maps to common keys).
enum MetadataReader {
    static func read(_ url: URL) async -> TrackMetadata {
        let asset = AVURLAsset(url: url)
        var meta = TrackMetadata()
        do {
            let (playable, duration, common) = try await asset.load(.isPlayable, .duration, .commonMetadata)
            meta.playable = playable
            let seconds = duration.seconds
            if seconds.isFinite && seconds > 0 { meta.duration = seconds }
            for item in common {
                guard let key = item.commonKey else { continue }
                if key == .commonKeyArtwork {
                    if meta.artwork == nil {
                        let data = try? await item.load(.dataValue)
                        meta.artwork = data ?? nil
                    }
                    continue
                }
                let loaded = try? await item.load(.stringValue)
                let text = clean(loaded ?? nil)
                if key == .commonKeyTitle { meta.title = meta.title ?? text }
                if key == .commonKeyArtist { meta.artist = meta.artist ?? text }
                if key == .commonKeyAlbumName { meta.album = meta.album ?? text }
            }
        } catch {
            meta.playable = false
        }
        return meta
    }

    private static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
