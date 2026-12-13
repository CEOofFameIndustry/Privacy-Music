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

    nonisolated static func validID(_ id: String) -> Bool {
        id.utf8.count == 11 && id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }

    nonisolated static func checkedTotal(status: Int, range: String?, count: Int, offset: Int, previous: Int?) throws -> Int {
        let invalid = URLError(.badServerResponse)
        guard count > 0, count <= 2_000_000 else { throw invalid }
        if status == 200, offset == 0, previous == nil, range == nil { return count }
        guard status == 206, let range, range.hasPrefix("bytes ") else { throw invalid }
        let fields = range.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 2, let total = Int(fields[1]), total > 0, total <= 1_073_741_824,
              previous == nil || total == previous, offset >= 0, offset <= total - count,
              fields[0] == "\(offset)-\(offset + count - 1)" else { throw invalid }
        return total
    }

    private var pending: [Song] = []
    private var draining = false
    private var active: (id: String, task: Task<Void, Never>)?
    private var writable = true

    init() {
        do {
            let list = try Storage.read([Song].self, from: Storage.downloadsFile) ?? []
            songs = list.filter { Self.validID($0.id) && FileManager.default.fileExists(atPath: Self.file(for: $0.id).path) }
        } catch {
            writable = false
            lastError = T("Не вдалося зберегти медіатеку: {0}", error.localizedDescription)
        }
    }

    nonisolated private static func file(for id: String) -> URL { Storage.downloads.appendingPathComponent(id + ".m4a") }

    /// The local copy of a song, if it is downloaded.
    nonisolated static func localFile(_ id: String) -> URL? {
        guard validID(id) else { return nil }
        let f = file(for: id)
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    func isDownloaded(_ id: String) -> Bool { songs.contains { $0.id == id } }

    private func persist(_ updated: [Song]) throws {
        try Storage.write(JSONEncoder().encode(updated), to: Storage.downloadsFile)
        songs = updated
    }

    func cancelPending() {
        for song in pending { progress[song.id] = nil }
        pending.removeAll()
        active?.task.cancel()
    }

    func download(_ list: [Song]) {
        guard writable, !PhonePolicy.offline else { return }
        for s in list where Self.validID(s.id) && !isDownloaded(s.id) && progress[s.id] == nil && !s.isVideo {
            progress[s.id] = 0
            pending.append(s)
        }
        guard !draining, !pending.isEmpty else { return }
        draining = true
        Task {
            while !pending.isEmpty {
                let song = pending.removeFirst()
                let task = Task { await self.fetch(song) }
                active = (song.id, task)
                await task.value
                active = nil
            }
            draining = false
        }
    }

    private func fetch(_ song: Song) async {
        do {
            try Task.checkCancellation()
            let source = try await StreamResolver.shared.stream(for: song.id)
            let url = source.url
            let tmp = Self.file(for: song.id).appendingPathExtension("part")
            try Data().write(to: tmp, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let handle = try FileHandle(forWritingTo: tmp)
            var closed = false
            defer { if !closed { try? handle.close() } }
            // In 2 MB pieces, like a player reading it (big single requests are slowed down by YouTube).
            let chunk = 2_000_000
            var offset = 0
            var total: Int?
            var validator: String?
            repeat {
                try Task.checkCancellation()
                var r = URLRequest(url: url)
                r.setValue("bytes=\(offset)-\(offset + chunk - 1)", forHTTPHeaderField: "Range")
                if let validator { r.setValue(validator, forHTTPHeaderField: "If-Range") }
                let (data, http) = try await Net.response(r, for: .media)
                try Task.checkCancellation()
                let length = http.value(forHTTPHeaderField: "Content-Length")
                let tag = http.value(forHTTPHeaderField: "ETag")
                guard (length == nil && http.statusCode == 206) || length.flatMap(Int.init) == data.count,
                      validator == nil || validator == tag,
                      ["audio/mp4", "video/mp4", "application/octet-stream"].contains(http.mimeType ?? "") else {
                    throw URLError(.badServerResponse)
                }
                if offset == 0, let tag, !tag.hasPrefix("W/") { validator = tag }
                total = try Self.checkedTotal(status: http.statusCode, range: http.value(forHTTPHeaderField: "Content-Range"),
                                              count: data.count, offset: offset, previous: total)
                try handle.write(contentsOf: data)
                offset += data.count
                if let t = total, t > 0 { progress[song.id] = Double(offset) / Double(t) }
            } while offset != total
            try handle.close()
            closed = true
            try Task.checkCancellation()
            guard total == offset else { throw URLError(.badServerResponse) }
            let destination = Self.file(for: song.id)
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: destination)
            }
            var saved = song
            if let seconds = source.duration, seconds < Double(Int.max) {
                saved.duration = Int(seconds.rounded(.up))
            }
            try persist([saved] + songs)
            progress[song.id] = nil
            if let thumb = song.thumbnail { _ = await ImageCache.shared.load(YTParser.resize(thumb, 544) ?? thumb) }
        } catch {
            try? FileManager.default.removeItem(at: Self.file(for: song.id).appendingPathExtension("part"))
            if !Task.isCancelled, !PhonePolicy.offline {
                lastError = T("Не вдалося завантажити «{0}»: {1}", song.title, error.localizedDescription)
            }
        }
        progress[song.id] = nil
    }

    func cancel(_ id: String) {
        if active?.id == id { active?.task.cancel() }
        else {
            pending.removeAll { $0.id == id }
            progress[id] = nil
        }
    }

    func remove(_ id: String) {
        guard writable, Self.validID(id), isDownloaded(id) else { return }
        cancel(id)
        do {
            try persist(songs.filter { $0.id != id })
            try FileManager.default.removeItem(at: Self.file(for: id))
        } catch { lastError = error.localizedDescription }
    }

    var bytesUsed: Int64 {
        songs.reduce(0) { sum, s in
            sum + ((try? FileManager.default.attributesOfItem(atPath: Self.file(for: s.id).path)[.size] as? Int64) ?? 0)
        }
    }
}
