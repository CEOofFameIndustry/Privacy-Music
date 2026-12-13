import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Own playlists

extension MusicLibrary {
    var likedPlaylist: UserPlaylist {
        UserPlaylist(id: "", name: T("Вподобані"), songs: liked, created: 0, modified: 0, addedAt: likedAt)
    }
}

struct PlaylistsView: View {
    @EnvironmentObject private var music: MusicLibrary
    @State private var naming = false
    @State private var importing = false
    @State private var query = ""
    @AppStorage("playlist.order") private var order = PlaylistOrder.updated
    @State private var deleting: UserPlaylist?

    var body: some View {
        let lists = order.sorted(music.playlists.filter { $0.matches(query) })
        let likes = music.likedPlaylist
        List {
            Section {
                PlaylistActionButtons(create: { naming = true }, importPlaylist: { importing = true })
                NavigationLink { PhoneBackupView().phoneBack() } label: {
                    Label(T("Резервні копії"), systemImage: "externaldrive")
                }
            }
            Section {
                if likes.matches(query) { link(likes) }
                ForEach(lists) { list in
                    link(list).swipeActions(allowsFullSwipe: false) {
                        Button(T("Видалити"), role: .destructive) { deleting = list }
                    }
                }
                if !likes.matches(query) && lists.isEmpty { ContentUnavailableView.search(text: query) }
            } header: {
                Picker(T("Сортування"), selection: $order) {
                    ForEach(PlaylistOrder.allCases, id: \.self) { Text(T($0.rawValue)).tag($0) }
                }.pickerStyle(.menu).textCase(nil)
            }
        }
        .navigationTitle(T("Плейлисти"))
        .searchable(text: $query, prompt: phoneText("Плейлист, пісня або виконавець", "Playlist, song or artist"))
        .modifier(PlaylistActionPresentation(naming: $naming, importing: $importing))
        .alert(T("Видалити плейлист?"), isPresented: Binding(get: { deleting != nil },
               set: { if !$0 { deleting = nil } }), presenting: deleting) { list in
            Button(T("Видалити"), role: .destructive) {
                music.deletePlaylist(list.id)
                try? PlaylistArt.save(nil, for: list.id)
            }
            Button(T("Скасувати"), role: .cancel) {}
        } message: { list in Text(list.name) }
    }

    private func link(_ list: UserPlaylist) -> some View {
        NavigationLink {
            UserPlaylistView(id: list.id.isEmpty ? nil : list.id).phoneSurface().phoneBack()
        } label: {
            HStack(spacing: 12) {
                PlaylistCover(playlist: list).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(list.name).font(.headline).lineLimit(1)
                    Text(T("{0} пісень", list.songs.count)).font(.caption).foregroundStyle(.secondary)
                    if list.modified > 0 {
                        Text(Date(timeIntervalSince1970: Double(list.modified) / 1000), style: .date)
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct PlaylistActionButtons: View {
    let create: () -> Void
    let importPlaylist: () -> Void

    var body: some View {
        Button(action: create) { Label(T("Створити плейлист"), systemImage: "plus") }
        Button(action: importPlaylist) { Label(T("Імпортувати плейлист"), systemImage: "square.and.arrow.down") }
    }
}

struct PlaylistActionPresentation: ViewModifier {
    @EnvironmentObject private var music: MusicLibrary
    @State private var name = ""
    @Binding var naming: Bool
    @Binding var importing: Bool

    init(naming: Binding<Bool>, importing: Binding<Bool>) {
        _naming = naming
        _importing = importing
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: naming) { _, shown in if !shown { name = "" } }
            .alert(T("Новий плейлист"), isPresented: $naming) {
                TextField(T("Назва"), text: $name)
                Button(T("Скасувати"), role: .cancel) {}
                Button(T("Створити")) {
                    if !name.trimmingCharacters(in: .whitespaces).isEmpty { music.createPlaylist(name) }
                }
            }
            .sheet(isPresented: $importing) { ImportPlaylistSheet() }
    }
}

struct UserPlaylistView: View {
    let id: String?
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var downloads: Downloads
    @State private var renaming = false
    @State private var newName = ""
    @State private var details = ""
    @State private var query = ""
    @State private var offline = false
    @State private var order = PlaylistSongOrder.original
    @State private var editingCover = false
    @State private var showArtwork = false
    @State private var exportedFile: BackupDocument?
    @State private var exporting = false
    @State private var exportFailed = false

    var body: some View {
        let playlist = id == nil ? music.likedPlaylist : id.flatMap(music.playlist)
        Group {
            if let playlist { content(playlist) }
            else { ContentUnavailableView(phoneText("Плейлист недоступний", "Playlist unavailable"), systemImage: "music.note.list") }
        }
        .navigationTitle(playlist?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: phoneText("Пісня, виконавець або альбом", "Song, artist or album"))
        .musicDestinations()
    }

    private func content(_ list: UserPlaylist) -> some View {
        let downloaded = Set(downloads.songs.map(\.id))
        let indices = order.indices(list, query: query, offline: offline ? downloaded : nil)
        let songs = indices.map { list.songs[$0] }
        let movable = id != nil && order == .original && query.isEmpty && !offline
        return List {
            Section {
                header(list, songs: songs)
            }.listRowBackground(Color.clear)
            Section {
                if songs.isEmpty {
                    if list.songs.isEmpty {
                        Text(id == nil ? phoneText("Натисніть серце в плеєрі, щоб додати пісню сюди.", "Tap the heart in the player to add songs here.")
                             : phoneText("Щоб додати пісню, утримуйте її назву та виберіть «Додати до плейлиста».", "Press and hold a song title and choose Add to playlist."))
                            .foregroundStyle(.secondary)
                    } else { ContentUnavailableView(phoneText("Немає збігів", "No matches"), systemImage: "magnifyingglass") }
                }
                ForEach(songs.indices, id: \.self) { i in
                    Button { player.playSongs(songs, startAt: i) } label: {
                        HStack {
                            SongRow(song: songs[i])
                            if downloaded.contains(songs[i].id) {
                                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green).font(.caption)
                                    .accessibilityLabel(T("Завантажено"))
                            }
                        }
                    }.buttonStyle(.plain).moveDisabled(!movable)
                }
                .onDelete { offsets in
                    if let id {
                        let selected = IndexSet(offsets.map { indices[$0] })
                        music.edit(id) { if $0.songs == list.songs { $0.songs.remove(atOffsets: selected) } }
                    } else {
                        for offset in offsets { music.setLiked(songs[offset], false) }
                    }
                }
                .onMove { from, to in
                    guard movable, let id else { return }
                    music.edit(id) { if $0.songs == list.songs { $0.songs.move(fromOffsets: from, toOffset: to) } }
                }
            } header: {
                HStack {
                    Picker(T("Сортування"), selection: $order) {
                        ForEach(PlaylistSongOrder.allCases, id: \.self) { Text(T($0.rawValue)).tag($0) }
                    }.pickerStyle(.menu)
                    Spacer()
                    Button { offline.toggle() } label: {
                        Label(phoneText("Офлайн", "Offline"), systemImage: offline ? "checkmark.circle.fill" : "arrow.down.circle")
                    }.foregroundStyle(offline ? Color.accentColor : .secondary)
                }.textCase(nil)
            }
        }
        .onAppear { if UIDevice.current.userInterfaceIdiom == .phone { player.preheat(songs) } }
        .toolbar {
            if movable { ToolbarItem(placement: .secondaryAction) { EditButton() } }
            ToolbarItem(placement: .primaryAction) {
                Menu { actions(list) } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert(T("Редагувати плейлист"), isPresented: $renaming) {
            TextField(T("Назва"), text: $newName)
            TextField(T("Опис"), text: $details)
            Button(T("Скасувати"), role: .cancel) {}
            Button(T("Зберегти")) {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if let id, !name.isEmpty { music.edit(id) { $0.name = name; $0.description = details } }
            }
        }
        .sheet(isPresented: $editingCover) { PlaylistArtPicker(playlist: list) }
        .fileExporter(isPresented: $exporting, document: exportedFile, contentType: .json,
                      defaultFilename: "PrivacyMusic.pmplaylist.json") { result in
            exportedFile = nil
            if case .failure = result { exportFailed = true }
        }
        .alert(phoneText("Не вдалося експортувати плейлист", "Could not export the playlist"), isPresented: $exportFailed) {
            Button(T("Закрити"), role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showArtwork) {
            if let image = UIImage(contentsOfFile: PlaylistArt.file(list.id).path) {
                PhonePlayerArt(title: list.name, image: image)
            } else {
                PhonePlayerArt(title: list.name, thumbnail: YTParser.resize(list.songs.first?.thumbnail, 544))
            }
        }
    }

    private func header(_ list: UserPlaylist, songs: [Song]) -> some View {
        VStack(spacing: 10) {
            Button {
                if (list.id.isEmpty || list.songs.first?.thumbnail == nil) &&
                    !FileManager.default.fileExists(atPath: PlaylistArt.file(list.id).path) { editingCover = true }
                else { showArtwork = true }
            } label: {
                PlaylistCover(playlist: list).frame(width: 184, height: 184).shadow(radius: 7, y: 4)
            }.buttonStyle(.plain).accessibilityLabel(T("Обкладинка"))
            Button(T("Змінити обкладинку")) { editingCover = true }.buttonStyle(.borderless).font(.footnote)
            Text(list.name).font(.title2.bold())
            if !list.description.isEmpty { Text(list.description).font(.footnote).foregroundStyle(.secondary) }
            Text(T("{0} пісень", list.songs.count) + (list.seconds > 0 ? " · " + formatTime(list.seconds) : ""))
                .font(.subheadline).foregroundStyle(.secondary)
            if list.created > 0 {
                Text(phoneText("Створено {0}", "Created {0}", Date(timeIntervalSince1970: Double(list.created) / 1000)
                    .formatted(date: .abbreviated, time: .omitted))).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button { player.playSongs(songs, startAt: 0) } label: {
                    Label(T("Відтворити"), systemImage: "play.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent)
                Button { player.playSongs(songs, startAt: 0, shuffled: true) } label: {
                    Label(T("Перемішати"), systemImage: "shuffle").frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
            }.disabled(songs.isEmpty)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    @ViewBuilder private func actions(_ p: UserPlaylist) -> some View {
        if id != nil {
            Button { newName = p.name; details = p.description; renaming = true } label: {
                Label(T("Редагувати плейлист"), systemImage: "pencil")
            }
        }
        Button { downloads.download(p.songs) } label: { Label(T("Завантажити"), systemImage: "arrow.down.circle") }
            .disabled(p.songs.isEmpty)
        if let link = PlaylistShare.link(name: p.name, songs: p.songs) {
            ShareLink(item: link) { Label(T("Поділитися посиланням"), systemImage: "link") }
        }
        Button {
            let data = PlaylistShare.fileData(name: p.name, description: p.description, songs: p.songs)
            guard !data.isEmpty else { exportFailed = true; return }
            exportedFile = BackupDocument(data)
            exporting = true
        } label: {
            Label(phoneText("Експорт плейлиста (.json)", "Export playlist (.json)"), systemImage: "square.and.arrow.up")
        }.disabled(p.songs.isEmpty)
        ShareLink(item: PlaylistShare.asText(name: p.name, songs: p.songs)) { Label(T("Текстом"), systemImage: "text.alignleft") }
    }
}

/// "Add to playlist" for one or more songs.
struct AddToPlaylistSheet: View {
    let songs: [Song]
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField(T("Новий плейлист"), text: $name)
                        Button(T("Створити")) { music.createPlaylist(name, songs: songs); dismiss() }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section {
                    ForEach(music.playlists) { p in
                        Button { music.add(songs, to: p.id); dismiss() } label: {
                            HStack { Text(p.name); Spacer(); Text("\(p.songs.count)").foregroundStyle(.secondary) }
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }
            .navigationTitle(T("Додати до плейлиста"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(T("Скасувати")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A shared playlist: paste its link, or open its file. Shown, then saved to the library.
struct ImportPlaylistSheet: View {
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var found: (name: String, description: String, songs: [Song])?
    @State private var working = false
    @State private var error: String?
    @State private var picking = false
    @State private var pending: (name: String, ids: [String])?

    var body: some View {
        NavigationStack {
            Form {
                if let f = found {
                    Section(f.name.isEmpty ? T("Плейлист від друга") : f.name) {
                        Text(T("{0} пісень", f.songs.count)).foregroundStyle(.secondary)
                        ForEach(Array(f.songs.prefix(8).enumerated()), id: \.offset) { _, s in
                            Text("\(s.artistText) — \(s.title)").lineLimit(1)
                        }
                    }
                    Button(T("Зберегти в медіатеку")) {
                        music.createPlaylist(f.name.isEmpty ? T("Плейлист від друга") : f.name, songs: f.songs, description: f.description)
                        dismiss()
                    }
                } else {
                    Section {
                        TextField(T("Посилання на плейлист"), text: $text, axis: .vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button(T("Відкрити")) { openLink() }.disabled(text.isEmpty || working)
                    } footer: {
                        Text(T("Посилання з Privacy Music (воно ж відкривається в YouTube) або посилання на плейлист YouTube Music."))
                    }
                    Section {
                        Button(T("Вибрати файл плейлиста")) { picking = true }.disabled(working)
                        if let pending {
                            Button(phoneText("Знайти в YouTube Music · {0}", "Find on YouTube Music · {0}", pending.ids.count)) { resolve(pending) }
                                .disabled(working)
                        }
                    } footer: {
                        Text(phoneText("Виберіть .pmplaylist.json або файл .m3u, .m3u8 чи .txt з HTTPS-посиланнями на пісні YouTube. Локальні шляхи пропускаються.", "Choose a .pmplaylist.json file or an .m3u, .m3u8 or .txt file containing HTTPS links to YouTube songs. Local paths are skipped."))
                    }
                    if working { ProgressView() }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(T("Імпортувати плейлист"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(T("Скасувати")) { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .data]) { result in
                do { load(try result.get()) }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    private func load(_ url: URL) {
        working = true
        pending = nil
        error = nil
        Task {
            defer { working = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    let limit = 16 * 1024 * 1024
                    let data = try file.read(upToCount: limit + 1) ?? Data()
                    guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
                    return data
                }.value
                if let list = PlaylistShare.parseFile(data), !list.songs.isEmpty {
                    found = list
                } else if ["m3u", "m3u8", "txt"].contains(url.pathExtension.lowercased()),
                          let text = String(data: data, encoding: .utf8) {
                    let ids = PlaylistText.videoIDs(text)
                    if ids.isEmpty { error = phoneText("У файлі немає посилань на пісні YouTube", "No YouTube song links in the file") }
                    else { pending = (url.deletingPathExtension().lastPathComponent, ids) }
                } else {
                    error = phoneText("Для копії медіатеки відкрийте «Резервні копії». Тут можна імпортувати один плейлист.", "To restore a library, open Backups. You can import a single playlist here.")
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func resolve(_ list: (name: String, ids: [String])) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                let songs = try await YTMusic.shared.songs(ids: list.ids)
                if songs.isEmpty { error = T("Не вдалося отримати пісні. Перевірте з'єднання.") }
                else { found = (list.name, "", songs) }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func openLink() {
        error = nil; working = true
        let t = text
        if let shared = PlaylistShare.parseLink(t) { resolve(shared); return }
        Task {
            defer { working = false }
            do {
                if let list = t.firstMatch(#"[?&]list=([A-Za-z0-9_-]+)"#) {
                    let page = try await YTMusic.shared.browse("VL" + list)
                    let songs = try await YTMusic.shared.playlistSongs(list)
                    let all = songs.isEmpty ? page.songs : songs
                    if all.isEmpty { error = phoneText("У плейлисті немає доступних пісень", "No playable tracks in this playlist") }
                    else { found = (page.header?.title ?? "", page.header?.description ?? "", all) }
                } else {
                    error = T("Невідоме посилання")
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Downloads, history

struct DownloadsView: View {
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var player: PlayerController

    @State private var query = ""

    var body: some View {
        let songs = downloads.songs.filter { $0.matchesPlaylistQuery(query) }
        List {
            if downloads.songs.isEmpty && downloads.progress.isEmpty {
                ContentUnavailableView(T("Немає завантажень"), systemImage: "arrow.down.circle",
                                       description: Text(T("Завантажені пісні грають без інтернету. Завантажити можна з меню пісні або плейлиста.")))
            }
            if !downloads.progress.isEmpty {
                Section(T("Завантажується")) {
                    ForEach(downloads.progress.sorted(by: { $0.key < $1.key }), id: \.key) { id, p in
                        HStack {
                            ProgressView(value: p) { Text(id).font(.caption.monospaced()) }
                            Button { downloads.cancel(id) } label: {
                                Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(T("Скасувати завантаження"))
                        }
                    }
                }
            }
            Section {
                if songs.isEmpty && !query.isEmpty { ContentUnavailableView.search(text: query) }
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, s in
                    Button { player.playSongs(songs, startAt: i) } label: { SongRow(song: s) }.buttonStyle(.plain)
                }
                .onDelete { idx in for id in idx.map({ songs[$0].id }) { downloads.remove(id) } }
            } footer: {
                if !downloads.songs.isEmpty { Text(ByteCountFormatter.string(fromByteCount: downloads.bytesUsed, countStyle: .file)) }
            }
        }
        .navigationTitle(T("Завантажено"))
        .searchable(text: $query, prompt: phoneText("Пісня, виконавець або альбом", "Song, artist or album"))
    }
}

@MainActor
private func historyTrack(_ song: Song, library: LibraryStore) -> Track? {
    song.id.hasPrefix("local:") ? library.track(id: String(song.id.dropFirst(6))) : song.track
}

struct HistoryView: View {
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var library: LibraryStore
    @State private var confirm = false

    var body: some View {
        let tracks = music.history.prefix(300).compactMap { historyTrack($0, library: library) }
        List {
            if music.statsUnavailable { Label(T("Дані недоступні"), systemImage: "lock.fill") }
            else if tracks.isEmpty { ContentUnavailableView(T("Історія порожня"), systemImage: "clock") }
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                Button { player.play(tracks, startAt: i) } label: {
                    TrackRow(track: track, isCurrent: player.current?.id == track.id)
                }.buttonStyle(.plain)
            }
        }
        .navigationTitle(T("Історія"))
        .toolbar { if !music.plays.isEmpty { Button(T("Очистити")) { confirm = true } } }
        .confirmationDialog(T("Очистити історію"), isPresented: $confirm, titleVisibility: .visible) {
            Button(T("Очистити"), role: .destructive) { music.clearHistory() }
            Button(T("Скасувати"), role: .cancel) {}
        }
    }
}

// MARK: - Lyrics

struct LyricsSheet: View {
    let track: Track
    @State private var lyrics: (text: String, source: String)?
    @State private var state = 0 // 0 loading, 1 none, 2 error

    var body: some View {
        NavigationStack {
            ScrollView {
                if let l = lyrics {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(l.text).font(.title3.weight(.semibold)).lineSpacing(6)
                        if !l.source.isEmpty { Text(l.source).font(.caption).foregroundStyle(.secondary) }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .overlay {
                if lyrics == nil {
                    if state == 0 { ProgressView() }
                    else { ContentUnavailableView(state == 1 ? T("Тексту немає") : T("Не вдалося завантажити"), systemImage: "text.quote") }
                }
            }
            .navigationTitle(track.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                guard let id = track.videoId else { state = 1; return }
                do { lyrics = try await YTMusic.shared.lyrics(id); state = lyrics == nil ? 1 : 0 } catch { state = 2 }
            }
        }
    }
}

// MARK: - Statistics as year-in-review cards

struct StatsView: View {
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var library: LibraryStore
    @State private var days = 28
    @Environment(\.dynamicTypeSize) private var type
    var palette = PhonePalette()
    private var periods: [(Int, String)] {
        [(1, "24 години"), (3, "3 дні"), (7, T("7 днів")), (28, T("4 тижні")), (182, T("6 місяців")), (365, T("Рік")), (0, T("Весь час"))]
    }

    struct Calc {
        var minutes = 0
        var streams = 0
        var songs: [(Song, Int)] = []
        var artists: [(String, Int64)] = []
        var hours = [Int64](repeating: 0, count: 24)
        var streak = 0
        var weekdays = [Int64](repeating: 0, count: 7)
        var listeningAge: Int?
        var datedSongs = 0
    }

    private static func releaseYear(_ song: Song, current: Int) -> Int? {
        if let year = song.year, year >= 1900 && year <= current { return year }
        // A bare four-digit title can be a song name. Only use explicit year annotations.
        for text in [song.album?.name ?? "", song.title] where text.contains("(") || text.contains("[") {
            if let digits = text.firstMatch(#"[\[(]((?:19|20)\d{2})[\])]"#),
               let year = Int(digits), year <= current { return year }
        }
        return nil
    }

    static func calc(plays: [PlayRecord], songs: [String: Song], days: Int, now: Int64 = MusicLibrary.now()) -> Calc {
        let from = days > 0 ? now - Int64(days) * 86_400_000 : 0
        var c = Calc()
        var songCount: [String: Int] = [:]
        var artistMs: [String: Int64] = [:]
        var daysWith = Set<Int>()
        let cal = Calendar.current
        var total: Int64 = 0
        for p in plays where p.at >= from && p.at <= now && p.ms > 0 {
            total += p.ms
            let song = songs[p.song]
            let dur = Int64(min(30, max(0, song?.duration ?? 0))) * 1000
            if p.ms >= 30_000 || (dur > 0 && dur < 30_000 && p.ms >= dur * 9 / 10) { songCount[p.song, default: 0] += 1; c.streams += 1 }
            for a in song?.artists ?? [] { artistMs[a.name, default: 0] += p.ms }
            let date = Date(timeIntervalSince1970: Double(p.at) / 1000)
            c.hours[cal.component(.hour, from: date)] += p.ms
            c.weekdays[cal.component(.weekday, from: date) - 1] += p.ms
            daysWith.insert(cal.ordinality(of: .day, in: .era, for: date) ?? 0)
        }
        c.minutes = Int(total / 60_000)
        c.songs = songCount.compactMap { id, n in songs[id].map { ($0, n) } }.sorted { $0.1 > $1.1 }
        let current = Calendar(identifier: .gregorian).component(.year, from: Date(timeIntervalSince1970: Double(now) / 1000))
        let years = c.songs.compactMap { releaseYear($0.0, current: current) }.sorted()
        c.datedSongs = years.count
        if years.count >= 3 {
            let middle = (years[(years.count - 1) / 2] + years[years.count / 2]) / 2
            c.listeningAge = current - middle + 16
        }
        c.artists = artistMs.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
        if let today = cal.ordinality(of: .day, in: .era, for: Date(timeIntervalSince1970: Double(now) / 1000)) {
            var d = daysWith.contains(today) ? today : today - 1
            while daysWith.contains(d) { c.streak += 1; d -= 1 }
        }
        return c
    }

    var body: some View {
        let c = Self.calc(plays: music.plays, songs: music.songs, days: days)
        let peak = c.hours.indices.max { c.hours[$0] < c.hours[$1] } ?? 21
        let persona: (String, String) = peak >= 5 && peak <= 11 ? (T("Ранкова пташка"), "sun.max.fill")
            : peak >= 12 && peak <= 17 ? (T("Денний слухач"), "bolt.fill")
            : peak >= 18 && peak <= 22 ? (T("Вечірній мрійник"), "sparkles") : (T("Нічна сова"), "moon.stars.fill")
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(ProfileStore.shared.currentName).font(.title2.bold())
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) { profileCounts }
                        VStack(alignment: .leading) { profileCounts }
                    }.font(.subheadline.bold())
                }.frame(maxWidth: .infinity, alignment: .leading)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(periods, id: \.0) { value, name in
                            Button { days = value } label: {
                                Text(name).font(.subheadline.bold())
                                    .foregroundStyle(days == value ? palette.base : Color.primary)
                                    .padding(.horizontal, 16).frame(minHeight: 44)
                                    .background(days == value ? palette.tint : Color.primary.opacity(0.08), in: Capsule())
                            }.accessibilityAddTraits(days == value ? .isSelected : [])
                        }
                    }
                }
                if music.statsUnavailable { Label(T("Дані недоступні"), systemImage: "lock.fill") }
                if !music.statsOn { Toggle(T("Збирати статистику"), isOn: $music.statsOn) }
                if c.hours.allSatisfy({ $0 == 0 }) {
                    ContentUnavailableView(T("Поки немає даних"), systemImage: "chart.bar", description: Text(T("Послухайте музику — тут з'являться хвилини, топ пісень і виконавців.")))
                } else {
                    if type.isAccessibilitySize {
                        stories(c, persona: persona)
                    } else {
                        TabView { stories(c, persona: persona) }
                            .tabViewStyle(.page(indexDisplayMode: .always))
                            .frame(height: 460)
                            .id(days)
                    }
                    hourly(c.hours, peak: peak, cRepeats: c.streams - c.songs.count)
                }
            }
            .padding()
        }
        .navigationTitle(T("Статистика"))
        .phoneSurface()
    }

    @ViewBuilder private var profileCounts: some View {
        Label(T("Вподобані") + " · \(music.liked.count)", systemImage: "heart.fill")
        Label(T("Плейлисти") + " · \(music.playlists.count)", systemImage: "music.note.list")
    }

    private func hourly(_ hours: [Int64], peak: Int, cRepeats: Int) -> some View {
        let high = max(1, hours[peak])
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "waveform")
                Text(T("Ви слухали")).font(.headline)
                Spacer()
                Text(String(format: "%02d:00 – %02d:00", peak, (peak + 1) % 24)).font(.callout.monospacedDigit())
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(hours.indices, id: \.self) { i in
                    Capsule().fill(i == peak ? palette.tint : palette.tint.opacity(0.45))
                        .frame(height: 4 + 88 * CGFloat(hours[i]) / CGFloat(high))
                        .accessibilityLabel("\(i):00").accessibilityValue(T("{0} хв", hours[i] / 60000))
                }
            }
            HStack { Text("00"); Spacer(); Text("06"); Spacer(); Text("12"); Spacer(); Text("18"); Spacer(); Text("23") }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Label(T("Повтори") + "  \(max(0, cRepeats))", systemImage: "repeat")
        }.padding(18).phoneGlass(radius: 24)
    }

    @ViewBuilder private func stories(_ c: Calc, persona: (String, String)) -> some View {
        card([Color(red: 1, green: 0.32, blue: 0.06), .pink]) {
            Image(systemName: "waveform.circle.fill").font(.system(size: 52))
            Text(T("Ви слухали")).font(.title2.bold())
            Text("\(c.minutes)").font(.system(size: 110, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.36)
            Text(T("хвилин музики")).font(.title3.bold())
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 18))
            layout {
                Label("\(c.streams)", systemImage: "play.fill").accessibilityLabel(T("{0} прослуховувань", c.streams))
                Label("\(c.songs.count)", systemImage: "music.note").accessibilityLabel(T("Пісні") + " \(c.songs.count)")
                Label("\(c.artists.count)", systemImage: "music.mic").accessibilityLabel(T("Виконавці") + " \(c.artists.count)")
            }.font(.headline.monospacedDigit()).padding(.top, 12)
        }
        if let top = c.songs.first {
            card([.indigo, .cyan]) {
                Text(T("Ваша пісня №1")).font(.title2.bold())
                RemoteImage(url: YTParser.resize(top.0.thumbnail, 600)).frame(width: 180, height: 180)
                Text(top.0.title).font(.title2.weight(.black)).lineLimit(type.isAccessibilitySize ? nil : 2)
                Text(top.0.artistText).font(.callout)
                Text(T("{0} разів", top.1)).font(.footnote.bold())
            }
        }
        if c.songs.count >= 3 {
            card([.green, .mint]) {
                Text(T("Ваш топ пісень")).font(.title2.bold())
                ForEach(Array(c.songs.prefix(5).enumerated()), id: \.offset) { i, item in
                    HStack(spacing: 10) {
                        Text("\(i + 1)").font(.title2.weight(.black)).frame(width: 28)
                        RemoteImage(url: YTParser.resize(item.0.thumbnail, 120)).frame(width: 44, height: 44)
                        VStack(alignment: .leading) { Text(item.0.title).bold(); Text(item.0.artistText).font(.caption) }
                            .lineLimit(type.isAccessibilitySize ? nil : 1)
                        Spacer()
                    }
                }
                Button {
                    let tracks = c.songs.prefix(50).compactMap { historyTrack($0.0, library: library) }
                    if !tracks.isEmpty { PlayerController.shared?.play(tracks, startAt: 0) }
                } label: { Label(T("Слухати ваш топ"), systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
            }
        }
        if !c.artists.isEmpty {
            card([.red, .purple]) {
                Text(T("Ваші улюблені виконавці")).font(.title2.bold())
                ForEach(Array(c.artists.prefix(5).enumerated()), id: \.offset) { i, a in
                    HStack { Text("\(i + 1)").font(.title2.weight(.black)).frame(width: 28); Text(a.0).bold(); Spacer(); Text(T("{0} хв", a.1 / 60_000)).font(.caption) }
                }
            }
        }
        if let age = c.listeningAge {
            card([.indigo, .pink]) {
                MusicAgeGame(age: age, count: c.datedSongs).id(days)
            }
        }
        card([.orange, .red]) {
            Text(T("Який ви слухач")).font(.title2.bold())
            Image(systemName: persona.1).font(.system(size: 64))
            Text(persona.0).font(.largeTitle.weight(.black))
            let day = c.weekdays.indices.max { c.weekdays[$0] < c.weekdays[$1] } ?? 0
            let names = ["неділя", "понеділок", "вівторок", "середа", "четвер", "п’ятниця", "субота"]
            Text("Найбільше музики · \(names[day])").font(.headline)
            HStack(alignment: .bottom) {
                ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { i in
                    VStack {
                        Capsule().fill(Color.white.opacity(i == day ? 1 : 0.42))
                            .frame(height: 4 + 55 * CGFloat(c.weekdays[i]) / CGFloat(max(1, c.weekdays[day])))
                        Text(["Нд", "Пн", "Вт", "Ср", "Чт", "Пт", "Сб"][i])
                            .font(.caption2).lineLimit(1).minimumScaleFactor(0.45)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(names[i]).accessibilityValue(T("{0} хв", c.weekdays[i] / 60_000))
                }
            }
            Text(T("{0} днів поспіль з музикою", c.streak)).font(.callout.bold())
        }
    }

    private func card<Content: View>(_ colors: [Color], @ViewBuilder _ content: () -> Content) -> some View {
        let panel = VStack(alignment: .leading, spacing: 14) { content() }
                .foregroundStyle(.white)
                .padding(22).padding(.bottom, 28)
                .frame(maxWidth: .infinity, minHeight: 420, alignment: .leading)
        return Group {
            if type.isAccessibilitySize { panel }
            else { ScrollView { panel } }
        }
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing).overlay(.black.opacity(0.20)))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

private struct MusicAgeGame: View {
    let age: Int
    let count: Int
    @State private var revealed = false
    @State private var guess = 25

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Музичний вік", systemImage: "gamecontroller.fill").font(.title2.bold())
            Text("Скільки вам за музичним смаком?").font(.title.bold())
            Text("\(revealed ? age : guess)").font(.system(size: 88, weight: .black, design: .rounded))
            if revealed {
                Text(age == guess ? "Влучно!" : "Ваш прогноз · \(guess)").bold()
            } else {
                Stepper("Ваш прогноз", value: $guess, in: 0...150)
            }
            Button(revealed ? "Ще раз" : "Перевірити") { revealed.toggle() }
                .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
            Text("Уявімо, що в рік виходу типової пісні вам було 16. Це гра. Пісень із роком · \(count).")
                .font(.footnote)
        }
    }
}
