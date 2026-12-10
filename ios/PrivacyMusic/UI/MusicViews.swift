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
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
        }
        .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)))
        .task(id: url) {
            image = nil
            guard let url else { return }
            if let file = await ImageCache.shared.load(url), let img = UIImage(contentsOfFile: file.path) { image = img }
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
    let song: Song
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        Button { player.playNext(song.track) } label: { Label(T("Відтворити наступним"), systemImage: "text.insert") }
        Button { player.enqueue(song.track) } label: { Label(T("Додати в чергу"), systemImage: "text.append") }
        Button { player.playRadio(song) } label: { Label(T("Радіо"), systemImage: "dot.radiowaves.left.and.right") }
        Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: { Label(T("Додати до плейлиста"), systemImage: "text.badge.plus") }
        Button { Downloads.shared.download([song]) } label: { Label(T("Завантажити"), systemImage: "arrow.down.circle") }
        Button { music.toggleLike(song) } label: {
            Label(music.isLiked(song.id) ? T("Прибрати лайк") : T("Подобається"), systemImage: music.isLiked(song.id) ? "hand.thumbsup.fill" : "hand.thumbsup")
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
    let shelf: Shelf

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = shelf.title { Text(title).font(.title3.bold()).padding(.horizontal) }
            if shelf.style == .carousel {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(shelf.items) { item in ItemLink(item: item) { ItemCard(item: item) } }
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
            case .album(let id), .playlist(let id), .artist(let id): BrowsePageView(browseId: id)
            }
        }
    }
}

// MARK: - Home

struct HomeView: View {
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
        .refreshable { await load() }
        .task { if shelves.isEmpty { await load() } }
        .musicDestinations()
    }

    private var phoneHome: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                PersonalHomeView(openSearch: openSearch, openLibrary: openLibrary)

                if !shelves.isEmpty || loading || error != nil {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(T("Добірки YouTube Music"))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal)
                        ForEach(shelves) { ShelfView(shelf: $0) }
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

private struct PersonalHomeView: View {
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var library: LibraryStore
    let openSearch: () -> Void
    let openLibrary: () -> Void

    var body: some View {
        let recent = Array(music.history.prefix(6))
        let frequent = HomeRecommendations.frequentSongs(plays: music.plays, songs: music.songs, limit: 6)
        let liked = Array(music.liked.prefix(6))
        let added = Array(library.tracks.reversed().prefix(6))

        if recent.isEmpty && frequent.isEmpty && liked.isEmpty && added.isEmpty {
            ContentUnavailableView {
                Label(T("Історія порожня"), systemImage: "clock")
            } description: {
                EmptyView()
            } actions: {
                ViewThatFits {
                    HStack(spacing: 12) { startActions }
                    VStack(spacing: 12) { startActions }
                }
            }
        } else {
            HomeTrackShelf(title: T("Нещодавно слухали"), tracks: recent.map(\.track))
            HomeTrackShelf(title: T("Часто слухаєте"), tracks: frequent.map(\.track))
            HomeTrackShelf(title: T("Вподобані"), tracks: liked.map(\.track))
            HomeTrackShelf(title: T("Нещодавно додані"), tracks: added)
        }
    }

    private var startActions: some View {
        Group {
            Button(action: openSearch) { Label(T("Пошук"), systemImage: "magnifyingglass") }
                .buttonStyle(.borderedProminent)
            Button(action: openLibrary) { Label(T("Медіатека"), systemImage: "music.note.list") }
                .buttonStyle(.bordered)
        }
    }
}

private struct HomeTrackShelf: View {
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
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 124
    let track: Track

    init(track: Track) { self.track = track }

    static func == (left: Self, right: Self) -> Bool { left.track == right.track }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let url = track.coverURL, let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if track.isRemote, let thumbnail = track.thumbnail {
                    RemoteImage(url: thumbnail)
                } else {
                    Rectangle().fill(.quaternary)
                        .overlay { Image(systemName: "music.note").font(.title).foregroundStyle(.secondary) }
                }
            }
            .frame(width: width, height: width)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
            Text(track.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text(track.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Search

struct SearchView: View {
    @EnvironmentObject private var music: MusicLibrary
    @State private var query = ""
    @State private var submitted = ""
    @State private var results: [Shelf] = []
    @State private var suggestions: [String] = []
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        Group {
            if submitted.isEmpty {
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
                    LazyVStack(alignment: .leading, spacing: 24) { ForEach(results) { ShelfView(shelf: $0) } }.padding(.vertical)
                }
                .overlay {
                    if results.isEmpty {
                        if loading { ProgressView() }
                        else if let error { LoadError(message: error) { run(submitted) } }
                        else { ContentUnavailableView.search(text: submitted) }
                    }
                }
            }
        }
        .navigationTitle(T("Пошук"))
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: T("Що хочете послухати?"))
        .onSubmit(of: .search) { submit(query) }
        .onChange(of: query) { _, q in
            if q.isEmpty { submitted = ""; results = []; suggestions = [] }
            else if q != submitted { submitted = "" }
        }
        .task(id: query) {
            guard !query.isEmpty, submitted.isEmpty else { suggestions = []; return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let s = try? await YTMusic.shared.suggestions(query), !Task.isCancelled { suggestions = s }
        }
        .musicDestinations()
    }

    private func submit(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        query = q; submitted = q; suggestions = []
        music.addSearch(q)
        run(q)
    }

    private func run(_ q: String) {
        results = []; error = nil; loading = true
        Task {
            do { let r = try await YTMusic.shared.search(q); if submitted == q { results = r } }
            catch { if submitted == q { self.error = error.localizedDescription } }
            loading = false
        }
    }
}

// MARK: - Album / playlist / artist

struct BrowsePageView: View {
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

    private func load() async {
        do { page = try await YTMusic.shared.browse(browseId); error = nil } catch { self.error = error.localizedDescription }
    }

    private func artistHeader(_ header: PageHeader, songs: [Song]) -> some View {
        let hero = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        let actions = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))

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
                Text(description).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
    }

    private enum ArtistShelfKind: Int {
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
        shelves.enumerated().map { index, shelf in
            (index: index, shelf: shelf, kind: ArtistShelfKind(items: shelf.items))
        }
        .sorted { lhs, rhs in
            lhs.kind == rhs.kind ? lhs.index < rhs.index : lhs.kind.rawValue < rhs.kind.rawValue
        }
        .map { value in
            var shelf = value.shelf
            if shelf.title == nil { shelf.title = value.kind.title }
            return shelf
        }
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
        .toolbar {
            if !music.liked.isEmpty {
                Button { player.playSongs(music.liked, startAt: 0, shuffled: true) } label: { Label(T("Перемішати"), systemImage: "shuffle") }
            }
        }
        .musicDestinations()
    }
}
