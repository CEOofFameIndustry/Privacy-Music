import SwiftUI

/// Privacy Music for iPhone and iPad: YouTube Music (home, search, albums, artists, playlists, streaming) as a guest,
/// plus music files from the device and the phone-backup import. No analytics, no Google SDKs, no accounts,
/// Devices nearby connects directly to a user-selected peer when enabled.
@main
struct PrivacyMusicApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerController
    #if DEBUG
    private static let testing = NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    #else
    private static let testing = false
    #endif
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @Environment(\.scenePhase) private var scenePhase

    init() {
        if Self.testing {
            let library = LibraryStore(loadFromDisk: false)
            let deps = PlayerController.Dependencies(resolve: { _ in throw CancellationError() },
                prefetch: { _ in }, downloadedFile: { _ in nil }, stateFile: nil, systemIntegration: false)
            _library = StateObject(wrappedValue: library)
            _player = StateObject(wrappedValue: PlayerController(library: library, dependencies: deps))
            return
        }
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
            if Self.testing {
                Color.clear
            } else {
                RootView()
                    .environmentObject(library)
                    .environmentObject(player)
                    .environmentObject(MusicLibrary.shared)
                    .environmentObject(Downloads.shared)
                    .environmentObject(Link.shared)
                    .id(language)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard !Self.testing else { return }
            if phase == .active {
                // Starts the Live Activity if playback began while the app was in the background.
                player.publishState()
            } else {
                Equalizer.shared.flush()
                player.saveState()
            }
        }
    }
}
