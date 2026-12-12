import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @State private var importing = false
    @State private var namingPlaylist = false
    @State private var importingPlaylist = false

    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                phoneLibrary.listStyle(.insetGrouped)
            } else {
                tabletLibrary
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

    private var palette = PhonePalette()

    private var phoneLibrary: some View {
        List {
            Section {
                NavigationLink { PlaylistsView() } label: {
                    Label(T("Усі плейлисти"), systemImage: "music.note.list")
                }
                PlaylistActionButtons(create: { namingPlaylist = true }, importPlaylist: { importingPlaylist = true })
            } header: {
                sectionTitle(T("Плейлисти"))
            }
            Section {
                likedLink
                downloadsLink
            } header: {
                sectionTitle(T("Колекція"))
            }
            Section {
                historyLink
                statisticsLink
                queueLink
            } header: {
                sectionTitle(T("Відтворення"))
            }
            Section {
                if library.tracks.isEmpty { emptyState }
                importedTracks
                testTrack
            } header: {
                sectionTitle(T("На цьому пристрої"))
            }
        }
        .scrollContentBackground(.hidden)
        .background {
            LinearGradient(colors: [palette.bright.opacity(0.18), Color(uiColor: .systemGroupedBackground)],
                           startPoint: .topLeading, endPoint: .center).ignoresSafeArea()
        }
        .modifier(PlaylistActionPresentation(naming: $namingPlaylist, importing: $importingPlaylist))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .foregroundStyle(.primary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    private var tabletLibrary: some View {
        List {
            Section {
                likedLink
                NavigationLink { PlaylistsView() } label: {
                    Label(T("Плейлисти"), systemImage: "music.note.list")
                }
                downloadsLink
                historyLink
                statisticsLink
                queueLink
            }
            if library.tracks.isEmpty {
                Section {
                    emptyState
                }
            }
            Section(T("Тестовий трек")) { testTrack }
            if !library.tracks.isEmpty {
                Section(T("Пісні")) { importedTracks }
            }
        }
    }

    private var likedLink: some View {
        NavigationLink { LikedSongsView() } label: {
            Label(T("Сподобалися"), systemImage: "hand.thumbsup.fill")
        }
    }

    private var downloadsLink: some View {
        NavigationLink { DownloadsView() } label: {
            Label(T("Завантажено"), systemImage: "arrow.down.circle.fill")
        }
    }

    private var historyLink: some View {
        NavigationLink { HistoryView() } label: {
            Label(T("Історія"), systemImage: "clock.fill")
        }
    }

    private var statisticsLink: some View {
        NavigationLink { StatsView() } label: {
            Label(T("Статистика"), systemImage: "chart.bar.fill")
        }
    }

    private var queueLink: some View {
        NavigationLink { QueueView() } label: {
            Label(T("Черга"), systemImage: "list.bullet")
        }
    }

    private var testTrack: some View {
        TrackRow(track: Track.testTone, isCurrent: player.current?.id == Track.testToneID)
            .contentShape(Rectangle())
            .onTapGesture { player.play([Track.testTone], startAt: 0) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { player.play([Track.testTone], startAt: 0) }
    }

    private var importedTracks: some View {
        ForEach(Array(library.tracks.enumerated()), id: \.element.id) { i, track in
            TrackRow(track: track, isCurrent: player.current?.id == track.id)
                .contentShape(Rectangle())
                .onTapGesture { player.play(library.tracks, startAt: i) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { player.play(library.tracks, startAt: i) }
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
