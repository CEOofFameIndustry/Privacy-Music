import SwiftUI

struct PhonePlayerRating: View {
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var taste = PhoneTaste.shared
    let song: Song
    let negative: Bool
    var asRow = false

    private var active: Bool { negative ? taste.isHidden(song.id) : music.isLiked(song.id) }
    private var title: String {
        if negative { return active ? T("Прибрати «Не цікавить»") : T("Не цікавить") }
        return active ? T("Прибрати лайк") : T("Подобається")
    }

    var body: some View {
        Button {
            if negative {
                if !active && music.isLiked(song.id) { music.setLiked(song, false) }
                taste.toggleHidden(song)
            } else {
                if !active && taste.isHidden(song.id) { taste.toggleHidden(song) }
                music.toggleLike(song)
            }
        } label: {
            let symbol = (negative ? "hand.thumbsdown" : "hand.thumbsup") + (active ? ".fill" : "")
            if asRow {
                PhoneActionRow(title: title, symbol: symbol)
            } else {
                Image(systemName: symbol).font(.title3.weight(.medium)).frame(width: 44, height: 44)
            }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct PhoneSleepMenu: View {
    @EnvironmentObject private var player: PlayerController
    var asRow = false

    var body: some View {
        let minutes = player.sleepMinutes
        let title = T("Таймер сну") + (minutes > 0 ? " · " + T("{0} хв", minutes) : "")
        Menu {
            ForEach([5, 10, 15, 20, 30, 45, 60, 90], id: \.self) { value in
                Button(T("{0} хв", value)) { player.setSleepTimer(value) }
            }
            if minutes > 0 { Button(T("Вимкнути таймер")) { player.setSleepTimer(0) } }
        } label: {
            if asRow {
                PhoneActionRow(title: title, symbol: minutes > 0 ? "moon.fill" : "moon")
            } else {
                Image(systemName: minutes > 0 ? "moon.fill" : "moon").font(.title3)
                    .frame(width: 44, height: 44)
            }
        }.accessibilityLabel(title)
    }
}

private struct PhoneActionRow: View {
    let title: String
    let symbol: String
    var palette = PhonePalette()

    var body: some View {
        HStack(spacing: 14) {
            if palette.dense { Image(systemName: symbol).frame(width: 24) }
            Text(title).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if !palette.dense { Image(systemName: symbol).frame(width: 24) }
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

private struct PhoneDownloadButton: View {
    @EnvironmentObject private var downloads: Downloads
    @State private var confirm = false
    let song: Song
    var asRow = false

    var body: some View {
        let saved = downloads.isDownloaded(song.id)
        let pending = downloads.progress[song.id] != nil
        let title = saved ? T("Видалити завантаження") : pending ? T("Завантажується") : T("Завантажити")
        let symbol = saved ? "trash" : pending ? "arrow.down.circle.dotted" : "arrow.down.to.line"
        Button {
            if saved { confirm = true } else { downloads.download([song]) }
        } label: {
            if asRow { PhoneActionRow(title: title, symbol: symbol) }
            else { Label(title, systemImage: symbol).playerChip() }
        }
        .disabled(pending)
        .confirmationDialog(T("Видалити завантаження"), isPresented: $confirm, titleVisibility: .visible) {
            Button(T("Видалити завантаження"), role: .destructive) { downloads.remove(song.id) }
            Button(T("Скасувати"), role: .cancel) {}
        } message: { Text(song.title) }
    }
}

extension Track {
    var phoneShareURL: URL? {
        guard let videoId else { return fileURL }
        var address = URLComponents(string: "https://music.youtube.com/watch")
        address?.queryItems = [URLQueryItem(name: "v", value: videoId)]
        return address?.url
    }
}

private extension View {
    func playerChip() -> some View {
        font(.subheadline.weight(.medium)).padding(.horizontal, 14)
            .frame(minHeight: 40).background(.primary.opacity(0.11), in: Capsule())
    }
}

struct PhonePlayerChips: View {
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    let track: Track

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let song = MusicLibrary.song(from: track) {
                    Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: {
                        Label(T("Зберегти"), systemImage: "text.badge.plus").playerChip()
                    }
                }
                if let url = track.phoneShareURL {
                    ShareLink(item: url) { Label(T("Поділитися"), systemImage: "square.and.arrow.up").playerChip() }
                }
                if let song = MusicLibrary.song(from: track) {
                    PhoneDownloadButton(song: song)
                    Button { player.playRadio(song) } label: {
                        Label(T("Радіо"), systemImage: "dot.radiowaves.left.and.right").playerChip()
                    }
                } else {
                    Button { player.enqueue(track) } label: {
                        Label(T("Додати в чергу"), systemImage: "text.append").playerChip()
                    }
                }
                PhoneSleepMenu().background(.primary.opacity(0.11), in: Circle())
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}

/// Capture the track when opening the sheet so that autoplay cannot change the action's target.
struct PhonePlayerActions: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var taste = PhoneTaste.shared
    @Environment(\.dismiss) private var dismiss
    @State private var equalizer = false
    let track: Track
    var palette = PhonePalette()

    private var song: Song? { MusicLibrary.song(from: track) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    PhonePlayerHeading(track: track).padding(.vertical, 14)
                    shortcuts.padding(.bottom, 14)
                    Divider()
                    if let song {
                        action(T("Почати радіо"), "dot.radiowaves.left.and.right") { player.playRadio(song) }
                    }
                    action(T("Додати в чергу"), "text.append") { player.enqueue(track) }
                    if let song { songActions(song) }
                    Divider()
                    Button { player.toggleShuffle() } label: {
                        PhoneActionRow(title: T("Перемішати"), symbol: player.shuffled ? "shuffle.circle.fill" : "shuffle")
                    }.disabled(player.queue.count < 2)
                    PhoneSleepMenu(asRow: true)
                    Button { equalizer = true } label: {
                        PhoneActionRow(title: T("Еквалайзер"), symbol: "slider.horizontal.3")
                    }
                    NavigationLink { DevicesView() } label: {
                        PhoneActionRow(title: T("Пристрої поруч"), symbol: "airplayaudio")
                    }
                    HStack {
                        Text("AirPlay")
                        Spacer()
                        PhoneAudioRoutePicker().frame(width: 44, height: 44)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 12)
                .buttonStyle(.plain)
            }
            .background(palette.base.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .musicDestinations()
        }
        .presentationDetents([.fraction(0.78), .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $equalizer) { EqualizerSheet() }
        .sheet(item: $music.addToPlaylist) { pick in AddToPlaylistSheet(songs: pick.songs) }
    }

    private var shortcuts: some View {
        HStack(spacing: 8) {
            Button { player.playNext(track); dismiss() } label: {
                tile(T("Наступною"), "text.insert")
            }
            if let song {
                Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: {
                    tile(T("У плейлист"), "text.badge.plus")
                }
            }
            if let url = track.phoneShareURL {
                ShareLink(item: url) { tile(T("Поділитися"), "square.and.arrow.up") }
            }
        }
    }

    @ViewBuilder private func songActions(_ song: Song) -> some View {
        PhonePlayerRating(song: song, negative: false, asRow: true)
        PhonePlayerRating(song: song, negative: true, asRow: true)
        PhoneDownloadButton(song: song, asRow: true)
        if let album = track.albumID {
            NavigationLink(value: MusicRoute.album(album)) {
                PhoneActionRow(title: T("Перейти до альбому"), symbol: "opticaldisc")
            }
        }
        if let artist = track.artistID {
            NavigationLink(value: MusicRoute.artist(artist)) {
                PhoneActionRow(title: T("До виконавця: {0}", track.displayArtist), symbol: "person.fill")
            }
        }
        let pinned = taste.isPinned(song.id)
        Button { taste.togglePin(song) } label: {
            PhoneActionRow(title: pinned ? T("Відкріпити з головної") : T("Закріпити на головній"),
                           symbol: pinned ? "pin.slash" : "pin.fill")
        }
    }

    private func tile(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.caption).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private func action(_ title: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button { perform(); dismiss() } label: { PhoneActionRow(title: title, symbol: symbol) }
    }
}
