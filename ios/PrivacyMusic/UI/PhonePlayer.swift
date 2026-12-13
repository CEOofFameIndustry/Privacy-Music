import SwiftUI

/// The panels replace only the artwork. The scrubber and transport remain usable on every tab.
struct PhonePlayer: View {
    private enum Panel { case queue, lyrics, related, about }
    private enum Sheet: Identifiable {
        case actions(Track), credit(PlayerCredit), devices
        var id: String {
            switch self {
            case .actions(let track): return track.id
            case .credit(let target): return target.id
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
    @Environment(\.phoneLimited) private var limited
    @State private var artworkImage: UIImage?
    private struct Preview: Identifiable {
        let id = UUID()
        let title: String
        let image: UIImage
    }
    @State private var preview: Preview?
    @State private var lyricOffset = 0
    @Environment(\.dynamicTypeSize) private var textSize
    private var palette = PhonePalette()
    private var dense: Bool { palette.dense }
    @AppStorage("phone.offline") private var offline = false
    private var remote: Bool { player.current?.isRemote == true }
    private var canSuggest: Bool { remote && !offline }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                header
                if let track = player.current, let panel {
                    panelContents(panel, track: track)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 16)
                } else {
                    artwork
                }
                PhonePlayerTimeline(clock: player.clock)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, dense ? 20 : 26)
                    .id(player.current?.id)
                transport
                    .padding(.horizontal, dense ? 20 : 26)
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
            if path == nil, !PhonePolicy.offline, let thumbnail = track.thumbnail {
                path = await ImageCache.shared.load(thumbnail)
            }
            guard !Task.isCancelled, let path,
                  let image = await CoverMemory.picture("art:" + path.path, local: path, side: 1080),
                  !Task.isCancelled else { return }
            artworkImage = image
        }
        .onChange(of: player.current?.id) { _, _ in lyricOffset = 0 }
        .onChange(of: canSuggest) { _, online in
            if !online && panel == .related { panel = nil }
        }
        .fullScreenCover(item: $preview) { art in
            PhonePlayerArt(title: art.title, image: art.image)
        }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .actions(let track): PhonePlayerActions(track: track)
            case .credit(let target): PlayerCreditPage(credit: target)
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
                if palette.ambient && !solid && !limited, let image = artworkImage {
                    let side = max(proxy.size.width, proxy.size.height)
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 96, height: 96)
                        .blur(radius: 7 + palette.blur / 8)
                        .drawingGroup()
                        .scaleEffect(side / 80)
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
                PhonePlayerHeading(track: track, showCover: { show(nil) }, open: { sheet = .credit($0) })
                Button { dismiss() } label: { icon("chevron.down") }
                    .accessibilityLabel(T("Закрити"))
            }.padding(.horizontal, 16).padding(.vertical, 6)
        } else {
            HStack(spacing: 0) {
                Button { dismiss() } label: { icon("chevron.down") }.accessibilityLabel(T("Закрити"))
                devices
                Text(remote ? "YouTube Music" : T("На пристрої"))
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                    .frame(maxWidth: .infinity)
                PhoneSleepMenu()
                more
            }.padding(.horizontal, 12).padding(.vertical, 3)
        }
    }

    @ViewBuilder private func cover(_ side: CGFloat) -> some View {
        if let image = artworkImage {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
        } else {
            CoverView(track: nil, size: side)
        }
    }

    /// Give the title its intrinsic height and let only the artwork flex.
    private var artwork: some View {
        VStack(spacing: 12) {
            GeometryReader { box in
                let side = max(0, min(box.size.width, box.size.height))
                Button {
                    if let image = artworkImage, let track = player.current {
                        preview = Preview(title: track.displayTitle, image: image)
                    }
                } label: {
                    cover(side)
                        .shadow(color: .black.opacity(0.28), radius: 20, y: 10)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(phoneText("Збільшити обкладинку", "Zoom artwork"))
                .accessibilityHidden(artworkImage == nil)
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                    let delta = drag.translation
                    guard abs(delta.width) > abs(delta.height), abs(delta.width) > 50 else { return }
                    if delta.width < 0 { player.next() } else { player.previous() }
                })
                .position(x: box.size.width / 2, y: box.size.height / 2)
            }
            if let track = player.current {
                title(track).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, dense ? 20 : 26)
    }

    private func title(_ track: Track) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(track.displayTitle).font(.title3.bold()).lineLimit(2)
                PhonePlayerByline(track: track) { sheet = .credit($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let song = MusicLibrary.song(from: track) {
                PhonePlayerRating(song: song, negative: false)
            }
        }
    }

    @ViewBuilder private func panelContents(_ panel: Panel, track: Track) -> some View {
        switch panel {
        case .queue: PhonePlayerQueue { show(.related) }
        case .lyrics: PhonePlayerLyrics(clock: player.clock, tenths: $lyricOffset, track: track).id(track.id)
        case .related: PhonePlayerRelated(track: track).id(track.id)
        case .about: PhonePlayerInfo(track: track, open: { sheet = .credit($0) }).id(track.id)
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            shuffle
            Spacer(minLength: 0)
            Button { player.previous() } label: {
                icon(dense ? "backward.end.fill" : "backward.fill", size: 26)
            }.accessibilityLabel(T("Попередня"))
            Spacer(minLength: 0)
            PlayPauseButton(size: panel == nil ? 32 : 26)
                .foregroundStyle(palette.base).tint(palette.base)
                .background(Color.primary, in: Circle())
            Spacer(minLength: 0)
            Button { player.next() } label: {
                icon(dense ? "forward.end.fill" : "forward.fill", size: 26)
            }.disabled(!player.hasNext).accessibilityLabel(T("Наступна"))
            Spacer(minLength: 0)
            repeatButton
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            tab(.queue, T("Черга"), "list.bullet")
            if canSuggest { tab(.related, T("Схожі"), "music.note.list") }
            tab(.lyrics, T("Текст"), "quote.bubble")
            tab(.about, T("Про пісню"), "info.circle")
        }
        .padding(4)
        .phoneGlass(radius: 25)
    }

    private func tab(_ target: Panel, _ label: String, _ symbol: String) -> some View {
        let active = panel == target
        return Button { show(active ? nil : target) } label: {
            VStack(spacing: 3) {
                if !dense && textSize < .xxLarge { Image(systemName: symbol).font(.subheadline) }
                Text(label).font(.caption.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge).lineLimit(2)
                    .minimumScaleFactor(0.8).multilineTextAlignment(.center)
            }
            .foregroundStyle(active ? palette.base : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background { if active { RoundedRectangle(cornerRadius: 21).fill(.primary) } }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var devices: some View {
        Button { sheet = .devices } label: { icon("laptopcomputer.and.iphone") }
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

private struct PhonePlayerByline: View {
    let track: Track
    let open: (PlayerCredit) -> Void

    var body: some View {
        if let target = PlayerCredit(.artist, track: track) {
            Button { open(target) } label: {
                HStack(spacing: 5) {
                    Text(track.displayArtist).font(.subheadline.weight(.medium)).lineLimit(1)
                    Image(systemName: "chevron.forward").font(.caption2.bold()).accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(T("До виконавця: {0}", track.displayArtist))
            .accessibilityIdentifier("player.artist")
        } else {
            Text(track.displayArtist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct PhonePlayerHeading: View {
    let track: Track
    var showCover: (() -> Void)? = nil
    let open: (PlayerCredit) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let showCover {
                Button(action: showCover) { CoverView(track: track, size: 44) }
                    .accessibilityLabel(T("Зараз грає"))
            } else { CoverView(track: track, size: 44) }
            VStack(alignment: .leading, spacing: 0) {
                if let showCover {
                    Button(action: showCover) { Text(track.displayTitle).lineLimit(1) }
                        .accessibilityHint(T("Зараз грає"))
                } else { Text(track.displayTitle).lineLimit(1) }
                PhonePlayerByline(track: track, open: open)
            }.font(.subheadline.bold())
            Spacer(minLength: 0)
        }
    }
}

private struct PhonePlayerTimeline: View {
    @EnvironmentObject private var player: PlayerController
    @GestureState private var scrub: Double? = nil
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        let duration = max(0, player.duration)
        let position = min(duration, max(0, scrub ?? clock.position))
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let x = width * CGFloat(position / max(duration, 0.001))
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.22))
                    Capsule().fill(.primary).frame(width: x)
                    let diameter: CGFloat = scrub == nil ? 10 : 18
                    Circle().fill(.primary).frame(width: diameter, height: diameter)
                        .offset(x: min(width - diameter, max(0, x - diameter / 2)))
                }
                .frame(height: 6)
                .offset(y: -5)
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($scrub) { drag, value, _ in
                        value = Self.target(drag.location.x, width: width, duration: duration)
                    }
                    .onEnded { drag in
                        if duration > 0 { player.seek(to: Self.target(drag.location.x, width: width, duration: duration)) }
                    })
            }.frame(height: 40)
            HStack {
                Text(formatTime(position))
                Spacer()
                if player.isBuffering { Text(T("Буферизація…")).font(.caption).lineLimit(1) }
                Spacer()
                Text("−" + formatTime(duration - position))
            }.font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.72)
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
