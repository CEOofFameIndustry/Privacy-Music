import SwiftUI

struct RootView: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @State private var showNowPlaying = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var tabs: some View {
        TabView {
            tab { HomeView() }
                .tabItem { Label(T("Головна"), systemImage: "house.fill") }
            tab { SearchView() }
                .tabItem { Label(T("Пошук"), systemImage: "magnifyingglass") }
            tab { LibraryView() }
                .tabItem { Label(T("Медіатека"), systemImage: "music.note.list") }
            tab { SettingsView() }
                .tabItem { Label(T("Налаштування"), systemImage: "gearshape") }
        }
    }

    @ViewBuilder private var navigation: some View {
        if #available(iOS 26.1, *) {
            tabs
                .tabBarMinimizeBehavior(reduceMotion || typeSize.isAccessibilitySize ? .never : .onScrollDown)
                .tabViewBottomAccessory(isEnabled: player.current != nil) {
                    PlayerAccessory { showNowPlaying = true }
                }
        } else if #available(iOS 26.0, *) {
            tabs.tabViewBottomAccessory {
                if player.current != nil { PlayerAccessory { showNowPlaying = true } }
            }
        } else {
            tabs
        }
    }

    var body: some View {
        navigation
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
        .sheet(item: $music.addToPlaylist) { pick in AddToPlaylistSheet(songs: pick.songs) }
        .alert(T("Медіатека"), isPresented: Binding(get: { music.storageError != nil }, set: { if !$0 { music.storageError = nil } })) {
            Button(T("Закрити"), role: .cancel) {}
        } message: { Text(music.storageError ?? "") }
        .alert(T("Завантаження"), isPresented: Binding(get: { downloads.lastError != nil }, set: { if !$0 { downloads.lastError = nil } })) {
            Button(T("Закрити"), role: .cancel) {}
        } message: { Text(downloads.lastError ?? "") }
        // Tapping the Live Activity (Dynamic Island or lock screen) opens the player.
        .onOpenURL { url in
            if url.scheme == PlayerActivityAttributes.openURL.scheme, url.host == "player", player.current != nil {
                showNowPlaying = true
            }
        }
        .alert(T("Не вдалося відтворити"), isPresented: failureShown, presenting: player.failure) { shown in
            Button(T("Пропустити")) { if player.failure?.id == shown.id { player.skipFailed() } }
            Button(T("Закрити"), role: .cancel) {}
        } message: { failure in
            Text(verbatim: failure.track.displayTitle + "\n" + failure.message)
        }
    }

    @ViewBuilder private func tab<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if #available(iOS 26.0, *) {
            NavigationStack { content() }
        } else {
            NavigationStack { content() }
                .safeAreaInset(edge: .bottom) {
                    if player.current != nil {
                        MiniPlayer(open: { showNowPlaying = true })
                            .background(.bar)
                            .overlay(alignment: .top) { Divider() }
                    }
                }
        }
    }

    private var failureShown: Binding<Bool> {
        Binding(get: { player.failure != nil }, set: { shown in if !shown { player.failure = nil } })
    }
}
