import AVKit
import SwiftUI

@available(iOS 26.0, *)
struct PlayerAccessory: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let open: () -> Void

    var body: some View {
        MiniPlayer(open: open, accessory: true, inline: placement == .inline)
    }
}

/// The bar above the tab bar while something is loaded.
struct MiniPlayer: View {
    @EnvironmentObject private var player: PlayerController
    let open: () -> Void
    var accessory = false
    var inline = false
    var palette = PhonePalette()
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var compact: Bool { phone && (inline || palette.compact) }

    var body: some View {
        if accessory {
            phoneContent.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else if phone {
            if palette.dense {
                phoneContent
                    .background(.regularMaterial)
                    .background(palette.base)
                    .overlay(alignment: .top) { progress }
            } else {
                phoneContent
                    .phoneGlass(radius: 20)
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
                    .padding(.horizontal, 10).padding(.vertical, 5)
            }
        } else {
            content.padding(.horizontal, 16).padding(.vertical, 8)
                .background(.bar).overlay(alignment: .top) { Divider() }
        }
    }

    private var phoneContent: some View {
        content
            .padding(.horizontal, accessory ? 2 : 10).padding(.vertical, accessory ? 0 : (compact ? 2 : 4))
            .buttonStyle(.plain)
            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                let delta = drag.translation
                if abs(delta.width) > abs(delta.height), abs(delta.width) > 45 {
                    if delta.width < 0 { player.next() } else { player.previous() }
                } else if delta.height < -40 { open() }
            })
    }

    private var progress: some View {
        MiniClock(clock: player.clock, duration: player.duration)
    }

    private var content: some View {
        HStack(spacing: phone ? 1 : 8) {
            Button(action: open) {
                HStack(spacing: inline ? 6 : 10) {
                    CoverView(track: player.current, size: compact ? 30 : 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.current?.displayTitle ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                        if !compact {
                            Text(player.isBuffering ? T("Буферизація…") : (player.current?.displayArtist ?? ""))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if phone && palette.dense && !inline {
                Button { player.previous() } label: {
                    Image(systemName: "backward.end.fill").font(.system(size: 19)).frame(width: 44, height: 44)
                }.accessibilityLabel(T("Попередня"))
            }
            PlayPauseButton(size: 22)
            Button { player.next() } label: { Image(systemName: phone && palette.dense ? "forward.end.fill" : "forward.fill").font(.system(size: 20)).frame(width: 44, height: 44) }
                .disabled(!player.hasNext)
                .accessibilityLabel(T("Наступна"))
        }
    }
}

/// Play/pause with a spinner while the player waits for data.
struct PlayPauseButton: View {
    @EnvironmentObject private var player: PlayerController
    let size: CGFloat

    var body: some View {
        Button { player.togglePlayPause() } label: {
            ZStack {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size))
                if player.isBuffering {
                    ProgressView().controlSize(.mini)
                        .offset(x: size * 0.72, y: -size * 0.65)
                        .accessibilityHidden(true)
                }
            }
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
    @State private var scrub: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showEq = false

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            PhonePlayer()
        } else {
            tablet
        }
    }

    private var tablet: some View {
        NavigationStack {
            tabletPlayer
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

    private var tabletPlayer: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            CoverView(track: player.current, size: 280)
                .shadow(radius: 12, y: 6)
            VStack(spacing: 6) {
                Text(player.current?.displayTitle ?? T("Нічого не відтворюється"))
                    .font(.title2.bold()).multilineTextAlignment(.center).lineLimit(2)
                Text(player.current?.displayArtist ?? "")
                    .font(.body).foregroundStyle(.secondary).lineLimit(1)
            }
            VStack(spacing: 4) {
                Slider(value: Binding(get: { min(scrub ?? player.position, upperBound) }, set: { scrub = $0 }),
                       in: 0...upperBound) { editing in
                    if !editing, let target = scrub {
                        player.seek(to: target)
                        scrub = nil
                    }
                }
                .disabled(player.current == nil)
                .accessibilityLabel(T("Позиція"))
                HStack {
                    Text(formatTime(scrub ?? player.position))
                    Spacer()
                    if player.isBuffering { Text(T("Буферизація…")) }
                    Spacer()
                    Text(formatTime(player.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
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
        .padding(24)
    }

    private var upperBound: Double { max(player.duration, 1) }
}

struct PhoneAudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = .secondaryLabel
        picker.activeTintColor = .systemBlue
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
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

private struct MiniClock: View {
    @ObservedObject var clock: PlaybackClock
    let duration: Double
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.primary)
                .frame(width: proxy.size.width * CGFloat(min(1, max(0, clock.position / max(1, duration)))))
        }.frame(height: 2).accessibilityHidden(true)
    }
}
