import SwiftUI

/// Capture the tapped track rather than consulting the live queue after an async lookup.
struct PlayerCredit: Identifiable {
    enum Kind { case artist, album }
    let kind: Kind
    let name: String
    let channel: String?
    let track: Track
    var id: String { track.id + (kind == .artist ? ":artist" : ":album") }
    var artist: TasteArtist { TasteArtist(name: name, browseID: channel) }

    init?(_ kind: Kind, track: Track, credits: Song? = nil, fallbackArtist: String? = nil) {
        let source = credits?.id == track.videoId ? credits : nil
        let ref = kind == .artist ? source?.artists.first : source?.album
        let label = kind == .artist ? track.artist : track.album
        let storedID = kind == .artist ? track.artistID : track.albumID
        let cleaned = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidate = ref?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let joined = kind == .artist && source?.artistText == cleaned
        let same = candidate.caseInsensitiveCompare(cleaned) == .orderedSame
        if !candidate.isEmpty && (cleaned.isEmpty || same || joined) {
            name = candidate
            channel = ref?.id ?? storedID
        } else {
            let fallback = kind == .artist ? fallbackArtist?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            name = cleaned.isEmpty ? (fallback ?? "") : cleaned
            channel = storedID
        }
        guard !name.isEmpty else { return nil }
        self.kind = kind
        self.track = track
    }

    func useLocal(offline: Bool) -> Bool { offline || !track.isRemote }

    func matches(_ item: Track) -> Bool {
        if let channel, let other = kind == .album ? item.albumID : item.artistID { return other == channel }
        if kind == .album && item.artist?.lowercased() != track.artist?.lowercased() { return false }
        let label = kind == .artist ? item.artist : item.album
        return label?.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame
    }
}

/// Present above the player so dismissal returns to the same panel and playback is untouched.
struct PlayerCreditPage: View {
    let credit: PlayerCredit
    @AppStorage("phone.offline") private var offline = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var resolved: PlayerCredit?
    @State private var checked = false
    private var needsCredit: Bool {
        credit.kind == .artist ? credit.name.contains(",") : credit.channel == nil
    }

    var body: some View {
        NavigationStack {
            Group {
                if credit.useLocal(offline: offline) {
                    localTracks
                } else if !checked && needsCredit {
                    ProgressView()
                } else if credit.kind == .artist {
                    let artist = (resolved ?? credit).artist
                    BrowsePageView(browseId: artist.browseID ?? "", expectedArtist: artist)
                } else if let album = (resolved ?? credit).channel {
                    BrowsePageView(browseId: album)
                } else {
                    localTracks
                }
            }
            .phoneSurface()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(T("Готово")) { dismiss() }
                }
            }
            .musicDestinations()
        }
        .presentationDetents([.large])
        .task(id: offline) {
            // A joined credit cannot safely be split by a comma (e.g. Tyler, The Creator).
            guard !credit.useLocal(offline: offline), needsCredit, !checked,
                  let id = credit.track.videoId else { return }
            let entry = try? await YTMusic.shared.songs(ids: [id]).first
            guard !Task.isCancelled else { return }
            resolved = PlayerCredit(credit.kind, track: credit.track, credits: entry)
            checked = true
        }
        .sheet(item: $music.addToPlaylist) { pick in AddToPlaylistSheet(songs: pick.songs) }
    }

    private var localTracks: some View {
        var tracks = library.tracks.filter(credit.matches)
        tracks += downloads.songs.map(\.track).filter(credit.matches)
        if !tracks.contains(where: { $0.id == credit.track.id }) { tracks.insert(credit.track, at: 0) }
        let items = tracks
        return List {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, track in
                Button {
                    player.play(items, startAt: index)
                    dismiss()
                } label: { TrackRow(track: track, isCurrent: player.current?.id == track.id) }
                .buttonStyle(.plain)
            }
        }.navigationTitle(credit.name)
    }
}
