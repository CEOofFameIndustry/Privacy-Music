import SwiftUI
import WebKit

/// A separate, visible YouTube player. Never pass login cookies back to the guest client.
struct YouTubePlayback: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: PlayerController
    @Environment(\.scenePhase) private var phase
    @AppStorage("phone.offline") private var offline = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if !offline, let id = track.videoId, PlaylistShare.isID(id) {
                    VStack(alignment: .leading, spacing: 16) {
                        if phase == .active {
                            OfficialPlayer(id: id).frame(height: 244)
                        }
                        Text(track.title).font(.title2.bold())
                        Text(track.displayArtist).foregroundStyle(.secondary)
                        Text("Відео відтворюється у відкритому вікні YouTube. Якщо потрібен вхід або підтвердження віку, відкрийте оригінал.")
                            .font(.subheadline)
                        if let url = URL(string: "https://www.youtube.com/watch?v=" + id) {
                            SwiftUI.Link(destination: url) { Label("Відкрити в YouTube", systemImage: "arrow.up.right.square") }
                        }
                    }.padding()
                }
            }
            .navigationTitle("YouTube").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(T("Закрити")) { dismiss() } }
        }
        .onChange(of: player.isPlaying) { _, active in if active { dismiss() } }
        .onChange(of: offline) { _, enabled in if enabled { dismiss() } }
    }
}

private struct OfficialPlayer: UIViewRepresentable {
    let id: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        let web = WKWebView(frame: .zero, configuration: config)
        web.scrollView.isScrollEnabled = false
        guard !PhonePolicy.offline, PlaylistShare.isID(id),
              let app = Bundle.main.bundleIdentifier, let base = URL(string: "https://" + app + "/") else { return web }
        web.loadHTMLString("""
            <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>html,body,#player{margin:0;width:100%;height:100%;background:black}</style>
            <div id="player"></div>
            <script>
            function onYouTubeIframeAPIReady() {
              new YT.Player('player', {videoId:'\(id)', width:'100%', height:'100%',
                host:'https://www.youtube-nocookie.com',
                playerVars:{playsinline:1, origin:'https://\(app)'}});
            }
            </script><script src="https://www.youtube.com/iframe_api"></script>
            """, baseURL: base)
        return web
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: ()) {
        view.pauseAllMediaPlayback(completionHandler: nil)
        view.stopLoading()
    }
}
