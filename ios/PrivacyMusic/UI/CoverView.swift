import SwiftUI
import UIKit

/// The embedded cover saved at import, or a placeholder.
struct CoverView: View {
    let track: Track?
    let size: CGFloat
    private var palette = PhonePalette()

    var body: some View {
        Group {
            if let url = track?.coverURL, let image = UIImage(contentsOfFile: url.path) {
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
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600, m = total / 60 % 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}
