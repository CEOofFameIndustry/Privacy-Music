import SwiftUI

/// Privacy Music for iPhone and iPad: YouTube Music (home, search, albums, artists, playlists, streaming) as a guest,
/// plus music files from the device and the phone-backup import. No analytics, no Google SDKs, no accounts,
/// no local-network access; network requests only to YouTube's own hosts (Music/Net.swift).
@main
struct PrivacyMusicApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerController
    @StateObject private var profiles = ProfileStore.shared
    @StateObject private var downloads = Downloads.shared
    @StateObject private var link = Link.shared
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
            if hostingTests {
                Color.clear
            } else {
                appContent
            }
        }
    }

    private var hostingTests: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        return false
        #endif
    }

    private var appContent: some View {
            RootView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(profiles.library)
                .environmentObject(downloads)
                .environmentObject(link)
                // T() reads the language directly, so rebuilding the tree on change re-translates every screen.
                .id(language + profiles.active)
        .onChange(of: scenePhase) { _, phase in
            if UIDevice.current.userInterfaceIdiom == .phone {
                PhoneResources.shared.update(background: phase == .background)
            }
            if phase == .active {
                // Starts the Live Activity if playback began while the app was in the background.
                player.publishState()
            } else {
                player.saveState()
                Equalizer.shared.flush()
            }
        }
    }
}
