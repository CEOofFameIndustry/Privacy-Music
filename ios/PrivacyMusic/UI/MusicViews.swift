import SwiftUI
import UIKit

/// Where a tap on an item leads inside a tab's NavigationStack.
enum MusicRoute: Hashable {
    case album(String)
    case playlist(String)
    case artist(String)
    case performer(TasteArtist)
}

/// A cover from YouTube Music (cached on the device), or a placeholder while it loads.
struct RemoteImage: View {
    let url: String?
    var round = false
    var thumbnail = false
    @Environment(\.scenePhase) private var phase
    @AppStorage("phone.offline") private var offline = false
    private var imageKey: String? { url.map { thumbnail ? $0 + "#square150" : $0 } }
    @State private var picture: (String, UIImage)?

    var body: some View {
        Rectangle().fill(.quaternary)
            .overlay {
                if let image = picture?.0 == imageKey ? picture?.1 : CoverMemory.hit(imageKey) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [.indigo.opacity(0.4), .pink.opacity(0.28), .purple.opacity(0.2)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                }
            }
        .contentShape(Rectangle())
        .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)))
        .task(id: phase == .background ? nil : imageKey.map { $0 + (offline ? "#disk" : "") }) {
            guard phase != .background else { return }
            guard let url, let key = imageKey, picture?.0 != key else { return }
            if let image = CoverMemory.hit(key) { picture = (key, image); return }
            guard let file = await ImageCache.shared.load(url), !Task.isCancelled,
                  let image = await CoverMemory.picture(key, local: file, side: thumbnail ? 150 : nil),
                  !Task.isCancelled else { return }
            picture = (key, image)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - rows and cards

struct SongRow: View {
    @Environment(\.dynamicTypeSize) private var type
    let song: Song
    var index: Int?
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        HStack(spacing: 12) {
            if let index {
                Text("\(index + 1)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 26)
            } else {
                RemoteImage(url: YTParser.resize(song.thumbnail, 120), thumbnail: true).frame(width: 48, height: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).lineLimit(type.isAccessibilitySize ? nil : 2)
                    .foregroundStyle(player.current?.videoId == song.id ? Color.accentColor : Color.primary)
                Text([song.artistText, song.duration.map { formatTime(Double($0)) } ?? ""].filter { !$0.isEmpty }.joined(separator: " • "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? nil : 1)
            }
            Spacer(minLength: 0)
            if music.isLiked(song.id) { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
        .contextMenu { SongMenu(song: song) }
    }
}

/// Long-press menu of a song.
struct SongMenu: View {
    @ObservedObject private var taste = PhoneTaste.shared
    let song: Song
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        Button { player.playNext(song.track) } label: { Label(T("Відтворити наступним"), systemImage: "text.insert") }
        Button { player.enqueue(song.track) } label: { Label(T("Додати в чергу"), systemImage: "text.append") }
        Button { player.playRadio(song) } label: { Label(T("Радіо"), systemImage: "dot.radiowaves.left.and.right") }
        Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: { Label(T("Додати до плейлиста"), systemImage: "text.badge.plus") }
        Button { Downloads.shared.download([song]) } label: { Label(T("Завантажити"), systemImage: "arrow.down.circle") }
        Button {
            if UIDevice.current.userInterfaceIdiom == .phone, !music.isLiked(song.id), taste.isHidden(song.id) {
                taste.toggleHidden(song)
            }
            music.toggleLike(song)
        } label: {
            Label(music.isLiked(song.id) ? T("Прибрати лайк") : T("Подобається"), systemImage: music.isLiked(song.id) ? "heart.fill" : "heart")
        }
        if UIDevice.current.userInterfaceIdiom == .phone {
            Button {
                if !taste.isHidden(song.id), music.isLiked(song.id) { music.setLiked(song, false) }
                taste.toggleHidden(song)
            } label: {
                Label(taste.isHidden(song.id) ? T("Прибрати «Не цікавить»") : T("Не цікавить"),
                      systemImage: taste.isHidden(song.id) ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
            Button { taste.togglePin(song) } label: {
                Label(taste.isPinned(song.id) ? T("Відкріпити з головної") : T("Закріпити на головній"),
                      systemImage: taste.isPinned(song.id) ? "pin.slash" : "pin")
            }
        }
        ShareLink(item: URL(string: "https://music.youtube.com/watch?v=\(song.id)")!) { Label(T("Поділитися"), systemImage: "square.and.arrow.up") }
    }
}

struct ItemCard: View {
    let item: Item
    var width: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(url: YTParser.resize(item.thumbnail, 400), round: item.isArtist).frame(width: width, height: width)
            Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2)
            if !item.subtitle.isEmpty { Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(width: width, alignment: .leading).contentShape(Rectangle())
    }
}

/// An item that opens its page (album, playlist, artist) or plays (song).
struct ItemLink<Content: View>: View {
    let item: Item
    var queue: [Song] = []
    @ViewBuilder var content: () -> Content
    @EnvironmentObject private var player: PlayerController

    var body: some View {
        switch item {
        case .song(let s):
            Button {
                if let i = queue.firstIndex(where: { $0.id == s.id }), queue.count > 1 { player.playSongs(queue, startAt: i) } else { player.playRadio(s) }
            } label: { content() }
            .buttonStyle(.plain)
            .contextMenu { SongMenu(song: s) }
        case .album(let a): NavigationLink(value: MusicRoute.album(a.browseId)) { content() }.buttonStyle(.plain)
        case .playlist(let p): NavigationLink(value: MusicRoute.playlist(p.browseId)) { content() }.buttonStyle(.plain)
        case .artist(let a):
            let artist = TasteArtist(name: a.name, browseID: a.browseId, thumbnail: a.thumbnail)
            let route = UIDevice.current.userInterfaceIdiom == .phone
                ? MusicRoute.performer(artist) : MusicRoute.artist(a.browseId)
            NavigationLink(value: route) { content().contentShape(Rectangle()) }.buttonStyle(.plain)
        }
    }
}

struct ItemRow: View {
    let item: Item
    var body: some View {
        if let s = item.song {
            SongRow(song: s)
        } else {
            HStack(spacing: 12) {
                RemoteImage(url: YTParser.resize(item.thumbnail, 120), round: item.isArtist, thumbnail: true).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).lineLimit(1)
                    Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
    }
}

/// A shelf: a horizontal row of cards, or a list of rows (songs).
struct ShelfView: View {
    var palette = PhonePalette()
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    let shelf: Shelf

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = shelf.title { Text(title).font(.title3.bold()).padding(.horizontal) }
            if shelf.style == .carousel {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        let songs = phone ? shelf.items.compactMap(\.song) : []
                        ForEach(shelf.items) { item in
                            ItemLink(item: item, queue: songs) {
                                ItemCard(item: item, width: phone ? (palette.dense ? 132 : 166) : 150)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            } else {
                let songs = shelf.items.compactMap(\.song)
                VStack(spacing: 10) {
                    ForEach(shelf.items.prefix(shelf.isTopResult ? 6 : 12)) { item in
                        ItemLink(item: item, queue: songs) { ItemRow(item: item) }
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}

struct LoadError: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label(T("Не вдалося завантажити"), systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button(T("Спробувати ще раз"), action: retry).buttonStyle(.bordered)
        }
    }
}

extension View {
    /// Album, playlist and artist pages for items in this NavigationStack.
    func musicDestinations() -> some View {
        navigationDestination(for: MusicRoute.self) { route in
            switch route {
            case .album(let id), .playlist(let id), .artist(let id):
                BrowsePageView(browseId: id).id(route).phoneSurface().phoneBack()
            case .performer(let artist):
                BrowsePageView(browseId: artist.browseID ?? "", expectedArtist: artist)
                    .id(route).phoneSurface().phoneBack()
            }
        }
    }
}

// MARK: - Home

struct HomeView: View {
    @ObservedObject private var taste = PhoneTaste.shared
    @State private var refresh = 0
    @State private var shelves: [Shelf] = []
    @State private var error: String?
    @State private var loading = false
    let openSearch: () -> Void
    let openLibrary: () -> Void

    init(openSearch: @escaping () -> Void, openLibrary: @escaping () -> Void) {
        self.openSearch = openSearch
        self.openLibrary = openLibrary
    }

    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                phoneHome
            } else {
                tabletHome
            }
        }
        .navigationTitle(T("Головна"))
        .refreshable { refresh += 1; await load() }
        .task { if shelves.isEmpty { await load() } }
        .musicDestinations()
    }

    var palette = PhonePalette()

    private var phoneHome: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: palette.dense ? 20 : 28) {
                PhoneTasteHome(refresh: refresh, openSearch: openSearch, openLibrary: openLibrary)

                if !shelves.isEmpty || loading || error != nil {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(T("Добірки YouTube Music"))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal)
                        ForEach(visibleShelves) { ShelfView(shelf: $0) }
                        if loading && shelves.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        } else if let error {
                            LoadError(message: error) { Task { await load() } }
                        }
                    }
                }
            }
            .padding(.vertical)
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var visibleShelves: [Shelf] {
        let hidden = Set(taste.hidden.map(\.id))
        return shelves.compactMap { source in
            var shelf = source
            shelf.items.removeAll { item in item.song.map { hidden.contains($0.id) } ?? false }
            return shelf.items.isEmpty ? nil : shelf
        }
    }

    private var tabletHome: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                ForEach(shelves) { ShelfView(shelf: $0) }
            }
            .padding(.vertical)
        }
        .overlay {
            if shelves.isEmpty {
                if let error { LoadError(message: error) { Task { await load() } } }
                else if loading { ProgressView() }
            }
        }
    }

    private func load() async {
        loading = true; defer { loading = false }
        do {
            shelves = try await YTMusic.shared.home().shelves
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

struct HomeTrackShelf: View {
    let title: String
    let tracks: [Track]

    var body: some View {
        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                            HomeTrackButton(track: track, queue: tracks, index: index)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}

private struct HomeTrackButton: View {
    @EnvironmentObject private var player: PlayerController
    let track: Track
    let queue: [Track]
    let index: Int

    var body: some View {
        Button { player.play(queue, startAt: index) } label: {
            HomeTrackCard(track: track).equatable()
        }
        .buttonStyle(.plain)
    }
}

private struct HomeTrackCard: View, Equatable {
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 140
    let track: Track

    init(track: Track) { self.track = track }

    static func == (left: Self, right: Self) -> Bool { left.track == right.track }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(track: track, size: width)
                .shadow(color: .black.opacity(0.12), radius: 5, y: 3)
            Text(track.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text(track.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Search

struct SearchView: View {
    var palette = PhonePalette()
    @ScaledMetric(relativeTo: .headline) private var tileWidth: CGFloat = 140
    @State private var playlistRequest = false
    @State private var filter = Filter.all
    @State private var retry = 0
    @State private var completedRequest: Int?
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private enum Filter: CaseIterable {
        case all, songs, albums, artists, playlists
        var title: String {
            switch self {
            case .all: T("Усе")
            case .songs: T("Пісні")
            case .albums: T("Альбоми")
            case .artists: T("Виконавці")
            case .playlists: T("Плейлисти")
            }
        }
        func matches(_ item: Item) -> Bool {
            switch (self, item) {
            case (.all, _), (.songs, .song), (.artists, .artist), (.albums, .album), (.playlists, .playlist): true
            default: false
            }
        }
    }
    @EnvironmentObject private var music: MusicLibrary
    @State private var query = ""
    @State private var submitted = ""
    @State private var results: [Shelf] = []
    @State private var suggestions: [String] = []
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        Group {
            if submitted.isEmpty && phone {
                phoneSuggestions
            } else if submitted.isEmpty {
                List {
                    if !suggestions.isEmpty {
                        ForEach(suggestions, id: \.self) { s in
                            Button { submit(s) } label: { Label(s, systemImage: "magnifyingglass") }.foregroundStyle(.primary)
                        }
                    } else if !music.searches.isEmpty {
                        Section {
                            ForEach(music.searches, id: \.self) { s in
                                Button { submit(s) } label: { Label(s, systemImage: "clock.arrow.circlepath") }.foregroundStyle(.primary)
                            }
                        } header: {
                            HStack { Text(T("Нещодавні")); Spacer(); Button(T("Очистити")) { music.clearSearches() }.font(.caption) }
                        }
                    } else {
                        ContentUnavailableView(T("Пошук у YouTube Music"), systemImage: "magnifyingglass",
                                               description: Text(T("Пісні, альбоми, виконавці й плейлисти. Запити не прив'язані до акаунта.")))
                    }
                }
                .listStyle(.plain)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if phone && (!results.isEmpty || playlistRequest) { filterBar }
                        if phone && (filter == .all || filter == .playlists) {
                            ForEach(music.playlists.filter { $0.name.localizedCaseInsensitiveContains(submitted) }) { list in
                                localPlaylist(list).padding(.horizontal)
                            }
                        }
                        if playlistRequest && results.isEmpty {
                            if loading { ProgressView().frame(maxWidth: .infinity) }
                            else if let error { LoadError(message: error) { retry += 1 } }
                            else if !music.playlists.contains(where: { $0.name.localizedCaseInsensitiveContains(submitted) }) {
                                ContentUnavailableView.search(text: submitted)
                            }
                        }
                        if filter == .all {
                            ForEach(results) { ShelfView(shelf: $0) }
                        } else {
                            let items = filteredItems
                            let songs = items.compactMap(\.song)
                            ForEach(items) { item in
                                ItemLink(item: item, queue: songs) { ItemRow(item: item) }
                                    .padding(.horizontal)
                            }
                        }
                    }.padding(.vertical, 22)
                }
                .overlay {
                    if !playlistRequest && results.isEmpty && !(phone && music.playlists.contains { $0.name.localizedCaseInsensitiveContains(submitted) }) {
                        if loading { ProgressView() }
                        else if let error { LoadError(message: error) { retry += 1 } }
                        else { ContentUnavailableView.search(text: submitted) }
                    }
                }
            }
        }
        .navigationTitle(T("Пошук"))
        .navigationBarTitleDisplayMode(phone ? .inline : .large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: T("Що хочете послухати?"))
        .onSubmit(of: .search) { submit(query) }
        .onChange(of: query) { _, q in
            if q.isEmpty { submitted = ""; results = []; suggestions = [] }
            else if q != submitted { submitted = "" }
        }
        .task(id: query) {
            let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
            suggestions = []
            guard !input.isEmpty, submitted.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, submitted.isEmpty else { return }
            if let s = try? await YTMusic.shared.suggestions(input), !Task.isCancelled, submitted.isEmpty {
                suggestions = s
            }
        }
        .task(id: retry) {
            guard completedRequest != retry else { return }
            await run(submitted)
        }
        .musicDestinations()
    }

    private var filteredItems: [Item] {
        var ids = Set<String>()
        return results.flatMap(\.items).filter { filter.matches($0) && ids.insert($0.id).inserted }
    }

    private var filterBar: some View {
        let items = results.flatMap(\.items)
        let options = Filter.allCases.filter { option in
            option == .playlists || option == .all || (!playlistRequest && items.contains(where: option.matches))
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    Button {
                        if option == .playlists && !playlistRequest {
                            submit(submitted, playlists: true)
                        } else if option != .playlists && playlistRequest {
                            submit(submitted)
                        } else { filter = option }
                    } label: {
                        Text(option.title).font(.subheadline.bold())
                            .foregroundStyle(filter == option ? palette.base : Color.primary)
                            .padding(.horizontal, 15).frame(minHeight: 44)
                            .background(filter == option ? Color.primary : .clear,
                                        in: RoundedRectangle(cornerRadius: palette.dense ? 9 : 18))
                            .phoneGlass(radius: palette.dense ? 9 : 18)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }.padding(.horizontal)
        }
    }

    private func localPlaylist(_ list: UserPlaylist) -> some View {
        NavigationLink {
            UserPlaylistView(id: list.id).phoneSurface().phoneBack()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "music.note.list").frame(width: 44, height: 44).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading) {
                    Text(list.name).font(.headline)
                    Text(T("Медіатека")).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var phoneSuggestions: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: palette.dense ? 14 : 20) {
                if query.isEmpty {
                    if !music.searches.isEmpty {
                        HStack {
                            Text(T("Нещодавні")).font(.title3.bold())
                            Spacer()
                            Button(T("Очистити")) { music.clearSearches() }.font(.subheadline)
                        }
                        searchRows(Array(music.searches.prefix(6)), symbol: "clock.arrow.circlepath")
                    }
                    Text(T("Плейлисти") + " · " + T("Жанри й настрій")).font(.title3.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: min(tileWidth, 240)), spacing: 10)], spacing: 10) {
                        ForEach(PhoneGenre.names, id: \.self) { genre in
                            Button { submit(genre, playlists: true) } label: {
                                HStack {
                                    Text(genre).font(.headline).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(14).frame(minHeight: palette.dense ? 64 : 84)
                                .background {
                                    let accent = palette.mono ? Color.secondary : genreColor(genre)
                                    ZStack(alignment: .bottomTrailing) {
                                        LinearGradient(colors: [accent.opacity(0.14), accent.opacity(0.42)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                                        Image(systemName: "opticaldisc").font(.system(size: 70))
                                            .foregroundStyle(accent.opacity(0.36)).offset(x: 25, y: 28)
                                    }.clipShape(RoundedRectangle(cornerRadius: palette.dense ? 12 : 18))
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    Text(T("Пісні, альбоми, виконавці й плейлисти. Запити не прив'язані до акаунта."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button { submit(query, playlists: true) } label: {
                        Label(T("Плейлисти") + " · " + query, systemImage: "music.note.list")
                            .font(.headline).frame(minHeight: 44)
                    }
                    ForEach(music.playlists.filter { $0.name.localizedCaseInsensitiveContains(query) }.prefix(3)) { list in
                        localPlaylist(list)
                    }
                    searchRows([query] + suggestions.filter { $0 != query }, symbol: "magnifyingglass")
                }
            }.padding()
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func genreColor(_ genre: String) -> Color {
        let hue = genre.utf8.reduce(0) { ($0 + Int($1)) % 37 }
        return Color(hue: Double(hue) / 37, saturation: 0.69, brightness: 0.85)
    }

    private func searchRows(_ rows: [String], symbol: String) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { row in
                Button { submit(row) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: symbol).foregroundStyle(.secondary)
                        Text(row).lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 46).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).phoneGlass(radius: 16)
    }

    private func submit(_ q: String, playlists: Bool = false) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        query = q; submitted = q; suggestions = []
        music.addSearch(q)
        playlistRequest = playlists
        filter = playlists ? .playlists : .all
        results = []
        loading = true
        retry += 1
    }

    @MainActor private func run(_ q: String) async {
        guard !q.isEmpty else { return }
        results = []; error = nil; loading = true
        do {
            let request = playlistRequest ? PhoneGenre.playlistQuery(q) : q
            let shelves = try await YTMusic.shared.search(request)
            guard !Task.isCancelled, submitted == q else { return }
            results = shelves
            if playlistRequest {
                filter = .playlists
                if filteredItems.isEmpty {
                    results = []
                }
            }
            if phone && !playlistRequest { PlayerController.shared?.preheat(shelves.flatMap(\.items).compactMap(\.song)) }
        } catch {
            guard !Task.isCancelled, submitted == q else { return }
            self.error = error.localizedDescription
        }
        completedRequest = retry
        loading = false
    }
}

// MARK: - Album / playlist / artist

struct BrowsePageView: View {
    @ObservedObject private var taste = PhoneTaste.shared
    @State private var expanded = false
    let browseId: String
    var expectedArtist: TasteArtist? = nil
    @EnvironmentObject private var music: MusicLibrary
    @State private var channel: String?
    @State private var localRank: Int?
    @EnvironmentObject private var player: PlayerController
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var page: Page?
    @State private var error: String?
    @State private var starting = false

    var body: some View {
        ScrollView {
            if let page {
                if UIDevice.current.userInterfaceIdiom == .phone, let header = page.header, header.kind == .artist {
                    VStack(alignment: .leading, spacing: 26) {
                        artistHeader(header, songs: page.songs.filter { !$0.isVideo })
                        ForEach(artistShelves(page.shelves)) { ShelfView(shelf: $0) }
                    }
                    .padding(.vertical, 16)
                } else {
                    VStack(alignment: .leading, spacing: 24) {
                        if let h = page.header { header(h, songs: page.songs) }
                        ForEach(page.shelves) { shelf in
                            if shelf.style == .list && page.header?.kind != .artist {
                                trackList(shelf.items.compactMap(\.song), numbered: page.header?.kind == .album)
                            } else {
                                ShelfView(shelf: shelf)
                            }
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
        }
        .overlay {
            if page == nil {
                if let error { LoadError(message: error) { Task { await load() } } } else { ProgressView() }
            }
        }
        .navigationTitle(UIDevice.current.userInterfaceIdiom == .phone ? "" : (page?.header?.title ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .task { if page == nil { await load() } }
    }

    @MainActor private func load() async {
        do {
            error = nil
            let result: Page
            if let expectedArtist {
                let (matched, confirmed) = try await expectedArtist.confirmedPage()
                guard !Task.isCancelled else { return }
                channel = matched.browseID
                result = confirmed
            } else {
                result = try await YTMusic.shared.browse(browseId)
            }
            if let header = result.header, header.kind == .artist, !Task.isCancelled {
                let ranking = StatsView.calc(plays: music.plays, songs: music.songs, days: 28).artists
                localRank = ranking.firstIndex { $0.0.localizedCaseInsensitiveCompare(header.title) == .orderedSame }
                    .map { $0 + 1 }
            }
            guard !Task.isCancelled else { return }
            page = result
            error = nil
            if UIDevice.current.userInterfaceIdiom == .phone {
                PlayerController.shared?.preheat(result.shelves.flatMap(\.items).compactMap(\.song))
            }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func artistHeader(_ header: PageHeader, songs: [Song]) -> some View {
        let artist = TasteArtist(name: header.title, browseID: channel ?? browseId,
                                 thumbnail: header.thumbnail ?? expectedArtist?.thumbnail)
        let selected = taste.artists.contains { $0.matches(artist) }
        let metadata = [header.secondSubtitle, header.subtitle].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Spacer(minLength: 130)
                if let localRank {
                    Label(T("Ваш топ") + "  №\(localRank) · " + T("4 тижні"), systemImage: "chart.bar.fill")
                        .font(.subheadline.bold())
                }
                Text(header.title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if !metadata.isEmpty {
                    Text(metadata.joined(separator: " · ")).font(.subheadline)
                }
            }
            .foregroundStyle(.white)
            .padding(20).frame(maxWidth: .infinity, minHeight: 252, alignment: .bottomLeading)
            .background {
                RemoteImage(url: YTParser.resize(artist.thumbnail, 900))
                    .background(Color.indigo)
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.38), .black.opacity(0.95)],
                                       startPoint: .top, endPoint: .bottom)
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

            HStack(spacing: 10) {
                Button {
                    if selected { taste.setArtists(taste.artists.filter { !$0.matches(artist) }) }
                    else { taste.setArtists(taste.artists + [artist]) }
                } label: {
                    Label(selected ? T("Ви підписані") : T("Підписатися"), systemImage: selected ? "checkmark" : "plus")
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }
                .accessibilityLabel(selected ? T("Відписатися") : T("Підписатися"))
                .accessibilityAddTraits(selected ? .isSelected : [])
                Spacer(minLength: 0)
                Group {
                    Button { play(header, songs: songs, shuffled: true) } label: {
                        Image(systemName: "shuffle").font(.headline).frame(width: 44, height: 44)
                    }.accessibilityLabel(T("Перемішати"))
                    Button { play(header, songs: songs, shuffled: false) } label: {
                        Group {
                            if starting { ProgressView() }
                            else { Image(systemName: "play.fill").font(.title3) }
                        }.frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.circle)
                    .accessibilityLabel(T("Відтворити"))
                }
                .disabled(starting || (songs.isEmpty && header.playlistId == nil && header.radioPlaylistId == nil))
            }
            if let description = header.description, !description.isEmpty {
                DisclosureGroup(T("Про виконавця"), isExpanded: $expanded) {
                    Text(description).font(.body).foregroundStyle(.secondary).padding(.vertical, 8)
                }
            }
        }.padding(.horizontal)
    }

    private enum ArtistShelfKind: CaseIterable {
        case songs, albums, playlists, other, artists

        init(items: [Item]) {
            if items.isEmpty {
                self = .other
            } else if items.allSatisfy({ $0.song != nil }) {
                self = .songs
            } else if items.allSatisfy({ if case .album = $0 { return true }; return false }) {
                self = .albums
            } else if items.allSatisfy({ if case .playlist = $0 { return true }; return false }) {
                self = .playlists
            } else if items.allSatisfy(\.isArtist) {
                self = .artists
            } else {
                self = .other
            }
        }

        var title: String? {
            switch self {
            case .songs: T("Пісні")
            case .albums: T("Альбоми")
            case .playlists: T("Плейлисти")
            case .artists: T("Подібні виконавці")
            case .other: nil
            }
        }
    }

    private func artistShelves(_ shelves: [Shelf]) -> [Shelf] {
        var result: [Shelf] = []
        for kind in ArtistShelfKind.allCases {
            for var shelf in shelves where ArtistShelfKind(items: shelf.items) == kind {
                if shelf.title == nil { shelf.title = kind.title }
                result.append(shelf)
            }
        }
        return result
    }

    @ViewBuilder private func header(_ h: PageHeader, songs: [Song]) -> some View {
        VStack(spacing: 12) {
            RemoteImage(url: YTParser.resize(h.thumbnail, 800), round: h.kind == .artist)
                .frame(width: h.kind == .artist ? 200 : 240, height: h.kind == .artist ? 200 : 240)
                .shadow(radius: 10, y: 4)
            Text(h.title).font(.title2.bold()).multilineTextAlignment(.center)
            if !h.subtitle.isEmpty { Text(h.subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            if !h.secondSubtitle.isEmpty { Text(h.secondSubtitle).font(.caption).foregroundStyle(.secondary) }
            let actions = dynamicType >= .xLarge
                ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            actions {
                Button { play(h, songs: songs, shuffled: false) } label: { Label(T("Відтворити"), systemImage: "play.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                Button { play(h, songs: songs, shuffled: true) } label: { Label(T("Перемішати"), systemImage: "shuffle").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
            .disabled(starting || (songs.isEmpty && h.playlistId == nil && h.radioPlaylistId == nil))
            .padding(.horizontal)
            if let description = h.description, !description.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(description).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(expanded || dynamicType.isAccessibilitySize ? nil : 4)
                        .fixedSize(horizontal: false, vertical: true)
                    if !dynamicType.isAccessibilitySize {
                        Button(expanded ? T("Згорнути") : T("Більше")) { expanded.toggle() }
                            .font(.subheadline.bold()).frame(minHeight: 44)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top)
    }

    private func trackList(_ songs: [Song], numbered: Bool) -> some View {
        VStack(spacing: 10) {
            ForEach(Array(songs.enumerated()), id: \.offset) { i, s in
                Button { player.playSongs(songs, startAt: i) } label: { SongRow(song: s, index: numbered ? i : nil) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }

    /// Plays the whole album / playlist (all of it, not only what the page shows), or the artist's radio.
    private func play(_ h: PageHeader, songs: [Song], shuffled: Bool) {
        let pid = h.kind == .artist ? (h.playlistId ?? (songs.isEmpty ? h.radioPlaylistId : nil)) : h.playlistId
        guard let pid else { player.playSongs(songs, startAt: 0, shuffled: shuffled); return }
        starting = true
        Task {
            let all = (try? await YTMusic.shared.playlistSongs(pid)) ?? []
            starting = false
            let playable = all.filter { !$0.isVideo || h.kind != .artist }
            player.playSongs(playable.isEmpty ? songs : playable, startAt: 0, shuffled: shuffled)
        }
    }
}

// MARK: - Liked songs (in the Library tab)

struct LikedSongsView: View {
    var body: some View { UserPlaylistView(id: nil) }
}
