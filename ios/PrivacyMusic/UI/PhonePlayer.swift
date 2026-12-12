import SwiftUI

/// The panels replace only the artwork. The scrubber and transport remain usable on every tab.
struct PhonePlayer: View {
    private enum Panel { case queue, lyrics, related, about }
    private enum Sheet: Identifiable {
        case actions(Track), equalizer, devices
        var id: String {
            switch self {
            case .actions(let track): return track.id
            case .equalizer: return "eq"
            case .devices: return "devices"
            }
        }
    }

    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var panel: Panel?
    @State private var sheet: Sheet?
    @State private var artworkImage: UIImage?
    private var palette = PhonePalette()
    private var dense: Bool { palette.dense }
    private var remote: Bool { player.current?.isRemote == true }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                header
                if let track = player.current, let panel {
                    panelContents(panel, track: track)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 16)
                } else {
                    artwork(size: proxy.size)
                }
                PhonePlayerTimeline(dense: dense, compact: panel != nil)
                    .padding(.horizontal, dense ? 20 : 26)
                    .id(player.current?.id)
                transport
                    .padding(.horizontal, dense ? 14 : 26)
                    .padding(.vertical, panel == nil && !dense && proxy.size.height > 660 ? 18 : 4)
                tabs.padding(.horizontal, 12).padding(.bottom, 4)
            }
            .buttonStyle(.plain)
            .background { backdrop }
        }
        .presentationDragIndicator(.hidden)
        .preferredColorScheme(palette.mode)
        .task(id: player.current?.id) {
            artworkImage = nil
            guard let track = player.current else { return }
            var path = track.coverURL
            if path == nil, let thumbnail = track.thumbnail {
                path = await ImageCache.shared.load(thumbnail)
            }
            guard !Task.isCancelled, let path, let image = UIImage(contentsOfFile: path.path) else { return }
            artworkImage = image
        }
        .onChange(of: remote) { _, online in
            if !online && (panel == .lyrics || panel == .related) { panel = nil }
        }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .actions(let track): PhonePlayerActions(track: track)
            case .equalizer: EqualizerSheet()
            case .devices:
                NavigationStack {
                    DevicesView()
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                PhoneAudioRoutePicker().frame(width: 44, height: 44)
                                    .accessibilityLabel(T("Пристрій виводу звуку"))
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button(T("Готово")) { sheet = nil }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(item: Binding(get: { sheet == nil ? music.addToPlaylist : nil },
                             set: { music.addToPlaylist = $0 })) { pick in
            AddToPlaylistSheet(songs: pick.songs)
        }
    }

    private var backdrop: some View {
        GeometryReader { proxy in
            ZStack {
                palette.base
                if palette.ambient && !solid {
                    let side = max(proxy.size.width, proxy.size.height)
                    cover(side)
                        .blur(radius: 52 + palette.blur)
                        .opacity(palette.dark ? 0.65 : 0.37)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                    LinearGradient(colors: [palette.base.opacity(0.25), palette.base.opacity(0.1), palette.base.opacity(0.95)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }

    @ViewBuilder private var header: some View {
        if let track = player.current, panel != nil {
            HStack {
                Button { show(nil) } label: { PhonePlayerHeading(track: track) }.accessibilityHint(T("Зараз грає"))
                Button { dismiss() } label: { icon("chevron.down") }
                    .accessibilityLabel(T("Закрити"))
            }.padding(.horizontal, 16).padding(.vertical, 10)
        } else if dense {
            HStack(spacing: 0) {
                Button { dismiss() } label: { icon("chevron.down") }.accessibilityLabel(T("Закрити"))
                Spacer(minLength: 0)
                VStack(spacing: 3) {
                    Text(T("ВІДТВОРЕННЯ З")).font(.caption2).tracking(1).foregroundStyle(.secondary)
                    Text(remote ? "YouTube Music" : T("На пристрої")).font(.caption.weight(.semibold))
                }.lineLimit(1)
                Spacer(minLength: 0)
                devices
                more
            }.padding(.horizontal, 12).padding(.vertical, 3)
        } else {
            Button { dismiss() } label: {
                Capsule().fill(.secondary).frame(width: 42, height: 5)
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel(T("Закрити"))
        }
    }

    @ViewBuilder private func cover(_ side: CGFloat) -> some View {
        if let image = artworkImage {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
        } else {
            CoverView(track: player.current, size: side)
        }
    }

    private func artwork(size: CGSize) -> some View {
        let inset: CGFloat = dense ? 20 : 26
        return GeometryReader { box in
            let reserved: CGFloat = dense ? 143 : 94
            let side = max(112, min(size.width - inset * 2, box.size.height - reserved))
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: 8)
                    cover(side)
                        .shadow(color: .black.opacity(0.28), radius: 20, y: 10)
                        .id(player.current?.id)
                        .contentShape(Rectangle())
                        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                            let delta = drag.translation
                            guard abs(delta.width) > abs(delta.height), abs(delta.width) > 50 else { return }
                            if delta.width < 0 { player.next() } else { player.previous() }
                        })
                    Spacer(minLength: 14)
                    if let track = player.current {
                        title(track).frame(minHeight: 54)
                        if dense {
                            PhonePlayerChips(track: track)
                                .padding(.top, 6)
                        }
                    }
                }
                .padding(.horizontal, inset)
                .frame(maxWidth: .infinity, minHeight: box.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func title(_ track: Track) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(track.displayTitle).font(.title2.bold()).lineLimit(2)
                Text(track.displayArtist).font(.body).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let song = MusicLibrary.song(from: track) {
                PhonePlayerRating(song: song, negative: false)
                if dense { PhonePlayerRating(song: song, negative: true) }
            }
            if !dense { more.phoneGlass(radius: 22) }
        }
    }

    @ViewBuilder private func panelContents(_ panel: Panel, track: Track) -> some View {
        switch panel {
        case .queue: PhonePlayerQueue()
        case .lyrics: PhonePlayerLyrics(track: track).id(track.id)
        case .related: PhonePlayerRelated(track: track).id(track.id)
        case .about: PhonePlayerInfo(track: track).id(track.id)
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            if dense { shuffle }
            Spacer(minLength: 0)
            Button { player.previous() } label: {
                icon(dense ? "backward.end.fill" : "backward.fill", size: 26)
            }.accessibilityLabel(T("Попередня"))
            Spacer(minLength: 0)
            if dense {
                PlayPauseButton(size: 33)
                    .foregroundStyle(palette.base).tint(palette.base)
                    .background(.primary, in: Circle())
            } else {
                PlayPauseButton(size: panel == nil ? 35 : 28)
            }
            Spacer(minLength: 0)
            Button { player.next() } label: {
                icon(dense ? "forward.end.fill" : "forward.fill", size: 26)
            }.disabled(!player.hasNext).accessibilityLabel(T("Наступна"))
            Spacer(minLength: 0)
            if dense { repeatButton }
        }
    }

    @ViewBuilder private var tabs: some View {
        if dense {
            HStack(spacing: 0) {
                tab(.queue, T("Далі"), "list.bullet")
                if remote {
                    tab(.lyrics, T("Текст"), "quote.bubble")
                    tab(.related, T("Схожі"), "safari")
                }
                tab(.about, T("Про пісню"), "bubble.left")
                Button { sheet = .equalizer } label: { icon("slider.horizontal.3") }
                    .accessibilityLabel(T("Еквалайзер"))
            }
        } else {
            HStack(spacing: 0) {
                if remote { tab(.lyrics, T("Текст"), "quote.bubble") }
                if panel == nil { repeatButton.frame(maxWidth: .infinity) }
                tab(.about, T("Про пісню"), "bubble.left")
                if panel == nil {
                    PhoneSleepMenu().frame(maxWidth: .infinity)
                    devices.frame(maxWidth: .infinity)
                } else if remote {
                    tab(.related, T("Схожі"), "safari")
                }
                tab(.queue, T("Черга"), "list.bullet")
            }
            .padding(.horizontal, 4).padding(.vertical, 3)
            .phoneGlass(radius: 25)
        }
    }

    private func tab(_ target: Panel, _ label: String, _ symbol: String) -> some View {
        let active = panel == target
        return Button { show(active ? nil : target) } label: {
            Group {
                if dense {
                    Text(label.uppercased()).font(.caption.bold()).lineLimit(2).minimumScaleFactor(0.78)
                } else {
                    Image(systemName: symbol).font(.title3)
                }
            }
            .foregroundStyle(active ? palette.base : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background { if active { Capsule().fill(.primary) } }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var devices: some View {
        Button { sheet = .devices } label: { icon("airplayaudio") }
            .accessibilityLabel(T("Пристрої поруч"))
    }

    private var more: some View {
        Button { if let track = player.current { sheet = .actions(track) } } label: {
            icon("ellipsis").rotationEffect(.degrees(dense ? 90 : 0))
        }.accessibilityLabel(T("Додатково"))
    }

    private var repeatButton: some View {
        Button { player.cycleRepeat() } label: {
            icon(player.repeatMode == .one ? "repeat.1" : "repeat")
                .foregroundStyle(player.repeatMode == .off ? Color.primary : palette.tint)
                .background(Color.primary.opacity(player.repeatMode == .off ? 0 : 0.15), in: Circle())
        }
        .accessibilityLabel(player.repeatMode == .one ? T("Повторювати цей трек") : player.repeatMode == .all ? T("Повторювати чергу / плейлист") : T("Повтор вимкнено"))
    }

    private var shuffle: some View {
        Button { player.toggleShuffle() } label: {
            icon("shuffle").foregroundStyle(player.shuffled ? palette.tint : Color.primary)
                .background(Color.primary.opacity(player.shuffled ? 0.15 : 0), in: Circle())
        }.disabled(player.queue.count < 2)
        .accessibilityLabel(player.shuffled ? T("Перемішування увімкнено") : T("Перемішування вимкнено"))
    }

    private func icon(_ symbol: String, size: CGFloat = 20) -> some View {
        Image(systemName: symbol).font(.system(size: size, weight: .medium))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func show(_ next: Panel?) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { panel = next }
    }
}

struct PhonePlayerHeading: View {
    let track: Track
    var body: some View {
        HStack(spacing: 12) {
            CoverView(track: track, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.displayTitle).font(.headline)
                Text([track.displayArtist, track.album].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary).font(.subheadline)
            }.lineLimit(1)
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
    }
}

private struct PhonePlayerTimeline: View {
    @EnvironmentObject private var player: PlayerController
    @GestureState private var scrub: Double? = nil
    let dense: Bool
    let compact: Bool

    var body: some View {
        let duration = max(0, player.duration)
        let position = min(duration, max(0, scrub ?? player.position))
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let x = width * CGFloat(position / max(duration, 0.001))
                let thick = dense && !compact
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.22))
                    Capsule().fill(.primary).frame(width: x)
                    if thick || scrub != nil {
                        Capsule().fill(.primary).frame(width: 5, height: thick ? 34 : 22)
                            .offset(x: min(width - 5, max(0, x - 2.5)))
                    }
                }
                .frame(height: thick ? 14 : 6)
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($scrub) { drag, value, _ in
                        value = Self.target(drag.location.x, width: width, duration: duration)
                    }
                    .onEnded { drag in
                        if duration > 0 { player.seek(to: Self.target(drag.location.x, width: width, duration: duration)) }
                    })
            }.frame(height: 44)
            HStack {
                Text(formatTime(position))
                Spacer()
                if player.isBuffering { Text(T("Буферизація…")) }
                Spacer()
                Text("−" + formatTime(duration - position))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(T("Позиція"))
        .accessibilityValue(formatTime(position) + " / " + formatTime(duration))
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            player.seek(to: min(duration, max(0, position + (direction == .increment ? 10 : -10))))
        }
    }

    private static func target(_ x: CGFloat, width: CGFloat, duration: Double) -> Double {
        min(1, max(0, Double(x / width))) * duration
    }
}
