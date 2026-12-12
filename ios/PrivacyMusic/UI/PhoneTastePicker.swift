import SwiftUI

struct PhoneTastePicker: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("phone.tasteComplete") private var complete = false
    @ObservedObject private var taste = PhoneTaste.shared
    @State private var choices: [TasteArtist] = []
    @State private var offered: [TasteArtist] = []
    @State private var latest: TasteArtist?
    @State private var query = ""
    @State private var results: [TasteArtist] = []
    @State private var searching = false
    @State private var failed = false
    @State private var showHidden = false
    @State private var restoring = Set<String>()
    @ScaledMetric private var cellWidth: CGFloat = 92
    var palette = PhonePalette()

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var displayed: [TasteArtist] {
        if term.isEmpty { return offered }
        let local = offered.filter { $0.name.localizedCaseInsensitiveContains(term) }
        return TasteArtist.unique(local + results)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                if !type.isAccessibilitySize { Label("Privacy Music", systemImage: "waveform").font(.headline) }
                Spacer()
                Button(complete ? T("Скасувати") : T("Пропустити")) { finish(save: false) }
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, 20)

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(T("Виконавці"), text: $query).autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel(T("Очистити"))
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            .phoneGlass(radius: 23).padding(.horizontal, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if term.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(T("Кого ви слухаєте?")).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                            Text(T("Виберіть виконавців для своїх міксів. Торкніться портрета, щоб побачити схожих."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else if searching {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if displayed.isEmpty {
                        if failed {
                            Text(T("Не вдалося завантажити")).foregroundStyle(.secondary)
                        } else {
                            ContentUnavailableView.search(text: term)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: min(cellWidth, 225)), spacing: 12)], spacing: 20) {
                        ForEach(displayed) { artist in
                            artistButton(artist)
                                .transition(.scale(scale: 0.86).combined(with: .opacity))
                        }
                    }
                    if !taste.hidden.isEmpty && term.isEmpty {
                        DisclosureGroup(isExpanded: $showHidden) {
                            ForEach(taste.hidden) { song in
                                Button {
                                    if restoring.contains(song.id) { restoring.remove(song.id) }
                                    else { restoring.insert(song.id) }
                                } label: {
                                    HStack {
                                        Text(song.title).lineLimit(1).strikethrough(restoring.contains(song.id))
                                        Spacer()
                                        Image(systemName: restoring.contains(song.id) ? "checkmark.circle.fill" : "arrow.uturn.backward.circle")
                                    }
                                    .frame(minHeight: 44)
                                }
                                .accessibilityLabel(T("Прибрати «Не цікавить»") + ", " + song.title)
                                .accessibilityAddTraits(restoring.contains(song.id) ? .isSelected : [])
                            }
                        } label: {
                            Label(T("Не цікавить"), systemImage: "hand.thumbsdown")
                        }
                        .padding().phoneGlass(radius: 16)
                    }
                }.padding(.horizontal, 18).padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)

            if let latest, term.isEmpty, !type.isAccessibilitySize {
                let neighbours = TasteArtist.neighbours(of: latest).filter { option in
                    !choices.contains { $0.matches(option) }
                }
                if !neighbours.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            Text(T("Схожі на {0}", latest.name)).font(.subheadline).foregroundStyle(.secondary)
                            ForEach(neighbours) { option in
                                Button {
                                    let new = offered.first { $0.matches(option) } ?? option
                                    choices.append(new)
                                    self.latest = new
                                    insert(TasteArtist.neighbours(of: new))
                                } label: {
                                    Label(option.name, systemImage: "plus").font(.subheadline.bold()).frame(minHeight: 44)
                                }.padding(.horizontal, 10).phoneGlass(radius: 22)
                            }
                        }.padding(.horizontal)
                    }.fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Text(T("Вибрано: {0}", choices.count)).font(.subheadline.bold())
                Spacer()
                Button(T("Готово")) { finish(save: true) }
                    .font(.headline).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .controlSize(.large).disabled(choices.isEmpty && !complete)
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
            .phoneGlass(radius: 28).padding(.horizontal, 12).padding(.bottom, 4)
        }
        .background {
            LinearGradient(colors: [palette.glow.opacity(0.19), .clear], startPoint: .topLeading, endPoint: .center)
                .background(palette.base).ignoresSafeArea()
        }
        .tint(palette.tint).preferredColorScheme(palette.mode)
        .onAppear { prepare() }
        .task(id: term) { await search(term) }
        .task(id: latest) {
            guard let choice = latest else { return }
            guard !PhonePolicy.offline, !PhonePolicy.energySaving,
                  let (verified, page) = try? await choice.confirmedPage(), !Task.isCancelled else { return }
            var artist = verified
            artist.thumbnail = artist.thumbnail ?? page.header?.thumbnail
            update(artist)
            let similar = TasteArtist.catalogue(page.shelves)
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                insert(similar)
            }
        }
    }

    private func artistButton(_ artist: TasteArtist) -> some View {
        let picked = choices.contains { $0.matches(artist) }
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                if picked {
                    choices.removeAll { $0.matches(artist) }
                    if latest?.matches(artist) == true { latest = nil }
                } else {
                    choices.append(artist)
                    if !term.isEmpty {
                        offered = TasteArtist.unique([artist] + offered)
                        query = ""
                    }
                    latest = artist
                    insert(TasteArtist.neighbours(of: artist))
                }
            }
        } label: {
            VStack(spacing: 8) {
                TastePortrait(artist: artist)
                    .overlay { if picked { Circle().stroke(palette.tint, lineWidth: 3) } }
                    .overlay(alignment: .bottomTrailing) {
                        if picked {
                            Image(systemName: "checkmark.circle.fill").font(.title2)
                                .symbolRenderingMode(.palette).foregroundStyle(palette.base, palette.tint)
                                .background(palette.base, in: Circle())
                        }
                    }
                    .padding(2)
                Text(artist.name).font(.subheadline.bold()).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel(artist.name)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .task(id: artist.id) {
            // Only visible seed cells need a lookup. Catalogue results already carry their own artwork.
            guard !PhonePolicy.offline, !PhonePolicy.energySaving, artist.browseID == nil else { return }
            if let index = offered.firstIndex(where: { $0.id == artist.id }) {
                // Let the first visible row load before the rest, and avoid requests after a quick skip.
                try? await Task.sleep(nanoseconds: UInt64(min(index / 3, 4) + 1) * 170_000_000)
            }
            guard !Task.isCancelled, latest?.id != artist.id else { return }
            let resolved = await artist.resolved()
            if !Task.isCancelled && resolved.browseID != nil { update(resolved) }
        }
    }

    private func prepare() {
        guard offered.isEmpty else { return }
        choices = taste.artists
        offered = TasteArtist.unique(choices + TasteArtist.seeds)
    }

    private func update(_ artist: TasteArtist) {
        if let i = offered.firstIndex(where: { $0.id == artist.id }) { offered[i] = artist }
        if let i = choices.firstIndex(where: { $0.id == artist.id }) { choices[i] = artist }
    }

    private func insert(_ artists: [TasteArtist]) {
        // Never move existing portraits while a second tap is in flight.
        offered = TasteArtist.unique(offered + artists)
    }

    private func search(_ text: String) async {
        results = []; failed = false; searching = !text.isEmpty
        guard searching, !PhonePolicy.offline else { searching = false; return }
        do {
            try await Task.sleep(nanoseconds: 350_000_000)
            let found = try await YTMusic.shared.search(text)
            guard !Task.isCancelled else { return }
            results = TasteArtist.catalogue(found, includeCredits: true)
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        searching = false
    }

    private func finish(save: Bool) {
        if save { taste.setArtists(choices, restoring: restoring) }
        complete = true
        dismiss()
    }
}

struct TastePortrait: View {
    let artist: TasteArtist
    var palette = PhonePalette()

    var body: some View {
        let offset = artist.id.utf8.reduce(0) { ($0 + Int($1)) % 14 }
        let color = Color(hue: (Double(offset) / 14 + palette.hue).truncatingRemainder(dividingBy: 1),
                          saturation: 0.60, brightness: 0.63)
        Circle().fill(LinearGradient(colors: [color, palette.ink], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                Text(artist.name.split(separator: " ").prefix(2).map { String($0.prefix(1)) }.joined())
                    .font(.title.bold()).foregroundStyle(.white)
                if let thumbnail = artist.thumbnail {
                    RemoteImage(url: YTParser.resize(thumbnail, 280), round: true)
                }
            }
            .aspectRatio(1, contentMode: .fit).contentShape(Circle())
            .accessibilityHidden(true)
    }
}
