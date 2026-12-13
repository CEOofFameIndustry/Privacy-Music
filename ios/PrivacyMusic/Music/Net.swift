import Foundation
import ImageIO

/// The app's only way out to the network, with the same allowlist idea as the Android app's firewall:
/// YouTube Music's and YouTube's API, Google's audio servers and image hosts. No cookies are stored, no cache of
/// requests is kept on disk, nothing is sent anywhere else (no analytics, no crash reporting, no ads).
enum Net {
    struct Blocked: LocalizedError {
        let host: String
        var errorDescription: String? { T("Мережевий запит заблоковано: {0}", host) }
    }
    struct HTTPError: LocalizedError {
        let code: Int
        var errorDescription: String? { T("Помилка сервера: {0}", code) }
    }

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 25
        return URLSession(configuration: config)
    }()

    static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        let path = url.path
        if ["/api/stats", "/ptracking", "/pagead", "/generate_204", "/youtubei/v1/log_event", "/youtubei/v1/att"].contains(where: { path.hasPrefix($0) }) {
            return false
        }
        if host == "music.youtube.com" || host == "www.youtube.com" { return true }
        if host.hasSuffix(".googlevideo.com") { return true }
        if host == "i.ytimg.com" || host.range(of: #"^(i\d|lh\d|yt\d)\.(ytimg|googleusercontent|ggpht)\.com$"#, options: .regularExpression) != nil { return true }
        return false
    }

    static func data(_ request: URLRequest) async throws -> Data {
        guard !PhonePolicy.offline else { throw URLError(.notConnectedToInternet) }
        guard let url = request.url, allowed(url) else { throw Blocked(host: request.url?.host ?? "?") }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw HTTPError(code: http.statusCode) }
        return data
    }

    static func json(_ request: URLRequest) async throws -> JSONObj {
        let data = try await data(request)
        guard let object = try JSONSerialization.jsonObject(with: data) as? JSONObj else { throw HTTPError(code: -1) }
        return object
    }
}

/// Song covers from YouTube: kept in the cache folder so lists scroll smoothly and the lock screen shows them.
actor ImageCache {
    static let shared = ImageCache()
    private struct Request {
        let task: Task<URL?, Never>
        var consumers: Set<UUID>
    }
    private var inflight: [String: Request] = [:]
    private var writes = 0
    private var trimming = false

    nonisolated static func file(for url: String) -> URL {
        var hash: UInt64 = 1469598103934665603
        for byte in url.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return Storage.imageCache.appendingPathComponent(String(hash, radix: 16) + ".img")
    }

    nonisolated static func cached(_ url: String?) -> URL? {
        guard let url else { return nil }
        let file = file(for: url)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func clear() {
        for request in inflight.values { request.task.cancel() }
        inflight.removeAll()
        CoverMemory.clear()
    }

    private func release(_ url: String, _ token: UUID) {
        guard var request = inflight[url], request.consumers.remove(token) != nil else { return }
        if request.consumers.isEmpty {
            request.task.cancel()
            inflight[url] = nil
        } else { inflight[url] = request }
    }

    func load(_ url: String) async -> URL? {
        guard !Task.isCancelled else { return nil }
        if let hit = Self.cached(url) { return hit }
        if let larger = Self.largerVariant(url), let saved = Self.cached(larger) { return saved }
        guard !PhonePolicy.offline else { return nil }
        let token = UUID()
        let task: Task<URL?, Never>
        if var request = inflight[url] {
            request.consumers.insert(token)
            inflight[url] = request
            task = request.task
        } else {
            task = Task(priority: .utility) { await self.fetch(url) }
            inflight[url] = Request(task: task, consumers: [token])
        }
        defer { release(url, token) }
        return await withTaskCancellationHandler(operation: {
            let result = await task.value
            return Task.isCancelled ? nil : result
        }, onCancel: { Task { await self.release(url, token) } })
    }

    nonisolated static func largerVariant(_ url: String) -> String? {
        guard let scaled = YTParser.resize(url, 544), scaled != url,
              let width = url.firstMatch(#"=w(\d+)-h\d+"#).flatMap(Int.init), width < 544 else { return nil }
        return scaled
    }

    private func fetch(_ url: String) async -> URL? {
        guard !Task.isCancelled, let remote = URL(string: url),
              let data = try? await Net.data(URLRequest(url: remote)),
              !Task.isCancelled, !PhonePolicy.offline, !data.isEmpty, data.count <= 12_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let file = Self.file(for: url)
        do { try data.write(to: file, options: .atomic) } catch { return nil }
        writes += 1
        if !trimming && writes % 16 == 1 {
            trimming = true
            Task(priority: .background) {
                await Self.trim()
                self.trimming = false
            }
        }
        return file
    }

    // Reclaim only the image cache. Never touch imported audio, downloads or profile data.
    private nonisolated static func trim() async {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: Storage.imageCache,
            includingPropertiesForKeys: Array(keys)) else { return }
        var files: [(URL, Date, Int)] = []
        var bytes = 0
        for file in urls where file.pathExtension == "img" {
            guard let values = try? file.resourceValues(forKeys: keys), let size = values.fileSize else { continue }
            files.append((file, values.contentModificationDate ?? .distantPast, size))
            bytes += size
        }
        guard bytes > 128 * 1024 * 1024 || files.count > 2500 else { return }
        var count = files.count
        for (file, _, size) in files.sorted(by: { $0.1 < $1.1 }) {
            if bytes <= 100 * 1024 * 1024 && count <= 2000 { break }
            do { try FileManager.default.removeItem(at: file); bytes -= size; count -= 1 }
            catch { continue }
        }
    }
}
