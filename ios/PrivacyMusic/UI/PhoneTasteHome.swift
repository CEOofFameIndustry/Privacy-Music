import SwiftUI

/// The local library never enters the artist-catalogue fetch. Refreshing rotates the mix sources.
struct PhoneTasteHome: View {
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var taste = PhoneTaste.shared
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("phone.offline") private var offline = false
    @AppStorage("phone.region") private var region = "global"
    @State private var mixes: [TasteMix] = []
    @State private var selecting = false
    @State private var loading = false
    private struct Request: Equatable {
        let profile: String
        let offline: Bool
        let region: String
        let artists: [TasteArtist]
        let refresh: Int
    }
    @State private var loaded: Request?
    @State private var retry = 0
    @State private var history: [Song] = []
    @State private var frequent: [Song] = []
    var palette = PhonePalette()
    let refresh: Int
    let openSearch: () -> Void
    let openLibrary: () -> Void

    var body: some View {
        let blocked = Set(taste.hidden.map(\.id))
        let request = Request(profile: taste.profileID, offline: offline, region: region, artists: taste.artists, refresh: refresh + retry)
        let recent = TasteMix.weave([history], excluding: blocked, limit: 12)
        let repeatSongs = TasteMix.weave([frequent], excluding: blocked, limit: 12)
        let liked = TasteMix.weave([music.liked], excluding: blocked, limit: 30)
        let choices = TasteMix.ordered(mixes, for: taste.artists)
        let offset = choices.isEmpty ? 0 : request.refresh % choices.count
        let rotated = Array(choices.dropFirst(offset)) + Array(choices.prefix(offset))
        let picks = TasteMix.recommendations(from: rotated, familiar: [taste.pins, liked, repeatSongs, recent], hidden: blocked)
        let heard = Set(history.map(\.id) + music.liked.map(\.id) + taste.pins.map(\.id))
        let discoveries = TasteMix.weave(choices.map(\.discoveries), excluding: blocked.union(heard), limit: 12)
        let related = TasteArtist.unique(choices.flatMap(\.related)).filter { a in !taste.artists.contains { $0.matches(a) } }
        VStack(alignment: .leading, spacing: palette.dense ? 20 : 28) {
            if taste.artists.isEmpty {
                Button { selecting = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "person.2.fill").font(.title)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(T("Кого ви слухаєте?")).font(.headline)
                            Text(T("Мікси для вас")).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(palette.tint)
                    }.padding().phoneGlass(radius: 20)
                }.buttonStyle(.plain).padding(.horizontal)
            }
            if !taste.pins.isEmpty { songs(T("Закріплене"), taste.pins) }
            if !picks.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(T("Мікси для вас")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if loading { ProgressView() }
                    }.padding(.horizontal)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: palette.dense ? 12 : 16) {
                            mixCard(T("Для вас"), picks, mosaic: true)
                            ForEach(choices) { mix in
                                let tracks = mix.songs.filter { !blocked.contains($0.id) }
                                if !tracks.isEmpty && tracks != picks { mixCard(mix.artist.name, tracks) }
                            }
                            if repeatSongs.count > 1 && repeatSongs != picks { mixCard(T("Часто слухаєте"), repeatSongs) }
                        }.padding(.horizontal)
                    }
                }
                quickPicks(picks)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity)
            }
            if !taste.artists.isEmpty {
                artistRow(T("Ваші виконавці"), editable: true, taste.artists.map { artist in
                    choices.first(where: { $0.id == artist.id })?.artist ?? artist
                })
                if !offline && !loading && choices.allSatisfy({ $0.songs.isEmpty }) {
                    Button(T("Спробувати ще раз")) { retry += 1 }.padding(.horizontal)
                }
            }
            if !discoveries.isEmpty { songs(T("Схожі"), discoveries) }
            if !related.isEmpty { artistRow(T("Подібні виконавці"), Array(related.prefix(12))) }
            if !recent.isEmpty { songs(T("Нещодавно слухали"), recent) }
            if !liked.isEmpty { songs(T("Вподобані"), Array(liked.prefix(12))) }
            HomeTrackShelf(title: T("Нещодавно додані"), tracks: Array(library.tracks.reversed().prefix(8)))
        }
        .task(id: request) { await fetch(request) }
        .onChange(of: music.plays, initial: true) { _, plays in
            // Player position changes several times a second. Only rank when the play log changes.
            history = music.history
            frequent = HomeRecommendations.frequentSongs(plays: plays, songs: music.songs, limit: 24)
        }
        .fullScreenCover(isPresented: $selecting) { PhoneTastePicker() }
    }

    private func songs(_ title: String, _ tracks: [Song]) -> some View {
        ShelfView(shelf: Shelf(title: title, items: tracks.map(Item.song), style: .carousel))
    }

    private func mixCard(_ title: String, _ tracks: [Song], mosaic: Bool = false) -> some View {
        let width: CGFloat = type.isAccessibilitySize ? 240 : (palette.dense ? 145 : 176)
        return Button { player.playSongs(tracks, startAt: 0) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    if mosaic && tracks.count >= 4 {
                        Grid(horizontalSpacing: 1, verticalSpacing: 1) {
                            ForEach(0..<2, id: \.self) { row in
                                GridRow {
                                    ForEach(0..<2, id: \.self) { col in
                                        RemoteImage(url: YTParser.resize(tracks[2 * row + col].thumbnail, 240))
                                            .frame(width: width / 2, height: width / 2)
                                    }
                                }
                            }
                        }
                    } else {
                        RemoteImage(url: YTParser.resize(tracks.first?.thumbnail, 420)).frame(width: width, height: width)
                    }
                    LinearGradient(colors: [.clear, palette.ink.opacity(0.05), .black.opacity(0.84)],
                                   startPoint: .top, endPoint: .bottom)
                    HStack(alignment: .bottom) {
                        Image(systemName: "waveform").font(.title2.bold())
                        Spacer()
                        Image(systemName: "play.fill").font(.footnote)
                            .foregroundStyle(.black).frame(width: 34, height: 34).background(.white, in: Circle())
                    }.padding(12).foregroundStyle(.white)
                }.frame(width: width, height: width).clipShape(RoundedRectangle(cornerRadius: palette.dense ? 10 : 18))
                Text(title).font(.headline).lineLimit(type.isAccessibilitySize ? nil : 2)
                Text(tracks.prefix(3).map(\.title).joined(separator: " • "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }.frame(width: width, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(T("Відтворити") + ", " + title)
    }

    private func quickPicks(_ tracks: [Song]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(T("Швидкий вибір")).font(.title3.bold())
                Spacer()
                Button { player.playSongs(tracks, startAt: 0, shuffled: true) } label: {
                    Image(systemName: "shuffle").frame(width: 44, height: 44).phoneGlass(radius: 22)
                }.accessibilityLabel(T("Перемішати"))
            }.padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 18) {
                    ForEach(Array(stride(from: 0, to: min(16, tracks.count), by: 4)), id: \.self) { start in
                        VStack(spacing: palette.dense ? 8 : 14) {
                            ForEach(start..<min(start + 4, tracks.count), id: \.self) { index in
                                let song = tracks[index]
                                HStack(spacing: 4) {
                                    Button { player.playSongs(tracks, startAt: index) } label: {
                                        SongRow(song: song)
                                    }.buttonStyle(.plain)
                                    Menu { SongMenu(song: song) } label: {
                                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                                    }.accessibilityLabel(T("Більше") + ", " + song.title)
                                }
                            }
                        }.containerRelativeFrame(.horizontal) { length, _ in length * 0.89 }
                    }
                }.scrollTargetLayout().padding(.horizontal)
            }.scrollTargetBehavior(.viewAligned)
        }
    }

    private func artistRow(_ title: String, editable: Bool = false, _ artists: [TasteArtist]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if editable {
                    Button { selecting = true } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                    }.accessibilityLabel(T("Редагувати") + " · " + T("Ваші виконавці"))
                }
            }.padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(artists) { artist in
                        NavigationLink(value: MusicRoute.performer(artist)) { portrait(artist) }
                    }
                }.buttonStyle(.plain).padding(.horizontal)
            }
        }
    }

    private func portrait(_ artist: TasteArtist) -> some View {
        VStack {
            TastePortrait(artist: artist)
            Text(artist.name).font(.subheadline.bold()).lineLimit(2).multilineTextAlignment(.center)
        }.frame(width: type.isAccessibilitySize ? 180 : (palette.dense ? 94 : 116))
            .contentShape(Rectangle())
    }

    private func fetch(_ request: Request) async {
        guard loaded != request else { return }
        let artists = request.artists
        loading = true
        if loaded?.profile != request.profile || loaded?.artists != artists { mixes = [] }
        guard !PhonePolicy.offline else { loading = false; return }
        let selection = artists
        var fetched: [TasteMix] = []
        await withTaskGroup(of: TasteMix.self) { tasks in
            var pending = selection.makeIterator()
            for _ in 0..<(PhonePolicy.energySaving ? 1 : 2) {
                if let artist = pending.next() { tasks.addTask { await TasteMix.fetch(artist) } }
            }
            for await mix in tasks {
                guard !Task.isCancelled, artists == taste.artists else { tasks.cancelAll(); return }
                fetched.append(mix)
                if fetched.count > mixes.count && (fetched.count == 1 || fetched.count % 4 == 0) { mixes = fetched }
                if let artist = pending.next() { tasks.addTask { await TasteMix.fetch(artist) } }
            }
        }
        guard !Task.isCancelled, artists == taste.artists else { return }
        mixes = fetched
        let options = fetched.flatMap(\.songs).filter { !taste.isHidden($0.id) }
        if !options.isEmpty && PhonePolicy.canPrepare { player.preheat(options) }
        loaded = request
        loading = false
    }
}
