import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Own playlists

struct PlaylistsView: View {
    @EnvironmentObject private var music: MusicLibrary
    @State private var naming = false
    @State private var importing = false

    var body: some View {
        List {
            if UIDevice.current.userInterfaceIdiom == .phone {
                Section {
                    PlaylistActionButtons(create: { naming = true }, importPlaylist: { importing = true })
                }
            }
            if music.playlists.isEmpty {
                ContentUnavailableView(T("Плейлистів ще немає"), systemImage: "music.note.list",
                                       description: Text(T("Створіть плейлист або додайте пісню через її меню (довге натискання).")))
            }
            ForEach(music.playlists) { p in
                NavigationLink { UserPlaylistView(id: p.id).phoneSurface().phoneBack() } label: {
                    HStack(spacing: 12) {
                        RemoteImage(url: YTParser.resize(p.songs.first?.thumbnail, 160)).frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).lineLimit(1)
                            Text(T("{0} пісень", p.songs.count)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .onDelete { idx in for i in idx { music.deletePlaylist(music.playlists[i].id) } }
        }
        .navigationTitle(T("Плейлисти"))
        .toolbar {
            if UIDevice.current.userInterfaceIdiom != .phone {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        PlaylistActionButtons(create: { naming = true }, importPlaylist: { importing = true })
                    } label: { Image(systemName: "plus") }
                }
            }
        }
        .modifier(PlaylistActionPresentation(naming: $naming, importing: $importing))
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
    let id: String
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var downloads: Downloads
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        let p = music.playlist(id)
        List {
            if let p {
                Section {
                    VStack(spacing: 10) {
                        RemoteImage(url: YTParser.resize(p.songs.first?.thumbnail, 600)).frame(width: 200, height: 200)
                        Text(p.name).font(.title2.bold())
                        if !p.description.isEmpty { Text(p.description).font(.footnote).foregroundStyle(.secondary) }
                        HStack(spacing: 12) {
                            Button { player.playSongs(p.songs, startAt: 0) } label: { Label(T("Відтворити"), systemImage: "play.fill").frame(maxWidth: .infinity) }
                                .buttonStyle(.borderedProminent)
                            Button { player.playSongs(p.songs, startAt: 0, shuffled: true) } label: { Label(T("Перемішати"), systemImage: "shuffle").frame(maxWidth: .infinity) }
                                .buttonStyle(.bordered)
                        }
                        .disabled(p.songs.isEmpty)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    ForEach(Array(p.songs.enumerated()), id: \.element.id) { i, s in
                        Button { player.playSongs(p.songs, startAt: i) } label: { SongRow(song: s) }.buttonStyle(.plain)
                    }
                    .onDelete { idx in music.edit(id) { $0.songs.remove(atOffsets: idx) } }
                    .onMove { from, to in music.edit(id) { $0.songs.move(fromOffsets: from, toOffset: to) } }
                }
            }
        }
        .navigationTitle(p?.name ?? "")
        .onAppear {
            if UIDevice.current.userInterfaceIdiom == .phone, let p { player.preheat(p.songs) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let p {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { newName = p.name; renaming = true } label: { Label(T("Перейменувати"), systemImage: "pencil") }
                        Button { downloads.download(p.songs) } label: { Label(T("Завантажити"), systemImage: "arrow.down.circle") }
                        if let link = PlaylistShare.link(name: p.name, songs: p.songs) {
                            ShareLink(item: link) { Label(T("Поділитися посиланням"), systemImage: "link") }
                        }
                        ShareLink(item: PlaylistShare.fileURL(name: p.name, description: p.description, songs: p.songs)) {
                            Label(T("Поділитися файлом плейлиста"), systemImage: "doc")
                        }
                        ShareLink(item: PlaylistShare.asText(name: p.name, songs: p.songs)) { Label(T("Текстом"), systemImage: "text.alignleft") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
                ToolbarItem(placement: .secondaryAction) { EditButton() }
            }
        }
        .alert(T("Перейменувати"), isPresented: $renaming) {
            TextField(T("Назва"), text: $newName)
            Button(T("Скасувати"), role: .cancel) {}
            Button(T("Зберегти")) { let n = newName; if !n.trimmingCharacters(in: .whitespaces).isEmpty { music.edit(id) { $0.name = n } } }
        }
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

    var body: some View {
        NavigationStack {
            Form {
                if let f = found {
                    Section(f.name.isEmpty ? T("Плейлист від друга") : f.name) {
                        Text(T("{0} пісень", f.songs.count)).foregroundStyle(.secondary)
                        ForEach(f.songs.prefix(8)) { s in Text("\(s.artistText) — \(s.title)").lineLimit(1) }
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
                        Button(T("Вибрати файл плейлиста")) { picking = true }
                    }
                    if working { ProgressView() }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(T("Імпортувати плейлист"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(T("Скасувати")) { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .data]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url), let f = PlaylistShare.parseFile(data), !f.songs.isEmpty { found = f }
                else { error = T("Це не файл плейлиста Privacy Music") }
            }
        }
    }

    private func openLink() {
        error = nil; working = true
        let t = text
        Task {
            defer { working = false }
            do {
                if let shared = PlaylistShare.parseLink(t) {
                    let songs = try await YTMusic.shared.songs(ids: shared.ids)
                    if songs.isEmpty { error = T("Не вдалося отримати пісні. Перевірте з'єднання.") } else { found = (shared.name, "", songs) }
                } else if let list = t.firstMatch(#"[?&]list=([A-Za-z0-9_-]+)"#) {
                    let page = try await YTMusic.shared.browse("VL" + list)
                    let songs = try await YTMusic.shared.playlistSongs(list)
                    found = (page.header?.title ?? "", page.header?.description ?? "", songs.isEmpty ? page.songs : songs)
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

    var body: some View {
        List {
            if downloads.songs.isEmpty && downloads.progress.isEmpty {
                ContentUnavailableView(T("Немає завантажень"), systemImage: "arrow.down.circle",
                                       description: Text(T("Завантажені пісні грають без інтернету. Завантажити можна з меню пісні або плейлиста.")))
            }
            if !downloads.progress.isEmpty {
                Section(T("Завантажується")) {
                    ForEach(downloads.progress.sorted(by: { $0.key < $1.key }), id: \.key) { id, p in
                        ProgressView(value: p) { Text(id).font(.caption.monospaced()) }
                    }
                }
            }
            Section {
                ForEach(Array(downloads.songs.enumerated()), id: \.element.id) { i, s in
                    Button { player.playSongs(downloads.songs, startAt: i) } label: { SongRow(song: s) }.buttonStyle(.plain)
                }
                .onDelete { idx in for i in idx { downloads.remove(downloads.songs[i].id) } }
            } footer: {
                if !downloads.songs.isEmpty { Text(ByteCountFormatter.string(fromByteCount: downloads.bytesUsed, countStyle: .file)) }
            }
        }
        .navigationTitle(T("Завантажено"))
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
        [(7, T("7 днів")), (28, T("4 тижні")), (182, T("6 місяців")), (365, T("Рік")), (0, T("Весь час"))]
    }

    struct Calc {
        var minutes = 0
        var streams = 0
        var songs: [(Song, Int)] = []
        var artists: [(String, Int64)] = []
        var hours = [Int64](repeating: 0, count: 24)
        var streak = 0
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
            daysWith.insert(cal.ordinality(of: .day, in: .era, for: date) ?? 0)
        }
        c.minutes = Int(total / 60_000)
        c.songs = songCount.compactMap { id, n in songs[id].map { ($0, n) } }.sorted { $0.1 > $1.1 }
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
                    TabView {
                        stories(c, persona: persona)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .always))
                    .frame(height: type.isAccessibilitySize ? 680 : 430)
                    .id(days)
                    hourly(c.hours, peak: peak, cRepeats: c.streams - c.songs.count)
                }
            }
            .padding()
        }
        .navigationTitle(T("Статистика"))
        .phoneSurface()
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
        card([.pink, .orange]) {
            Image(systemName: "waveform.circle.fill").font(.system(size: 52))
            Text(T("Ви слухали")).font(.title2.bold())
            Text("\(c.minutes)").font(.system(size: 72, weight: .black))
            Text(T("хвилин музики")).font(.title3.bold())
            HStack(spacing: 22) {
                Label("\(c.streams)", systemImage: "play.fill").accessibilityLabel(T("{0} прослуховувань", c.streams))
                Label("\(c.songs.count)", systemImage: "music.note").accessibilityLabel(T("Пісні") + " \(c.songs.count)")
                Label("\(c.artists.count)", systemImage: "music.mic").accessibilityLabel(T("Виконавці") + " \(c.artists.count)")
            }.font(.headline.monospacedDigit()).padding(.top, 12)
        }
        if let top = c.songs.first {
            card([.indigo, .cyan]) {
                Text(T("Ваша пісня №1")).font(.title2.bold())
                RemoteImage(url: YTParser.resize(top.0.thumbnail, 600)).frame(width: 180, height: 180)
                Text(top.0.title).font(.title2.weight(.black)).lineLimit(2)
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
                        VStack(alignment: .leading) { Text(item.0.title).bold().lineLimit(1); Text(item.0.artistText).font(.caption).lineLimit(1) }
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
        card([.orange, .red]) {
            Text(T("Який ви слухач")).font(.title2.bold())
            Image(systemName: persona.1).font(.system(size: 64))
            Text(persona.0).font(.largeTitle.weight(.black))
            Text(T("{0} днів поспіль з музикою", c.streak)).font(.callout.bold())
        }
    }

    private func card<Content: View>(_ colors: [Color], @ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content() }
                .foregroundStyle(.white)
                .padding(22).padding(.bottom, 28)
                .frame(maxWidth: .infinity, minHeight: 420, alignment: .leading)
        }
        .background(LinearGradient(colors: colors + [.black.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
