import SwiftUI

/// Privacy Music for iPhone and iPad, stage 1: local files, a test track, playback, and phone-backup import.
/// Nothing is sent anywhere: no analytics, no Google SDKs, no network requests, no local-network access.
@main
struct PrivacyMusicApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerController
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Storage.prepare()
        let library = LibraryStore()
        // Created right away (not lazily by StateObject): a Live Activity button can launch the app in the
        // background, and its intent needs the controller before any window exists.
        let player = PlayerController(library: library)
        _library = StateObject(wrappedValue: library)
        _player = StateObject(wrappedValue: player)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(player)
                // T() reads the language directly, so rebuilding the tree on change re-translates every screen.
                .id(language)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // Starts the Live Activity if playback began while the app was in the background.
                player.publishState()
            } else {
                player.saveState()
            }
        }
    }
}
