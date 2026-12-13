import SwiftUI

@available(iOS 26.0, *)
struct PlayerAccessory: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let open: () -> Void

    var body: some View {
        MiniPlayer(open: open, inline: placement == .inline, accessory: true)
    }
}

/// The bar above the tab bar while something is loaded.
struct MiniPlayer: View {
    @EnvironmentObject private var player: PlayerController
    let open: () -> Void
    var inline = false
    var accessory = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: inline ? 4 : 10) {
            Button(action: open) {
                HStack(spacing: 12) {
                    CoverView(track: player.current, size: inline ? 30 : 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.current?.displayTitle ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                        if !inline && !typeSize.isAccessibilitySize {
                            Text(player.loadingLabel ?? player.current?.displayArtist ?? "")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            PlayPauseButton(size: 22)
            if !inline && !typeSize.isAccessibilitySize && player.hasNext {
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 20)).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(T("Наступна"))
            }
        }
        .padding(.horizontal, inline ? 4 : 12)
        .padding(.vertical, accessory ? 0 : 6)
    }
}

/// Keep Pause visible during resolution, initial seek and buffering.
struct PlayPauseButton: View {
    @EnvironmentObject private var player: PlayerController
    let size: CGFloat

    var body: some View {
        Button { player.togglePlayPause() } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: size))
            .frame(width: size * 2, height: size * 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(player.isPlaying ? T("Пауза") : T("Відтворити"))
    }
}

struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showEq = false

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: geometry.size.height < 680 ? 16 : 24) {
                        Spacer(minLength: 0)
                        CoverView(track: player.current, size: max(80, min(340, geometry.size.width - 56, geometry.size.height * 0.4)))
                            .shadow(radius: 12, y: 6)
                        VStack(spacing: 6) {
                            Text(player.current?.displayTitle ?? T("Нічого не відтворюється"))
                                .font(.title2.bold()).multilineTextAlignment(.center).lineLimit(2)
                            Text(player.current?.displayArtist ?? "")
                                .font(.body).foregroundStyle(.secondary).lineLimit(1)
                        }
                        PlaybackSlider(progress: player.progress).id(player.loadGeneration)
                        HStack(spacing: 44) {
                            Button { player.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 30)) }
                                .accessibilityLabel(T("Попередня"))
                            PlayPauseButton(size: 40)
                            Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 30)) }
                                .disabled(!player.hasNext)
                                .accessibilityLabel(T("Наступна"))
                        }
                        HStack(spacing: 40) {
                            // Like (YouTube Music songs), repeat (off → the whole queue → this track), the queue.
                            if let song = player.current.flatMap(MusicLibrary.song(from:)) {
                                Button { music.toggleLike(song) } label: {
                                    Image(systemName: music.isLiked(song.id) ? "hand.thumbsup.fill" : "hand.thumbsup").font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(music.isLiked(song.id) ? Color.accentColor : Color.secondary)
                                }
                                .accessibilityLabel(T("Подобається"))
                            }
                            Button { player.cycleRepeat() } label: {
                                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(player.repeatMode == .off ? Color.secondary : Color.accentColor)
                            }
                            .accessibilityLabel(player.repeatMode == .one ? T("Повторювати цей трек") : player.repeatMode == .all ? T("Повторювати чергу / плейлист") : T("Повтор вимкнено"))
                            Button { showQueue = true } label: {
                                Image(systemName: "list.bullet").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.secondary)
                            }
                            .accessibilityLabel(T("Черга"))
                        }
                        HStack(spacing: 40) {
                            if player.current?.isRemote == true {
                                Button { showLyrics = true } label: {
                                    Image(systemName: "quote.bubble").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.secondary)
                                }
                                .accessibilityLabel(T("Текст"))
                                if let song = player.current.flatMap(MusicLibrary.song(from:)) {
                                    Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: {
                                        Image(systemName: "text.badge.plus").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.secondary)
                                    }
                                    .accessibilityLabel(T("Додати до плейлиста"))
                                }
                            }
                            Button { showEq = true } label: {
                                Image(systemName: "slider.vertical.3").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.secondary)
                            }
                            .accessibilityLabel(T("Еквалайзер"))
                        }
                        .buttonStyle(.plain)
                        .disabled(player.current == nil)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
            }
            .sheet(isPresented: $showQueue) { NavigationStack { QueueView() } }
            .sheet(isPresented: $showLyrics) { if let t = player.current { LyricsSheet(track: t) } }
            .sheet(isPresented: $showEq) { EqualizerSheet() }
            .sheet(item: $music.addToPlaylist) { pick in AddToPlaylistSheet(songs: pick.songs) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }
                        .accessibilityLabel(T("Закрити"))
                }
            }
        }
    }

}

private struct PlaybackSlider: View {
    @EnvironmentObject private var player: PlayerController
    @ObservedObject var progress: PlayerController.Progress
    @State private var scrub: Double?
    private var upperBound: Double { player.duration.isFinite ? max(player.duration, 1) : 1 }

    var body: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(get: { min(scrub ?? progress.seconds, upperBound) }, set: { scrub = $0 }),
                   in: 0...upperBound) { editing in
                if !editing, let target = scrub {
                    player.seek(to: target)
                    scrub = nil
                }
            }
            .disabled(player.current == nil)
            .accessibilityLabel(T("Позиція"))
            HStack {
                Text(formatTime(scrub ?? progress.seconds))
                Spacer()
                if let label = player.loadingLabel { Text(label) }
                Spacer()
                Text(formatTime(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

struct QueueView: View {
    @EnvironmentObject private var player: PlayerController

    var body: some View {
        Group {
            if player.queue.isEmpty {
                ContentUnavailableView(T("Черга порожня"), systemImage: "list.bullet",
                                       description: Text(T("Торкніться пісні в медіатеці, щоб почати відтворення.")))
            } else {
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { i, track in
                        TrackRow(track: track, isCurrent: i == player.index)
                            .contentShape(Rectangle())
                            .onTapGesture { player.jump(to: i) }
                            .deleteDisabled(i == player.index)
                    }
                    .onDelete { player.remove(at: $0) }
                    .onMove { player.move(from: $0, to: $1) }
                }
                .toolbar { EditButton() }
            }
        }
        .navigationTitle(T("Черга"))
    }
}
