import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @State private var importing = false
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads

    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                phoneLibrary
            } else {
                tabletLibrary
            }
        }
        .navigationTitle(T("Медіатека"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { importing = true } label: { Label(T("Додати музику"), systemImage: "plus") }
                    .disabled(library.isImporting)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await library.importFiles(urls) }
            case .failure(let error): library.importErrors = [error.localizedDescription]
            }
        }
        .overlay {
            if library.isImporting {
                ProgressView(T("Імпорт…"))
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert(T("Не вдалося імпортувати"), isPresented: errorsShown) {
            Button(T("Закрити"), role: .cancel) {}
        } message: {
            Text(library.importErrors.joined(separator: "\n\n"))
        }
    }

    var palette = PhonePalette()

    private var collection: [Track] {
        var seen = Set<String>()
        let songs = music.liked + downloads.songs + music.playlists.flatMap(\.songs)
        return songs.filter { seen.insert($0.id).inserted }.map(\.track) + library.tracks
    }

    private var phoneLibrary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if palette.dense {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) { categories }.padding(.horizontal)
                    }
                } else {
                    VStack(spacing: 0) { categories }
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .phoneGlass(radius: 26).padding(.horizontal)
                }
                if palette.dense && !music.playlists.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 16)], spacing: 20) {
                        ForEach(music.playlists) { list in
                            NavigationLink {
                                UserPlaylistView(id: list.id).phoneBack().phoneSurface()
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Color.clear.aspectRatio(1, contentMode: .fit)
                                        .overlay { RemoteImage(url: YTParser.resize(list.songs.first?.thumbnail, 400)) }
                                        .clipShape(RoundedRectangle(cornerRadius: 15))
                                    Text(list.name).font(.headline).lineLimit(1)
                                    Text(T("{0} пісень", list.songs.count)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }.padding(.horizontal)
                }
                HomeTrackShelf(title: T("Колекція"), tracks: Array(collection.prefix(24)))
                HStack {
                    queueLink
                    Spacer()
                    statisticsLink
                }.font(.subheadline.bold()).padding().phoneGlass(radius: 20).padding(.horizontal)
            }.padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink { StatsView().phoneBack() } label: {
                    Label(T("Статистика"), systemImage: "chart.bar.fill")
                }
                NavigationLink { SettingsView().phoneBack() } label: {
                    Label(T("Налаштування"), systemImage: "gearshape")
                }
            }
        }
    }

    @ViewBuilder private var categories: some View {
        category(T("Плейлисти"), "music.note.list", music.playlists.count) { PlaylistsView() }
        category(T("Вподобані"), "heart.fill", music.liked.count) { LikedSongsView() }
        category(T("Альбоми"), "square.stack.fill") { LibraryGroups(tracks: collection, albums: true) }
        category(T("Виконавці"), "music.mic") { LibraryGroups(tracks: collection, albums: false) }
        category(T("Завантажено"), "arrow.down.circle.fill", downloads.songs.count) { DownloadsView() }
        category(T("Історія"), "clock.fill") { HistoryView() }
        category(T("На цьому пристрої"), "iphone", library.tracks.count) {
            List {
                if library.tracks.isEmpty { emptyState }
                importedTracks
            }.navigationTitle(T("На цьому пристрої"))
                .toolbar { Button { importing = true } label: { Label(T("Додати музику"), systemImage: "plus") } }
        }
    }

    private func category<Destination: View>(_ title: String, _ icon: String, _ count: Int? = nil,
                                             @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination().phoneSurface().phoneBack()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(palette.tint).frame(width: 26)
                Text(title).font(palette.dense ? .subheadline.bold() : .headline)
                if !palette.dense {
                    Spacer()
                    if let count { Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                    Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, palette.dense ? 14 : 2)
            .frame(minHeight: palette.dense || palette.compact ? 46 : 54)
            .background { if palette.dense { Capsule().fill(.thinMaterial) } }
            .contentShape(Rectangle())
        }
    }

    private var tabletLibrary: some View {
        List {
            Section {
                likedLink
                NavigationLink { PlaylistsView() } label: {
                    Label(T("Плейлисти"), systemImage: "music.note.list")
                }
                downloadsLink
                historyLink
                statisticsLink
                queueLink
            }
            if library.tracks.isEmpty {
                Section {
                    emptyState
                }
            }
            if !library.tracks.isEmpty {
                Section(T("Пісні")) { importedTracks }
            }
        }
    }

    private var likedLink: some View {
        NavigationLink { LikedSongsView() } label: {
            Label(T("Сподобалися"), systemImage: "hand.thumbsup.fill")
        }
    }

    private var downloadsLink: some View {
        NavigationLink { DownloadsView() } label: {
            Label(T("Завантажено"), systemImage: "arrow.down.circle.fill")
        }
    }

    private var historyLink: some View {
        NavigationLink { HistoryView() } label: {
            Label(T("Історія"), systemImage: "clock.fill")
        }
    }

    private var statisticsLink: some View {
        NavigationLink { StatsView().phoneBack() } label: {
            Label(T("Статистика"), systemImage: "chart.bar.fill")
        }
    }

    private var queueLink: some View {
        NavigationLink { QueueView().phoneSurface().phoneBack() } label: {
            Label(T("Черга"), systemImage: "list.bullet")
        }
    }

    private var importedTracks: some View {
        ForEach(Array(library.tracks.enumerated()), id: \.element.id) { i, track in
            TrackRow(track: track, isCurrent: player.current?.id == track.id)
                .contentShape(Rectangle())
                .onTapGesture { player.play(library.tracks, startAt: i) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { player.play(library.tracks, startAt: i) }
                .swipeActions(edge: .leading) {
                    Button(T("Відтворити наступним")) { player.playNext(track) }.tint(.indigo)
                    Button(T("Додати в чергу")) { player.enqueue(track) }.tint(.teal)
                }
                .swipeActions(edge: .trailing) {
                    Button(T("Видалити"), role: .destructive) {
                        player.forget(track)
                        library.delete(track)
                    }
                }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(T("Медіатека порожня"), systemImage: "music.note.house")
                .font(.headline)
            Button { importing = true } label: { Label(T("Додати музику"), systemImage: "plus.circle.fill") }
                .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 8)
    }

    private var errorsShown: Binding<Bool> {
        Binding(get: { !library.importErrors.isEmpty }, set: { shown in if !shown { library.importErrors = [] } })
    }
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            CoverView(track: track, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.displayTitle)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                Text(track.displayArtist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let duration = track.duration {
                Text(formatTime(duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LibraryGroups: View {
    let tracks: [Track]
    let albums: Bool
    @EnvironmentObject private var player: PlayerController

    var body: some View {
        let groups = Dictionary(grouping: tracks) { track in
            albums ? (track.albumID ?? track.album ?? "") : (track.artistID ?? track.artist ?? "")
        }
        let keys = groups.keys.filter { !$0.isEmpty }.sorted {
            title(groups[$0]?.first).localizedCaseInsensitiveCompare(title(groups[$1]?.first)) == .orderedAscending
        }
        List {
            if keys.isEmpty { ContentUnavailableView(T("Поки немає даних"), systemImage: "music.note") }
            ForEach(keys, id: \.self) { key in
                if let items = groups[key], let first = items.first {
                    NavigationLink {
                        List {
                            if let id = albums ? first.albumID : first.artistID {
                                NavigationLink { BrowsePageView(browseId: id).phoneSurface().phoneBack() } label: {
                                    Label(title(first), systemImage: "music.note.house")
                                }
                            }
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, track in
                                Button { player.play(items, startAt: index) } label: {
                                    TrackRow(track: track, isCurrent: player.current?.id == track.id)
                                }.buttonStyle(.plain)
                            }
                        }.navigationTitle(title(first)).phoneSurface().phoneBack()
                    } label: {
                        HStack(spacing: 14) {
                            CoverView(track: first, size: 54)
                                .clipShape(RoundedRectangle(cornerRadius: albums ? 9 : 27))
                            VStack(alignment: .leading) {
                                Text(title(first)).font(.headline)
                                Text(T("{0} пісень", items.count)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }.navigationTitle(albums ? T("Альбоми") : T("Виконавці"))
    }

    private func title(_ track: Track?) -> String {
        (albums ? track?.album : track?.artist) ?? ""
    }
}
