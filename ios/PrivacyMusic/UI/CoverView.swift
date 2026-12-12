import SwiftUI
import UIKit

/// The embedded cover saved at import, or a placeholder.
struct CoverView: View {
    let track: Track?
    let size: CGFloat
    var palette = PhonePalette()
    @State private var picture: (String, UIImage)?
    private var local: URL? { track?.isRemote == false ? track?.coverURL : nil }

    var body: some View {
        Group {
            if let url = local,
               let image = picture?.0 == url.path ? picture?.1 : CoverMemory.hit(url.path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let remote = track?.thumbnail {
                RemoteImage(url: remote)
            } else if UIDevice.current.userInterfaceIdiom == .phone {
                ZStack {
                    LinearGradient(colors: [palette.glow, palette.ink, palette.bright], startPoint: .topLeading, endPoint: .bottomTrailing)
                    RecordArt(seed: track?.id ?? "PM").padding(size * 0.075)
                }
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: track?.isBundled == true ? "waveform" : "music.note")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.12, style: .continuous))
        .accessibilityHidden(true)
        .task(id: local) {
            guard let local, let image = await CoverMemory.picture(local.path, local: local), !Task.isCancelled else { return }
            picture = (local.path, image)
        }
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600, m = total / 60 % 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

import ImageIO

/// NSCache evicts decoded thumbnails on memory pressure. Never decode full-size JPEGs in a row body.
enum CoverMemory {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 240
        return cache
    }()

    static func clear() { cache.removeAllObjects() }
    static func hit(_ key: String?) -> UIImage? {
        guard let key else { return nil }
        return cache.object(forKey: key as NSString)
    }

    static func picture(_ key: String, local: URL? = nil) async -> UIImage? {
        if let saved = hit(key) { return saved }
        let source: URL?
        if let local { source = local } else { source = await ImageCache.shared.load(key) }
        guard let file = source, !Task.isCancelled else { return nil }
        if let saved = hit(key) { return saved }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: local == nil ? 900 : 360]
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
        return image
    }
}
