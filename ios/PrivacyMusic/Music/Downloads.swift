import Foundation

/// Songs saved on the iPhone to play without internet. The audio (AAC) is fetched the same way as for streaming
/// and written to Application Support/Downloads (excluded from iCloud backups).
@MainActor
final class Downloads: ObservableObject {
    static let shared = Downloads()

    @Published private(set) var songs: [Song] = []
    /// Songs being downloaded → progress 0…1.
    @Published private(set) var progress: [String: Double] = [:]
    @Published var lastError: String?

    init() {
        if let data = try? Data(contentsOf: Storage.downloadsFile), let list = try? JSONDecoder().decode([Song].self, from: data) {
            songs = list.filter { FileManager.default.fileExists(atPath: Self.file(for: $0.id).path) }
        }
    }

    nonisolated static func file(for id: String) -> URL { Storage.downloads.appendingPathComponent(id + ".m4a") }

    /// The local copy of a song, if it is downloaded.
    nonisolated static func localFile(_ id: String) -> URL? {
        guard PlaylistShare.isID(id) else { return nil }
        let f = file(for: id)
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    func isDownloaded(_ id: String) -> Bool { songs.contains { $0.id == id } }

    private func save() {
        if let data = try? JSONEncoder().encode(songs) { try? Storage.write(data, to: Storage.downloadsFile) }
    }

    private var pending: [Song] = []
    private var worker: Task<Void, Never>?

    func cancelPending() {
        worker?.cancel()
        pending.removeAll()
        progress.removeAll()
    }

    func download(_ list: [Song]) {
        guard !PhonePolicy.offline else { return }
        for s in list where PlaylistShare.isID(s.id) && !isDownloaded(s.id) && progress[s.id] == nil && !s.isVideo {
            progress[s.id] = 0
            pending.append(s)
        }
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while !pending.isEmpty && !PhonePolicy.offline {
                let next = pending.removeFirst()
                await self.fetch(next)
                if Task.isCancelled { break }
            }
        }
    }

    private func fetch(_ song: Song) async {
        do {
            let source = try await StreamResolver.shared.stream(for: song.id)
            let url = source.url
            let tmp = Self.file(for: song.id).appendingPathExtension("part")
            FileManager.default.createFile(atPath: tmp.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tmp)
            defer { try? handle.close() }
            // In 2 MB pieces, like a player reading it (big single requests are slowed down by YouTube).
            let chunk = 2_000_000
            var offset = 0
            var total: Int?
            while total == nil || offset < total! {
                try Task.checkCancellation()
                guard !PhonePolicy.offline else { throw CancellationError() }
                var r = URLRequest(url: url)
                r.setValue("bytes=\(offset)-\(offset + chunk - 1)", forHTTPHeaderField: "Range")
                let (data, response) = try await Net.session.data(for: r)
                guard let http = response as? HTTPURLResponse, http.statusCode == 206 || http.statusCode == 200 else {
                    throw Net.HTTPError(code: (response as? HTTPURLResponse)?.statusCode ?? -1)
                }
                if total == nil {
                    let range = http.value(forHTTPHeaderField: "Content-Range") ?? ""
                    total = range.split(separator: "/").last.flatMap { Int($0) } ?? (http.statusCode == 200 ? data.count : nil)
                }
                if data.isEmpty { break }
                try handle.write(contentsOf: data)
                offset += data.count
                if let t = total, t > 0 { progress[song.id] = Double(offset) / Double(t) }
                if http.statusCode == 200 { break }
            }
            guard offset > 0, total == offset else { throw URLError(.badServerResponse) }
            try handle.close()
            try? FileManager.default.removeItem(at: Self.file(for: song.id))
            try FileManager.default.moveItem(at: tmp, to: Self.file(for: song.id))
            if let thumb = song.thumbnail { _ = await ImageCache.shared.load(YTParser.resize(thumb, 544) ?? thumb) }
            var saved = song
            if let seconds = source.duration, seconds < Double(Int.max) {
                saved.duration = Int(seconds.rounded(.up))
            }
            songs.insert(saved, at: 0)
            save()
        } catch {
            try? FileManager.default.removeItem(at: Self.file(for: song.id).appendingPathExtension("part"))
            guard !Task.isCancelled, !PhonePolicy.offline else { return }
            lastError = T("Не вдалося завантажити «{0}»: {1}", song.title, error.localizedDescription)
        }
        progress[song.id] = nil
    }

    func remove(_ id: String) {
        try? FileManager.default.removeItem(at: Self.file(for: id))
        songs.removeAll { $0.id == id }
        save()
    }

    var bytesUsed: Int64 {
        songs.reduce(0) { sum, s in
            sum + ((try? FileManager.default.attributesOfItem(atPath: Self.file(for: s.id).path)[.size] as? Int64) ?? 0)
        }
    }
}
