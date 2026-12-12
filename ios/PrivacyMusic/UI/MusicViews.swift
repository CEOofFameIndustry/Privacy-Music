import SwiftUI
import UIKit

/// Where a tap on an item leads inside a tab's NavigationStack.
enum MusicRoute: Hashable {
    case album(String)
    case playlist(String)
    case artist(String)
}

/// A cover from YouTube Music (cached on the device), or a placeholder while it loads.
struct RemoteImage: View {
    let url: String?
    var round = false
    @State private var image: UIImage?

    var body: some View {
        Rectangle().fill(.quaternary)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [.indigo.opacity(0.4), .pink.opacity(0.28), .purple.opacity(0.2)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                }
            }
        .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)))
        .task(id: url) {
            image = nil
            guard let url else { return }
            if let file = await ImageCache.shared.load(url), !Task.isCancelled, let img = UIImage(contentsOfFile: file.path) { image = img }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - rows and cards

struct SongRow: View {
    let song: Song
    var index: Int?
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        HStack(spacing: 12) {
            if let index {
                Text("\(index + 1)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 26)
            } else {
                RemoteImage(url: YTParser.resize(song.thumbnail, 120)).frame(width: 48, height: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).lineLimit(1)
                    .foregroundStyle(player.current?.videoId == song.id ? Color.accentColor : Color.primary)
                Text([song.artistText, song.duration.map { formatTime(Double($0)) } ?? ""].filter { !$0.isEmpty }.joined(separator: " • "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if music.isLiked(song.id) { Image(systemName: "hand.thumbsup.fill").font(.caption).foregroundStyle(.secondary) }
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
            Label(music.isLiked(song.id) ? T("Прибрати лайк") : T("Подобається"), systemImage: music.isLiked(song.id) ? "hand.thumbsup.fill" : "hand.thumbsup")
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
        .frame(width: width, alignment: .leading)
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
        case .artist(let a): NavigationLink(value: MusicRoute.artist(a.browseId)) { content() }.buttonStyle(.plain)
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
                RemoteImage(url: YTParser.resize(item.thumbnail, 120), round: item.isArtist).frame(width: 48, height: 48)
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
            case .album(let id), .playlist(let id), .artist(let id): BrowsePageView(browseId: id).phoneSurface().phoneBack()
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
        .navigationBarTitleDisplayMode(palette.dense ? .inline : .large)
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
                        if phone && !results.isEmpty { filterBar }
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
                    }.padding(.vertical)
                }
                .overlay {
                    if results.isEmpty {
                        if loading { ProgressView() }
                        else if let error { LoadError(message: error) { retry += 1 } }
                        else { ContentUnavailableView.search(text: submitted) }
                    }
                }
            }
        }
        .navigationTitle(T("Пошук"))
        .navigationBarTitleDisplayMode(phone && palette.dense ? .inline : .large)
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
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases.filter { items.contains(where: $0.matches) }, id: \.self) { option in
                    Button { filter = option } label: {
                        Text(option.title).font(.subheadline.bold())
                            .foregroundStyle(filter == option ? palette.base : Color.primary)
                            .padding(.horizontal, 15).frame(minHeight: 36)
                            .background(filter == option ? Color.primary : .clear,
                                        in: RoundedRectangle(cornerRadius: palette.dense ? 9 : 18))
                            .phoneGlass(radius: palette.dense ? 9 : 18)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }.padding(.horizontal)
        }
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
                    Text(T("Жанри й настрій")).font(.title3.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 10)], spacing: 10) {
                        ForEach(["Pop", "Rock", "Hip-Hop", "R&B", "Indie", "K-Pop", "Jazz", "Lo-Fi", "Dance", "Metal"], id: \.self) { genre in
                            Button { submit(genre) } label: {
                                HStack {
                                    Capsule().fill(genreColor(genre)).frame(width: 5, height: 30)
                                    Text(genre).font(.headline)
                                    Spacer()
                                }.padding(.horizontal, 12).frame(minHeight: palette.dense ? 58 : 72)
                                .phoneGlass(radius: palette.dense ? 12 : 18)
                            }.buttonStyle(.plain)
                        }
                    }
                    Text(T("Пісні, альбоми, виконавці й плейлисти. Запити не прив'язані до акаунта."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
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

    private func submit(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        query = q; submitted = q; suggestions = []
        music.addSearch(q)
        filter = .all; retry += 1
    }

    @MainActor private func run(_ q: String) async {
        guard !q.isEmpty else { return }
        results = []; error = nil; loading = true
        do {
            let shelves = try await YTMusic.shared.search(q)
            guard !Task.isCancelled, submitted == q else { return }
            results = shelves
            if phone { PlayerController.shared?.preheat(shelves.flatMap(\.items).compactMap(\.song)) }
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
                        artistHeader(header, songs: page.songs)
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
        .navigationTitle(page?.header?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { if page == nil { await load() } }
    }

    @MainActor private func load() async {
        do {
            let result = try await YTMusic.shared.browse(browseId)
            guard !Task.isCancelled else { return }
            page = result
            error = nil
            if UIDevice.current.userInterfaceIdiom == .phone {
                PlayerController.shared?.preheat(result.shelves.flatMap(\.items).compactMap(\.song))
            }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func artistHeader(_ header: PageHeader, songs: [Song]) -> some View {
        let hero = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        let actions = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))

        let artist = TasteArtist(name: header.title, browseID: browseId, thumbnail: header.thumbnail)
        let selected = taste.artists.contains { $0.matches(artist) }
        return VStack(alignment: .leading, spacing: 16) {
            hero {
                RemoteImage(url: YTParser.resize(header.thumbnail, 400), round: true)
                    .frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 6) {
                    Text(header.title)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    if !header.subtitle.isEmpty {
                        Text(header.subtitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !header.secondSubtitle.isEmpty {
                        Text(header.secondSubtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            actions {
                Button { play(header, songs: songs, shuffled: false) } label: {
                    Label(T("Відтворити"), systemImage: "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Button { play(header, songs: songs, shuffled: true) } label: {
                    Label(T("Перемішати"), systemImage: "shuffle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            .disabled(starting || (songs.isEmpty && header.playlistId == nil && header.radioPlaylistId == nil))

            if let description = header.description, !description.isEmpty {
                Text(description).font(.subheadline).foregroundStyle(.secondary).lineLimit(expanded ? nil : 3)
                Button(expanded ? T("Згорнути") : T("Більше")) { expanded.toggle() }.font(.footnote.bold())
            }
            Button {
                if selected { taste.setArtists(taste.artists.filter { !$0.matches(artist) }) }
                else { taste.setArtists(taste.artists + [artist]) }
            } label: {
                Label(T("Ваші виконавці"), systemImage: selected ? "checkmark.circle.fill" : "plus.circle")
                    .font(.subheadline.bold()).frame(minHeight: 44)
            }.accessibilityAddTraits(selected ? .isSelected : [])
        }
        .padding(16)
        .phoneGlass(radius: 22)
        .padding(.horizontal, 16)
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
            HStack(spacing: 12) {
                Button { play(h, songs: songs, shuffled: false) } label: { Label(T("Відтворити"), systemImage: "play.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                Button { play(h, songs: songs, shuffled: true) } label: { Label(T("Перемішати"), systemImage: "shuffle").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
            .disabled(starting || (songs.isEmpty && h.playlistId == nil && h.radioPlaylistId == nil))
            .padding(.horizontal)
            if let d = h.description { Text(d).font(.footnote).foregroundStyle(.secondary).lineLimit(4).padding(.horizontal) }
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
        let pid = h.kind == .artist ? (h.radioPlaylistId ?? h.playlistId) : h.playlistId
        guard let pid else { player.playSongs(songs, startAt: 0, shuffled: shuffled); return }
        starting = true
        Task {
            let all = (try? await YTMusic.shared.playlistSongs(pid)) ?? []
            starting = false
            player.playSongs(all.isEmpty ? songs : all.filter { !$0.isVideo || h.kind != .artist }, startAt: 0, shuffled: shuffled)
        }
    }
}

// MARK: - Liked songs (in the Library tab)

struct LikedSongsView: View {
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var player: PlayerController

    var body: some View {
        List {
            if music.liked.isEmpty {
                ContentUnavailableView(T("Поки немає лайків"), systemImage: "hand.thumbsup",
                                       description: Text(T("Натисніть 👍 у плеєрі або в меню пісні. Лайки зберігаються лише на цьому пристрої.")))
            }
            ForEach(Array(music.liked.enumerated()), id: \.element.id) { i, s in
                Button { player.playSongs(music.liked, startAt: i) } label: { SongRow(song: s) }
                    .buttonStyle(.plain)
                    .swipeActions { Button(T("Прибрати лайк"), role: .destructive) { music.toggleLike(s) } }
            }
        }
        .listStyle(.plain)
        .navigationTitle(T("Сподобалися"))
        .onAppear {
            if UIDevice.current.userInterfaceIdiom == .phone { player.preheat(music.liked) }
        }
        .toolbar {
            if !music.liked.isEmpty {
                Button { player.playSongs(music.liked, startAt: 0, shuffled: true) } label: { Label(T("Перемішати"), systemImage: "shuffle") }
            }
        }
        .musicDestinations()
    }
}
