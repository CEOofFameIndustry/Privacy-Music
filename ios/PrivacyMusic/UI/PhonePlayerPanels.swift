import SwiftUI

struct PhonePlayerQueue: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var editing = EditMode.inactive
    let showSuggestions: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if player.current?.isRemote == true && !PhonePolicy.offline {
                    Button(action: showSuggestions) {
                        Label(phoneText("Пропозиції", "Suggestions"), systemImage: "sparkles")
                            .font(.subheadline.bold()).lineLimit(1).frame(minHeight: 44)
                    }
                } else {
                    Text(T("Черга")).font(.headline)
                }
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
                Button(editing.isEditing ? T("Готово") : T("Змінити")) {
                    editing = editing.isEditing ? .inactive : .active
                }.font(.subheadline).frame(minHeight: 44)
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
                .onChange(of: player.index) { _, index in
                    if !editing.isEditing { proxy.scrollTo(index, anchor: .center) }
                }
            }
        }
        .environment(\.editMode, $editing)
    }
}

/// Preserve radio ranking within each group. Refresh favours unseen alternatives.
enum PhoneQueueChoices {
    static func select(_ songs: [Song], excluding: Set<String>, previous: Set<String>) -> [Song] {
        var seen = excluding
        let choices = songs.filter { !$0.id.isEmpty && !$0.isVideo && seen.insert($0.id).inserted }
        return choices.filter { !previous.contains($0.id) } + choices.filter { previous.contains($0.id) }
    }
}

struct PhonePlayerRelated: View {
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var taste = PhoneTaste.shared
    let track: Track
    @State private var songs: [Song] = []
    @State private var previous = Set<String>()
    @State private var continuation: String?
    @State private var consumed = Set<String>()
    @State private var loading = false
    @State private var failed = false
    @State private var refresh = 0

    var body: some View {
        let excluded = Set(player.queue.compactMap(\.videoId)).union(taste.hidden.map(\.id))
        let choices = PhoneQueueChoices.select(songs, excluding: excluded, previous: previous)
        VStack(spacing: 0) {
            HStack {
                Text(phoneText("Пропозиції для черги", "Queue suggestions")).font(.headline)
                Spacer()
                Button { refresh += 1 } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }.accessibilityLabel(T("Оновити")).disabled(loading)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        Color.clear.frame(height: 1).id("top")
                        ForEach(choices) { song in
                            HStack {
                                Button {
                                    player.playNext(song.track)
                                    player.jump(to: player.index + 1)
                                } label: { SongRow(song: song) }
                                Button { player.enqueue(song.track) } label: {
                                    Image(systemName: "plus.circle").font(.title2).frame(width: 44, height: 44)
                                }.accessibilityLabel(T("Додати в чергу") + " · " + song.title)
                            }
                        }
                        if failed {
                            Button(T("Спробувати ще раз")) {
                                Task { await load(token: continuation) }
                            }.frame(minHeight: 44)
                        } else if let token = continuation {
                            ProgressView().padding().task(id: token) { await load(token: token) }
                        } else if loading {
                            ProgressView().padding()
                        } else if choices.isEmpty {
                            Text(T("Схожих пісень не знайдено.")).foregroundStyle(.secondary)
                        }
                    }
                }
                .onChange(of: refresh) { _, _ in proxy.scrollTo("top", anchor: .top) }
            }
        }
        .task(id: refresh) { await load(token: continuation, replacing: true) }
    }

    @MainActor private func load(token: String?, replacing: Bool = false) async {
        guard !loading, !PhonePolicy.offline, let id = track.videoId else { return }
        loading = true
        failed = false
        defer { loading = false }
        do {
            let page: (songs: [Song], continuation: String?)
            if let token {
                page = try await YTMusic.shared.queueContinuation(token)
            } else {
                page = try await YTMusic.shared.queue(videoId: id, playlistId: "RDAMVM" + id)
            }
            try Task.checkCancellation()
            if let token { consumed.insert(token) } else { consumed.removeAll() }
            if replacing && !page.songs.isEmpty {
                previous = Set(songs.map(\.id))
                songs = page.songs
            } else {
                songs += page.songs
            }
            continuation = page.songs.isEmpty ? nil : page.continuation.flatMap { consumed.contains($0) ? nil : $0 }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct PhonePlayerInfo: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @State private var details: PhoneTrackDetails?
    @State private var credits: Song?
    @State private var albumYear: String?
    private var artist: String {
        if let name = track.artist, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        if let names = credits?.artistText, !names.isEmpty { return names }
        return details?.artist ?? track.displayArtist
    }
    @State private var expanded = false
    @State private var comments: PhoneSongComments?
    @State private var requestedComments = false
    @State private var failed = false
    @State private var attempt = 0
    let track: Track
    let open: (PlayerCredit) -> Void
    @Environment(\.dynamicTypeSize) private var type
    var palette = PhonePalette()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 240 : 132))], spacing: 8) {
                    stat("clock", T("Тривалість"), formatTime(player.duration))
                    if let count = details?.views {
                        stat("eye", T("переглядів"), count.formatted(.number.notation(.compactName)))
                    }
                    if let likes = comments?.likes {
                        stat("heart", T("лайків"), likes)
                    }
                    if let date = details?.published {
                        stat("calendar", T("опубліковано"), date)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    field(T("Виконавець"), artist,
                          link: PlayerCredit(.artist, track: track, credits: credits, fallbackArtist: details?.artist))
                    if let album = track.album ?? credits?.album?.name {
                        field(T("Альбом"), album, link: PlayerCredit(.album, track: track, credits: credits))
                    }
                    if let albumYear = albumYear ?? track.year.map({ String($0) }) { field(phoneText("Рік виходу альбому", "Album release year"), albumYear) }
                    if let id = track.videoId {
                        if music.statsOn && !music.statsUnavailable {
                            let duration = (track.duration ?? player.duration) * 1000
                            let count = music.plays.lazy.filter {
                                $0.song == id && ($0.ms >= 30_000 || (duration > 0 && duration < 30_000 && Double($0.ms) >= 0.9 * duration))
                            }.count
                            field(phoneText("Кількість прослуховувань", "Play count"), count.formatted())
                        }
                        if downloads.isDownloaded(id) {
                            Label(T("Завантажено"), systemImage: "checkmark.circle")
                        }
                    } else {
                        Text(T("Файл: {0}", track.fileName)).font(.footnote)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                if let id = track.videoId, !PhonePolicy.offline {
                    remoteInfo(id)
                }
            }.padding(.vertical, 4)
        }
        .task(id: track.id) {
            guard !PhonePolicy.offline, let id = track.videoId else { return }
            if track.album == nil || track.artist == nil {
                let matches = try? await YTMusic.shared.songs(ids: [id])
                guard !Task.isCancelled else { return }
                credits = matches?.first
            }
            if track.year == nil, let albumID = track.albumID ?? credits?.album?.id,
               let album = try? await YTMusic.shared.browse(albumID), !Task.isCancelled,
               let header = album.header {
                albumYear = PhoneTrackDetails.year(in: header.subtitle)
            }
        }
        .task(id: attempt) {
            guard !PhonePolicy.offline, let id = track.videoId else { return }
            failed = false
            do {
                let result = try await PhoneTrackDetails.load(id)
                if !Task.isCancelled { details = result }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    @ViewBuilder private func field(_ label: String, _ value: String, link: PlayerCredit? = nil) -> some View {
        if let link {
            Button { open(link) } label: {
                HStack(spacing: 6) {
                    fieldText(label, value)
                    Image(systemName: "chevron.forward").font(.caption.bold())
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label + ", " + value)
            .accessibilityIdentifier(link.kind == .artist ? "player.info.artist" : "player.info.album")
        } else {
            fieldText(label, value).textSelection(.enabled).padding(.vertical, 5)
        }
    }

    private func fieldText(_ label: String, _ value: String) -> some View {
        let stacked = VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.medium))
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        return Group {
            if type.isAccessibilitySize { stacked }
            else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        Text(label).font(.footnote).foregroundStyle(.secondary).fixedSize()
                        Spacer(minLength: 0)
                        Text(value).font(.subheadline.weight(.medium)).fixedSize()
                    }
                    stacked
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func remoteInfo(_ id: String) -> some View {
        if let details {
            if let text = details.description, !text.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(expanded ? nil : 5).textSelection(.enabled)
                    if text.count > 120 || text.filter({ $0 == "\n" }).count > 4 {
                        Button(expanded ? T("Сховати") : T("Більше")) { expanded.toggle() }
                            .font(.subheadline.bold())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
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
        VStack(alignment: .leading, spacing: 3) {
            Label(value, systemImage: icon).font(.subheadline.bold())
                .foregroundStyle(.primary, palette.tint)
            Text(label).foregroundStyle(.secondary).font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .combine)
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

    static func year(in subtitle: String) -> String? {
        subtitle.components(separatedBy: "•").last?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .firstMatch(#"^((?:19|20)[0-9]{2})$"#)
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
