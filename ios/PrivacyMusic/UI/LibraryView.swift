import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @State private var importing = false

    var body: some View {
        List {
            Section {
                NavigationLink { LikedSongsView() } label: {
                    Label(T("Сподобалися"), systemImage: "hand.thumbsup.fill")
                }
                NavigationLink { PlaylistsView() } label: {
                    Label(T("Плейлисти"), systemImage: "music.note.list")
                }
                NavigationLink { DownloadsView() } label: {
                    Label(T("Завантажено"), systemImage: "arrow.down.circle.fill")
                }
                NavigationLink { HistoryView() } label: {
                    Label(T("Історія"), systemImage: "clock.fill")
                }
                NavigationLink { StatsView() } label: {
                    Label(T("Статистика"), systemImage: "chart.bar.fill")
                }
                NavigationLink { QueueView() } label: {
                    Label(T("Черга"), systemImage: "list.bullet")
                }
            }
            if library.tracks.isEmpty {
                Section {
                    emptyState
                }
            }
            Section(T("Тестовий трек")) {
                TrackRow(track: Track.testTone, isCurrent: player.current?.id == Track.testToneID)
                    .contentShape(Rectangle())
                    .onTapGesture { player.play([Track.testTone], startAt: 0) }
            }
            if !library.tracks.isEmpty {
                Section(T("Пісні")) {
                    ForEach(Array(library.tracks.enumerated()), id: \.element.id) { i, track in
                        TrackRow(track: track, isCurrent: player.current?.id == track.id)
                            .contentShape(Rectangle())
                            .onTapGesture { player.play(library.tracks, startAt: i) }
                            .swipeActions(edge: .leading) {
                                Button(T("Відтворити наступним")) { player.playNext(track) }.tint(.indigo)
                                Button(T("Додати в чергу")) { player.enqueue(track) }.tint(.teal)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(T("Видалити"), role: .destructive) {
                                    player.forget(track)
                                    library.delete(track)
                                }
                            }
                    }
                }
            }
        }
        .navigationTitle(T("Медіатека"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { importing = true } label: { Label(T("Додати музику"), systemImage: "plus") }
                    .disabled(library.isImporting)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await library.importFiles(urls) }
            case .failure(let error): library.importErrors = [error.localizedDescription]
            }
        }
        .overlay {
            if library.isImporting {
                ProgressView(T("Імпорт…"))
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert(T("Не вдалося імпортувати"), isPresented: errorsShown) {
            Button(T("Закрити"), role: .cancel) {}
        } message: {
            Text(library.importErrors.joined(separator: "\n\n"))
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(T("Медіатека порожня"), systemImage: "music.note.house")
                .font(.headline)
            Text(T("Додайте музику із застосунку «Файли»: натисніть «Додати музику» і виберіть аудіофайли (MP3, M4A, AAC, WAV, AIFF, FLAC). Файли копіюються в пам'ять застосунку й нікуди не надсилаються."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(T("Щоб перевірити звук без інтернету, увімкніть тестовий трек нижче."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button { importing = true } label: { Label(T("Додати музику"), systemImage: "plus.circle.fill") }
                .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 8)
    }

    private var errorsShown: Binding<Bool> {
        Binding(get: { !library.importErrors.isEmpty }, set: { shown in if !shown { library.importErrors = [] } })
    }
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            CoverView(track: track, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.displayTitle)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                Text(track.displayArtist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let duration = track.duration {
                Text(formatTime(duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
