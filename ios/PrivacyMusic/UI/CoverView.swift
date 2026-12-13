import SwiftUI
import UIKit

/// The embedded cover saved at import, or a placeholder.
struct CoverView: View {
    let track: Track?
    let size: CGFloat
    var palette = PhonePalette()
    @State private var picture: (String, UIImage)?
    @Environment(\.displayScale) private var scale
    @Environment(\.scenePhase) private var phase
    private var side: Int { CoverMemory.pixels(size, scale: scale) }
    private var imageID: String { (track?.thumbnail ?? track?.id ?? "") + "#square" + String(side) }

    var body: some View {
        Group {
            if let image = picture?.0 == imageID ? picture?.1 : CoverMemory.hit(imageID) {
                Image(uiImage: image).resizable().scaledToFill()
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
        .task(id: phase == .background ? nil : imageID) {
            let key = imageID
            guard phase != .background, let track, picture?.0 != key else { return }
            if let image = CoverMemory.hit(key) { picture = (key, image); return }
            var url = track.coverURL
            if url == nil, let thumbnail = track.thumbnail {
                url = await ImageCache.shared.load(thumbnail)
            }
            guard let url, let image = await CoverMemory.picture(key, local: url, side: side),
                  !Task.isCancelled else { return }
            picture = (key, image)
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

    static func pixels(_ size: CGFloat, scale: CGFloat) -> Int {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return 1 }
        // Bucket nearby widths to avoid another decode during layout changes.
        return min(1080, Int(min(1080, ceil(size * scale / 12) * 12)))
    }

    static func clear() { cache.removeAllObjects() }
    static func hit(_ key: String?) -> UIImage? {
        guard let key else { return nil }
        return cache.object(forKey: key as NSString)
    }

    static func picture(_ key: String, local file: URL, side: Int? = nil) async -> UIImage? {
        if let saved = hit(key) { return saved }
        return await decoder.read(key, file: file, side: side)
    }

    // Serialize short ImageIO jobs off the UI actor. A second caller waiting for
    // the same artwork reuses the first decode, including Control Center.
    private static let decoder = DecoderQueue()
    private actor DecoderQueue {
        func read(_ key: String, file: URL, side: Int?) -> UIImage? {
            guard !Task.isCancelled else { return nil }
            if let saved = CoverMemory.hit(key) { return saved }
            guard let image = CoverMemory.decode(file, side: side) else { return nil }
            let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
            CoverMemory.cache.setObject(image, forKey: key as NSString, cost: cost)
            return image
        }
    }

    // Some 4:3 video previews include a 16:9 frame between two baked-in
    // black bars. Require both bars and a visible frame before cropping.
    private static func letterboxed(_ image: CGImage) -> Bool {
        guard abs(image.width * 3 - image.height * 4) <= 4,
              let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
                                  bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else { return false }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        func bright(_ row: Int) -> Int {
            (2..<30).reduce(0) { $0 + (bytes[row * 32 + $1] > 20 ? 1 : 0) }
        }
        return [1, 2, 29, 30].allSatisfy { bright($0) <= 1 } && bright(5) >= 4 && bright(26) >= 4
    }

    static func square(_ image: CGImage) -> CGImage? {
        let side = letterboxed(image) ? image.width * 9 / 16 : min(image.width, image.height)
        let rect = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        return image.cropping(to: rect)
    }

    static func decode(_ file: URL, side: Int?) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        var maxEdge = 720
        if let side {
            let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let w = (info?[kCGImagePropertyPixelWidth] as? Int) ?? 1
            let h = (info?[kCGImagePropertyPixelHeight] as? Int) ?? 1
            let ratio = Double(max(w, h)) / Double(max(1, min(w, h)))
            maxEdge = Int(Double(side) * min(2, ratio))
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        guard side != nil else { return UIImage(cgImage: cg) }
        guard let cropped = square(cg) else { return nil }
        return UIImage(cgImage: cropped)
    }
}
