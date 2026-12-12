import SwiftUI

struct RootView: View {
    private enum Tab: Hashable { case home, search, library, settings }

    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @State private var showNowPlaying = false
    @State private var selection = Tab.home

    private var palette = PhonePalette()
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    var body: some View {
        TabView(selection: $selection) {
            tab { HomeView(openSearch: { selection = .search }, openLibrary: { selection = .library }) }
                .tabItem { Label(T("Головна"), systemImage: "house.fill") }
                .tag(Tab.home)
            tab { SearchView() }
                .tabItem { Label(T("Пошук"), systemImage: "magnifyingglass") }
                .tag(Tab.search)
            tab { LibraryView() }
                .tabItem { Label(T("Медіатека"), systemImage: "music.note.list") }
                .tag(Tab.library)
            tab { SettingsView() }
                .tabItem { Label(T("Налаштування"), systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .tint(phone ? palette.tint : nil)
        .preferredColorScheme(phone ? palette.mode : nil)
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView().tint(phone ? palette.tint : nil)
                .modifier(PlaybackFailureAlert(enabled: true))
        }
        .sheet(item: Binding(get: { showNowPlaying ? nil : music.addToPlaylist }, set: { music.addToPlaylist = $0 })) { pick in AddToPlaylistSheet(songs: pick.songs) }
        .alert(T("Завантаження"), isPresented: Binding(get: { downloads.lastError != nil }, set: { if !$0 { downloads.lastError = nil } })) {
            Button(T("Закрити"), role: .cancel) {}
        } message: { Text(downloads.lastError ?? "") }
        // Tapping the Live Activity (Dynamic Island or lock screen) opens the player.
        .onOpenURL { url in
            if url.scheme == PlayerActivityAttributes.openURL.scheme, url.host == "player", player.current != nil {
                showNowPlaying = true
            }
        }
        .modifier(PlaybackFailureAlert(enabled: !showNowPlaying))
    }

    private func tab<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack { content() }
            .safeAreaInset(edge: .bottom) {
                if player.current != nil {
                    MiniPlayer { showNowPlaying = true }
                }
            }
    }

}

private struct PlaybackFailureAlert: ViewModifier {
    @EnvironmentObject private var player: PlayerController
    let enabled: Bool

    func body(content: Content) -> some View {
        content
        .alert(T("Не вдалося відтворити"), isPresented: failureShown, presenting: player.failure) { _ in
            Button(T("Спробувати ще раз")) { player.resume() }
            Button(T("Пропустити")) { player.skipFailed() }
            Button(T("Закрити"), role: .cancel) {}
        } message: { failure in
            Text(verbatim: failure.track.displayTitle + "\n" + failure.message)
        }
    }

    private var failureShown: Binding<Bool> {
        Binding(get: { enabled && player.failure != nil }, set: { shown in if enabled && !shown { player.failure = nil } })
    }
}
