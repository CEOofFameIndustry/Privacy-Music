import AVKit
import SwiftUI

/// The bar above the tab bar while something is loaded.
struct MiniPlayer: View {
    @EnvironmentObject private var player: PlayerController
    let open: () -> Void
    private var palette = PhonePalette()
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var compact: Bool { phone && palette.compact }

    var body: some View {
        if phone {
            content
                .padding(.horizontal, 12).padding(.vertical, compact ? 2 : 8)
                .background(.regularMaterial)
                .background(palette.bright.opacity(0.25))
                .overlay(alignment: .bottom) {
                    GeometryReader { proxy in
                        Capsule().fill(palette.tint)
                            .frame(width: proxy.size.width * min(1, max(0, player.position / max(1, player.duration))))
                    }.frame(height: 3)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
                .padding(.horizontal, 10).padding(.vertical, 5)
        } else {
            content.padding(.horizontal, 16).padding(.vertical, 8)
                .background(.bar).overlay(alignment: .top) { Divider() }
        }
    }

    private var content: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 12) {
                    CoverView(track: player.current, size: compact ? 32 : 40)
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
            PlayPauseButton(size: 22)
            Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 20)).frame(width: 44, height: 44) }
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
                if player.isBuffering {
                    ProgressView()
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size))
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
        NavigationStack {
            Group {
                if UIDevice.current.userInterfaceIdiom == .phone { phonePlayer }
                else { tabletPlayer }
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

    private var palette = PhonePalette()

    private var phonePlayer: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 660
            let side = max(128, min(proxy.size.width - 64, proxy.size.height - (compact ? 340 : 382), 375))
            ScrollView(showsIndicators: false) {
                VStack(spacing: compact ? 12 : 20) {
                    Spacer(minLength: 0)
                    CoverView(track: player.current, size: side)
                        .overlay { RoundedRectangle(cornerRadius: side * 0.12, style: .continuous).stroke(.white.opacity(0.16)) }
                        .shadow(color: .black.opacity(0.25), radius: 18, y: 10)
                        .id(player.index).transition(.opacity)
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(player.current?.displayTitle ?? T("Нічого не відтворюється"))
                                .font(.system(.title2, design: .rounded, weight: .bold)).lineLimit(2)
                            Text(player.current?.displayArtist ?? "")
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if let song = player.current.flatMap(MusicLibrary.song(from:)) {
                            Button { music.toggleLike(song) } label: {
                                Image(systemName: music.isLiked(song.id) ? "heart.fill" : "heart")
                                    .font(.title2).frame(width: 44, height: 44)
                            }.accessibilityLabel(music.isLiked(song.id) ? T("Прибрати лайк") : T("Подобається"))
                        }
                    }
                    timeline
                    transport
                    actions
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .frame(minHeight: max(0, proxy.size.height - 8))
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            ZStack {
                Color(uiColor: .systemBackground)
                if palette.ambient {
                    CoverView(track: player.current, size: 460)
                        .blur(radius: 68).opacity(0.29).offset(y: -180)
                    LinearGradient(colors: [palette.bright.opacity(0.14), .clear, Color(uiColor: .systemBackground)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }.ignoresSafeArea().allowsHitTesting(false)
        }
        .navigationTitle(T("Зараз грає"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onChange(of: player.current?.id) { _, _ in scrub = nil }
        .onChange(of: player.index) { _, _ in scrub = nil }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if let song = player.current.flatMap(MusicLibrary.song(from:)) {
                        Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: {
                            Label(T("Додати до плейлиста"), systemImage: "text.badge.plus")
                        }
                        Button { Downloads.shared.download([song]) } label: {
                            Label(T("Завантажити"), systemImage: "arrow.down.circle")
                        }
                    }
                    Button { showEq = true } label: { Label(T("Еквалайзер"), systemImage: "slider.vertical.3") }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel(T("Налаштування"))
            }
        }
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            Slider(value: Binding(get: { min(scrub ?? player.position, upperBound) }, set: { scrub = $0 }),
                   in: 0...upperBound) { editing in
                if !editing, let target = scrub { player.seek(to: target); scrub = nil }
            }
            .disabled(player.duration <= 0)
            .accessibilityLabel(T("Позиція"))
            HStack {
                Text(formatTime(scrub ?? player.position))
                Spacer()
                if player.isBuffering { Text(T("Буферизація…")) }
                Spacer()
                Text(formatTime(player.duration))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        HStack {
            Spacer()
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").frame(width: 54, height: 54)
            }.accessibilityLabel(T("Попередня"))
            Spacer()
            PlayPauseButton(size: 34).foregroundStyle(Color(uiColor: .systemBackground))
                .background(.primary, in: Circle()).shadow(color: .black.opacity(0.15), radius: 10, y: 5)
            Spacer()
            Button { player.next() } label: {
                Image(systemName: "forward.fill").frame(width: 54, height: 54)
            }.disabled(!player.hasNext).accessibilityLabel(T("Наступна"))
            Spacer()
        }.font(.title).buttonStyle(.plain)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .foregroundStyle(player.repeatMode == .off ? Color.secondary : palette.tint)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .accessibilityLabel(player.repeatMode == .one ? T("Повторювати цей трек") : player.repeatMode == .all ? T("Повторювати чергу / плейлист") : T("Повтор вимкнено"))
            if player.current?.isRemote == true {
                Button { showLyrics = true } label: {
                    Image(systemName: "quote.bubble").frame(maxWidth: .infinity, minHeight: 48)
                }.accessibilityLabel(T("Текст"))
            }
            PhoneAudioRoutePicker().frame(width: 44, height: 44).frame(maxWidth: .infinity)
            Button { showEq = true } label: {
                Image(systemName: "slider.vertical.3").frame(maxWidth: .infinity, minHeight: 48)
            }.accessibilityLabel(T("Еквалайзер"))
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet").frame(maxWidth: .infinity, minHeight: 48)
            }.accessibilityLabel(T("Черга"))
        }
        .font(.title3.weight(.medium)).buttonStyle(.plain)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(.thinMaterial, in: Capsule())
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

private struct PhoneAudioRoutePicker: UIViewRepresentable {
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
