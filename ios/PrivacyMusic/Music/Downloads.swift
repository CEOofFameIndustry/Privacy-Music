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

    init() {
        if let data = try? Data(contentsOf: Storage.downloadsFile), let list = try? JSONDecoder().decode([Song].self, from: data) {
            songs = list.filter { Self.validID($0.id) && FileManager.default.fileExists(atPath: Self.file(for: $0.id).path) }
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

    private func save() {
        if let data = try? JSONEncoder().encode(songs) { try? Storage.write(data, to: Storage.downloadsFile) }
    }

    func download(_ list: [Song]) {
        for s in list where Self.validID(s.id) && !isDownloaded(s.id) && progress[s.id] == nil && !s.isVideo {
            progress[s.id] = 0
            Task { await self.fetch(s) }
        }
    }

    private func fetch(_ song: Song) async {
        do {
            let url = try await StreamResolver.shared.url(for: song.id)
            let tmp = Self.file(for: song.id).appendingPathExtension("part")
            FileManager.default.createFile(atPath: tmp.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tmp)
            defer { try? handle.close() }
            // In 2 MB pieces, like a player reading it (big single requests are slowed down by YouTube).
            let chunk = 2_000_000
            var offset = 0
            var total: Int?
            while total == nil || offset < total! {
                var r = URLRequest(url: url)
                r.setValue("bytes=\(offset)-\(offset + chunk - 1)", forHTTPHeaderField: "Range")
                let (data, http) = try await Net.response(r, for: .media)
                try Task.checkCancellation()
                total = try Self.checkedTotal(status: http.statusCode, range: http.value(forHTTPHeaderField: "Content-Range"),
                                              count: data.count, offset: offset, previous: total)
                try handle.write(contentsOf: data)
                offset += data.count
                if let t = total, t > 0 { progress[song.id] = Double(offset) / Double(t) }
                if http.statusCode == 200 { break }
            }
            try handle.close()
            guard total == offset else { throw URLError(.badServerResponse) }
            let destination = Self.file(for: song.id)
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: destination)
            }
            if let thumb = song.thumbnail { _ = await ImageCache.shared.load(YTParser.resize(thumb, 544) ?? thumb) }
            songs.insert(song, at: 0)
            save()
        } catch {
            try? FileManager.default.removeItem(at: Self.file(for: song.id).appendingPathExtension("part"))
            lastError = T("Не вдалося завантажити «{0}»: {1}", song.title, error.localizedDescription)
        }
        progress[song.id] = nil
    }

    func remove(_ id: String) {
        guard Self.validID(id) else { return }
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
