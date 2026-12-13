import Foundation
import UIKit

/// The local library: audio files copied into the app's storage plus their tags, kept in library.json.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var isImporting = false
    /// Files that could not be imported, shown to the user once.
    @Published var importErrors: [String] = []

    init(loadFromDisk: Bool = true) {
        if loadFromDisk { load() }
    }

    func track(id: String) -> Track? {
        id == Track.testToneID ? Track.testTone : tracks.first { $0.id == id }
    }

    // MARK: Import from the Files app

    func importFiles(_ urls: [URL]) async {
        isImporting = true
        defer { isImporting = false }
        var errors: [String] = []
        for url in urls {
            let name = url.lastPathComponent
            do {
                let track = try await importOne(url)
                tracks.append(track)
                save()
            } catch {
                errors.append(T("Не вдалося імпортувати «{0}»: {1}", name, error.localizedDescription))
            }
        }
        if !errors.isEmpty { importErrors = errors }
    }

    private func importOne(_ source: URL) async throws -> Track {
        let id = UUID().uuidString
        let ext = source.pathExtension.lowercased()
        let fileName = ext.isEmpty ? id : "\(id).\(ext)"
        let dest = Storage.music.appendingPathComponent(fileName)
        try await Task.detached(priority: .userInitiated) {
            try LibraryStore.copyIn(source, to: dest)
        }.value
        let meta = await MetadataReader.read(dest)
        guard meta.playable else {
            try? FileManager.default.removeItem(at: dest)
            throw ImportError.unsupported
        }
        var hasCover = false
        if let art = meta.artwork, let image = UIImage(data: art), let jpeg = image.jpegData(compressionQuality: 0.85) {
            hasCover = (try? Storage.write(jpeg, to: Storage.covers.appendingPathComponent("\(id).jpg"))) != nil
        }
        let fallbackTitle = (source.lastPathComponent as NSString).deletingPathExtension
        return Track(id: id, title: meta.title ?? fallbackTitle, artist: meta.artist, album: meta.album,
                     duration: meta.duration, fileName: fileName, hasCover: hasCover, addedAt: Date())
    }

    /// Copies a picked file (possibly in iCloud Drive or another provider) into our storage.
    nonisolated private static func copyIn(_ source: URL, to dest: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { url in
            do { try FileManager.default.copyItem(at: url, to: dest) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
    }

    enum ImportError: LocalizedError {
        case unsupported
        var errorDescription: String? { T("Файл пошкоджено або цей формат не підтримується.") }
    }

    // MARK: Editing

    func delete(_ track: Track) {
        guard !track.isBundled else { return }
        tracks.removeAll { $0.id == track.id }
        if let url = track.fileURL { try? FileManager.default.removeItem(at: url) }
        if let cover = track.coverURL { try? FileManager.default.removeItem(at: cover) }
        save()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: Storage.libraryFile) else { return }
        do {
            tracks = try JSONDecoder().decode([Track].self, from: data)
        } catch {
            // Keep the unreadable file for inspection instead of overwriting it with an empty library.
            try? FileManager.default.moveItem(at: Storage.libraryFile,
                                              to: Storage.root.appendingPathComponent("library.broken-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    private func save() {
        do {
            try Storage.write(try JSONEncoder().encode(tracks), to: Storage.libraryFile)
        } catch {
            importErrors = [T("Не вдалося зберегти медіатеку: {0}", error.localizedDescription)]
        }
    }
}
