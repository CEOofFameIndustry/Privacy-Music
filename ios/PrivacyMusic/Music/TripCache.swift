import Foundation

/// A user-initiated, evictable cache, separate from permanent downloads.
@MainActor
final class TripCache: ObservableObject {
    static let shared = TripCache()
    nonisolated static let directory = Storage.imageCache.deletingLastPathComponent().appendingPathComponent("Trip", isDirectory: true)
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    private var job: Task<Void, Never>?

    nonisolated static func file(_ id: String) -> URL? {
        guard PlaylistShare.isID(id) else { return nil }
        return directory.appendingPathComponent(id + ".m4a")
    }

    nonisolated static func local(_ id: String) -> URL? {
        guard let url = file(id), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func cancel() { job?.cancel() }

    func prepare(_ tracks: [Track], count: Int) {
        guard !busy, !PhonePolicy.offline else { return }
        var seen = Set<String>()
        let ids = tracks.compactMap(\.videoId).filter { PlaylistShare.isID($0) && seen.insert($0).inserted }
            .prefix(min(20, max(0, count)))
        guard !ids.isEmpty else { message = "Додайте пісні в чергу"; return }
        busy = true
        job = Task {
            defer { busy = false }
            do {
                try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
                var ready = 0
                for id in ids {
                    try Task.checkCancellation()
                    guard !PhonePolicy.offline else { throw CancellationError() }
                    message = "Готово \(ready) з \(ids.count)"
                    if Downloads.localFile(id) == nil, Self.local(id) == nil, let file = Self.file(id) {
                        let url = try await StreamResolver.shared.url(for: id)
                        try await Self.fetch(url, to: file)
                    }
                    ready += 1
                }
                message = "Готово до прослуховування · \(ready)"
            } catch is CancellationError { message = "Зупинено" }
            catch { message = error.localizedDescription }
        }
    }

    nonisolated static func bytes(_ directory: URL) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private nonisolated static func fetch(_ url: URL, to file: URL) async throws {
        let tmp = file.appendingPathExtension("part")
        let room = min(40_000_000, 200_000_000 - bytes(directory))
        guard room > 0 else { throw CocoaError(.fileWriteOutOfSpace) }
        try Data().write(to: tmp, options: .completeFileProtectionUntilFirstUserAuthentication)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }
        var offset = 0, total = 0
        repeat {
            try Task.checkCancellation()
            guard !PhonePolicy.offline else { throw CancellationError() }
            var request = URLRequest(url: url)
            request.setValue("bytes=\(offset)-\(offset + 999999)", forHTTPHeaderField: "Range")
            let (data, http) = try await Net.response(request, for: .media)
            guard http.statusCode == 206, data.count <= 1_000_000,
                  ["audio/mp4", "video/mp4", "application/octet-stream"].contains(http.mimeType ?? "") else {
                throw URLError(.badServerResponse)
            }
            let value = try Downloads.checkedTotal(status: http.statusCode,
                range: http.value(forHTTPHeaderField: "Content-Range"), count: data.count,
                offset: offset, previous: total == 0 ? nil : total)
            guard value <= room else { throw CocoaError(.fileWriteOutOfSpace) }
            total = value
            try handle.write(contentsOf: data)
            offset += data.count
        } while offset < total
        try Task.checkCancellation()
        try handle.close()
        try FileManager.default.moveItem(at: tmp, to: file)
    }
}
