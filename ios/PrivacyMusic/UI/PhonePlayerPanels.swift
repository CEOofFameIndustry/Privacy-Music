import SwiftUI

struct PhonePlayerQueue: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var editing = EditMode.inactive

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(T("Черга")).font(.headline)
                Spacer()
                if !player.queue.isEmpty && player.queue.allSatisfy(\.isRemote) {
                    Button {
                        let songs = player.queue.compactMap { MusicLibrary.song(from: $0) }
                        music.addToPlaylist = MusicLibrary.Pick(songs: songs)
                    } label: {
                        Image(systemName: "text.badge.plus").frame(width: 44, height: 44)
                    }.accessibilityLabel(T("Зберегти чергу як плейлист"))
                }
                Button { player.toggleShuffle() } label: {
                    Image(systemName: player.shuffled ? "shuffle.circle.fill" : "shuffle")
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(player.shuffled ? T("Перемішування увімкнено") : T("Перемішування вимкнено"))
                EditButton()
            }
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { index, track in
                        Button { player.jump(to: index) } label: {
                            TrackRow(track: track, isCurrent: index == player.index).contentShape(Rectangle())
                        }
                        .id(index)
                        .deleteDisabled(index == player.index)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    }
                    .onDelete { player.remove(at: $0) }
                    .onMove { player.move(from: $0, to: $1) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .onAppear { proxy.scrollTo(player.index, anchor: .center) }
            }
        }
        .environment(\.editMode, $editing)
    }
}

struct PhonePlayerRelated: View {
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var taste = PhoneTaste.shared
    let track: Track
    @State private var songs: [Song]?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let songs {
                let choices = songs.filter { !taste.isHidden($0.id) }
                if choices.isEmpty {
                    ContentUnavailableView(T("Схожих пісень не знайдено."), systemImage: "music.note")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(Array(choices.enumerated()), id: \.element.id) { index, song in
                                Button { player.playSongs(choices, startAt: index) } label: { SongRow(song: song) }
                            }
                        }
                    }
                }
            } else if failed {
                LoadError(message: T("Не вдалося завантажити схожі пісні. Спробуйте пізніше.")) { attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .task(id: attempt) {
            guard let id = track.videoId else { songs = []; return }
            failed = false
            do {
                let results = try await YTMusic.shared.radio(id)
                guard !Task.isCancelled else { return }
                var seen: Set<String> = [id]
                songs = results.filter { !$0.isVideo && !$0.id.isEmpty && seen.insert($0.id).inserted }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

struct PhonePlayerInfo: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @State private var details: PhoneTrackDetails?
    @State private var expanded = false
    @State private var comments: PhoneSongComments?
    @State private var requestedComments = false
    @State private var failed = false
    @State private var attempt = 0
    let track: Track
    var palette = PhonePalette()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    stat("clock", T("Тривалість"), formatTime(player.duration))
                    if let count = details?.views {
                        stat("eye", T("переглядів"), count.formatted(.number.notation(.compactName)))
                    }
                    if let likes = comments?.likes {
                        stat("hand.thumbsup", T("лайків"), likes)
                    }
                    if let date = details?.published {
                        stat("calendar", T("опубліковано"), date)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    LabeledContent(T("Виконавець"), value: track.displayArtist)
                    if let album = track.album { LabeledContent(T("Альбом"), value: album) }
                    if let id = track.videoId {
                        if music.statsOn && !music.statsUnavailable {
                            let duration = (track.duration ?? player.duration) * 1000
                            let count = music.plays.lazy.filter {
                                $0.song == id && ($0.ms >= 30_000 || (duration > 0 && duration < 30_000 && Double($0.ms) >= 0.9 * duration))
                            }.count
                            LabeledContent(T("Статистика"), value: T("{0} прослуховувань", count))
                        }
                        if downloads.isDownloaded(id) {
                            Label(T("Завантажено"), systemImage: "checkmark.circle")
                        }
                    } else {
                        Text(T("Файл: {0}", track.fileName)).font(.footnote)
                    }
                }
                .padding().phoneGlass(radius: 18)
                if let id = track.videoId {
                    remoteInfo(id)
                }
            }.padding(.vertical, 4)
        }
        .task(id: attempt) {
            guard let id = track.videoId else { return }
            failed = false
            do {
                let result = try await PhoneTrackDetails.load(id)
                if !Task.isCancelled { details = result }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    @ViewBuilder private func remoteInfo(_ id: String) -> some View {
        if let details {
            if details.artist != nil || details.description != nil {
                VStack(alignment: .leading, spacing: 10) {
                    if let artist = details.artist { Text(artist).font(.headline) }
                    if let text = details.description {
                        Text(text).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(expanded ? nil : 5).textSelection(.enabled)
                        if text.count > 120 || text.filter({ $0 == "\n" }).count > 4 {
                            Button(expanded ? T("Сховати") : T("Більше")) { expanded.toggle() }
                                .font(.subheadline.bold())
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding().phoneGlass(radius: 18)
            }
        } else if failed {
            Button(T("Спробувати ще раз")) { attempt += 1 }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
        commentSection(id)
    }

    @ViewBuilder private func commentSection(_ id: String) -> some View {
        if requestedComments {
            HStack {
                Text(T("Коментарі")).font(.headline)
                Spacer()
                if let url = PhoneTrackDetails.comments(id) {
                    SwiftUI.Link(destination: url) { Label("YouTube", systemImage: "arrow.up.right.square") }
                }
            }
            if let comments {
                if comments.rows.isEmpty {
                    Text(T("Коментарів немає або їх вимкнено.")).font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(comments.rows.indices, id: \.self) { index in
                        let comment = comments.rows[index]
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(verbatim: comment.author).bold()
                                Text(verbatim: comment.published).foregroundStyle(.secondary)
                            }.font(.caption).lineLimit(1)
                            Text(verbatim: comment.text).font(.subheadline).textSelection(.enabled)
                        }.padding(.vertical, 4)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
                    .task {
                        let result = try? await PhoneSongComments.load(id)
                        guard !Task.isCancelled else { return }
                        comments = result ?? PhoneSongComments(rows: [], likes: nil)
                    }
            }
        } else {
            Button { requestedComments = true } label: {
                HStack {
                    Label(T("Коментарі") + " · YouTube", systemImage: "bubble.left.and.bubble.right")
                    Spacer()
                    Image(systemName: "chevron.down")
                }.padding().phoneGlass(radius: 18)
            }
        }
    }

    private func stat(_ icon: String, _ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: icon).foregroundStyle(palette.tint)
            Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.68)
            Text(label).foregroundStyle(.secondary).font(.caption).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        .phoneGlass(radius: 15)
    }
}

/// Read only the public metadata on demand. Local files never trigger an online lookup.
struct PhoneTrackDetails {
    let views: Int?
    let artist: String?
    let description: String?
    let published: String?

    init(_ response: JSONObj) {
        let video = response.o("videoDetails")
        views = video?.s("viewCount").flatMap(Int.init)
        artist = video?.s("author")
        description = video?.s("shortDescription")
        let metadata = response.o("microformat", "playerMicroformatRenderer")
        published = (metadata?.s("publishDate") ?? metadata?.s("uploadDate")).map { String($0.prefix(10)) }
    }

    static func load(_ id: String) async throws -> Self {
        let response = try await YTMusic.shared.post("player", ["videoId": id])
        return Self(response)
    }

    static func comments(_ id: String) -> URL? {
        var url = URLComponents(string: "https://www.youtube.com/watch")
        url?.queryItems = [URLQueryItem(name: "v", value: id)]
        url?.fragment = "comments"
        return url?.url
    }
}
