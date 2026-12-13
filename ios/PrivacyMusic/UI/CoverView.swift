import SwiftUI
import UIKit

/// The embedded cover saved at import, or a placeholder.
struct CoverView: View {
    let track: Track?
    let size: CGFloat
    @Environment(\.displayScale) private var scale
    @State private var loaded: (key: String, image: UIImage)?
    private var key: String { "\(track?.id ?? "")|\(track?.thumbnail ?? "")|\(Int(size * scale))" }

    var body: some View {
        Group {
            if let loaded, loaded.key == key {
                Image(uiImage: loaded.image).resizable().scaledToFill()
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
        .task(id: key) {
            let requested = key
            let file: URL?
            if let remote = track?.thumbnail, track?.isRemote == true {
                file = await ImageCache.shared.load(remote)
            } else {
                file = track?.coverURL
            }
            guard let file, let image = await ImageCache.shared.image(file: file, pixels: Int(size * scale)),
                  !Task.isCancelled else { return }
            loaded = (requested, image)
        }
        .accessibilityHidden(true)
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600, m = total / 60 % 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}
