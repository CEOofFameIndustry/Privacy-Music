import SwiftUI

struct RootView: View {
    private enum Tab: Hashable { case home, search, library, settings }
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage("phone.tasteComplete") private var complete = false
    @State private var showNowPlaying = false
    @State private var selection = Tab.home
    @Namespace private var dock
    var palette = PhonePalette()
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var type: DynamicTypeSize {
        if !phone || size.isAccessibilitySize || palette.scale == 0 { return size }
        return palette.scale > 0 ? max(size, .xLarge) : .medium
    }

    var body: some View {
        VStack(spacing: 0) {
            tabs.frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            if player.current != nil {
                MiniPlayer { showNowPlaying = true }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if phone { bottomBar }
        }
        .background { if phone { PhoneBackdrop() } }
        .environment(\.dynamicTypeSize, type)
        .modifier(PhonePower())
        .tint(phone ? palette.tint : nil)
        .preferredColorScheme(phone ? palette.mode : nil)
        .fullScreenCover(isPresented: Binding(get: { phone && !complete }, set: { _ in })) {
            PhoneTastePicker().interactiveDismissDisabled()
        }
        .task {
            if phone && PhonePolicy.canPrepare { await StreamResolver.shared.warmup() }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView().tint(phone ? palette.tint : nil).modifier(PhonePower())
                .modifier(PlaybackFailureAlert(enabled: true))
        }
        .sheet(item: Binding(get: { showNowPlaying ? nil : music.addToPlaylist }, set: { music.addToPlaylist = $0 })) { pick in AddToPlaylistSheet(songs: pick.songs) }
        .alert(T("Завантаження"), isPresented: Binding(get: { downloads.lastError != nil }, set: { if !$0 { downloads.lastError = nil } })) {
            Button(T("Закрити"), role: .cancel) {}
        } message: { Text(downloads.lastError ?? "") }
        .onOpenURL { url in
            if url.scheme == PlayerActivityAttributes.openURL.scheme, url.host == "player", player.current != nil {
                showNowPlaying = true
            }
        }
        .modifier(PlaybackFailureAlert(enabled: !showNowPlaying))
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            tab {
                HomeView(openSearch: { selection = .search }, openLibrary: { selection = .library })
                    .toolbar {
                        if phone {
                            ToolbarItem(placement: .topBarTrailing) {
                                NavigationLink { SettingsView().phoneBack() } label: {
                                    Image(systemName: "gearshape").accessibilityLabel(T("Налаштування"))
                                }
                            }
                        }
                    }
            }
            .tabItem { Label(T("Головна"), systemImage: "house.fill") }.tag(Tab.home)
            tab { LibraryView() }
                .tabItem { Label(T("Медіатека"), systemImage: "music.note.list") }.tag(Tab.library)
            tab { SearchView() }
                .tabItem { Label(T("Пошук"), systemImage: "magnifyingglass") }.tag(Tab.search)
            if !phone {
                tab { SettingsView() }
                    .tabItem { Label(T("Налаштування"), systemImage: "gearshape") }.tag(Tab.settings)
            }
        }
    }

    private func tab<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content().phoneSurface()
        }
        .toolbar(phone ? .hidden : .automatic, for: .tabBar)
    }

    private var bottomBar: some View {
        HStack(spacing: 2) {
            control(.home, T("Головна"), "house")
            control(.library, T("Медіатека"), "books.vertical")
            control(.search, T("Пошук"), "magnifyingglass")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(5).phoneGlass(radius: palette.dense ? 14 : 34)
        .padding(.horizontal, palette.dense ? 0 : 10).padding(.bottom, palette.dense ? 0 : 4)
    }

    private func control(_ tab: Tab, _ title: String, _ icon: String) -> some View {
        let active = selection == tab
        return Button {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) { selection = tab }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: active && tab != .search ? icon + ".fill" : icon)
                    .font(.system(size: 20, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(active ? palette.tint : Color.primary.opacity(0.8))
            .background {
                if active {
                    Capsule().fill(palette.tint.opacity(0.14)).matchedGeometryEffect(id: "tab", in: dock)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Both gestures commit a single dismissal, independent of the speed of the finger.
private struct PhoneBack: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.layoutDirection) private var direction
    private func back() { withAnimation(reduced ? nil : .smooth(duration: 0.2)) { dismiss() } }

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            content.navigationBarBackButtonHidden(true)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: back) { Image(systemName: "chevron.backward").font(.headline) }
                            .accessibilityLabel(T("Назад"))
                    }
                }
                .overlay(alignment: .leading) {
                    Color.clear.frame(width: 18).contentShape(Rectangle()).accessibilityHidden(true)
                        .gesture(DragGesture(minimumDistance: 16).onEnded { event in
                            let x = event.translation.width * (direction == .rightToLeft ? -1 : 1)
                            if x > 44 && x > abs(event.translation.height) { back() }
                        })
                }
        } else { content }
    }
}

extension View { func phoneBack() -> some View { modifier(PhoneBack()) } }

private struct PlaybackFailureAlert: ViewModifier {
    @EnvironmentObject private var player: PlayerController
    let enabled: Bool
    @State private var embedded: Track?
    @State private var alternative: Track?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
        .alert(T("Не вдалося відтворити"), isPresented: failureShown, presenting: player.failure) { failure in
            if !PhonePolicy.offline, let id = failure.track.videoId, PlaylistShare.isID(id), let url = URL(string: "https://www.youtube.com/watch?v=" + id) {
                Button("Плеєр YouTube тут") { embedded = failure.track }
                Button(T("Інша версія")) { alternative = failure.track }
                Button("YouTube") { openURL(url) }
            }
            if !failure.needsLogin { Button(T("Спробувати ще раз")) { player.resume() } }
            Button(T("Пропустити")) { player.skipFailed() }
            Button(T("Закрити"), role: .cancel) {}
        } message: { failure in
            Text(verbatim: failure.track.displayTitle + "\n" + (failure.needsLogin ?
                (StreamResolver.ageCheck(failure.message) ? "YouTube просить підтвердити вік. Відкрийте пісню в YouTube." :
                 "YouTube просить увійти. Спробуйте вбудований плеєр або відкрийте оригінал.") : failure.message))
        }
        .sheet(item: $embedded) { track in YouTubePlayback(track: track) }
        .sheet(item: Binding(get: { enabled ? player.officialTrack : nil }, set: { if enabled { player.officialTrack = $0 } })) { track in
            YouTubePlayback(track: track)
        }
        .sheet(item: $alternative) { track in AlternativeView(track: track) }
    }

    private var failureShown: Binding<Bool> {
        Binding(get: { enabled && player.failure != nil }, set: { shown in if enabled && !shown { player.failure = nil } })
    }
}

private struct AlternativeView: View {
    let track: Track
    @EnvironmentObject private var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List(songs) { song in
                Button {
                    player.playAlternative(song, for: track)
                    dismiss()
                } label: { SongRow(song: song) }.buttonStyle(.plain)
            }
            .phoneSurface()
            .overlay {
                if loading { ProgressView() }
                else if songs.isEmpty { ContentUnavailableView(error ?? T("Нічого не вдалося знайти"), systemImage: "magnifyingglass") }
            }
            .navigationTitle(T("Інша версія")).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(T("Закрити")) { dismiss() } }
            .task {
                defer { loading = false }
                do {
                    let shelves = try await YTMusic.shared.search([track.artist, track.title].compactMap { $0 }.joined(separator: " "))
                    var seen = Set<String>()
                    songs = shelves.flatMap(\.items).compactMap(\.song).filter {
                        !$0.isVideo && $0.id != track.videoId && seen.insert($0.id).inserted
                    }
                    player.preheat(songs)
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}
