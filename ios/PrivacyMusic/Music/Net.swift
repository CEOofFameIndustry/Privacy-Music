import Foundation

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
    private var inflight: [String: Task<URL?, Never>] = [:]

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
        for task in inflight.values { task.cancel() }
        inflight.removeAll()
        CoverMemory.clear()
    }

    func load(_ url: String) async -> URL? {
        if let hit = Self.cached(url) { return hit }
        if let running = inflight[url] { return await running.value }
        let task = Task<URL?, Never> {
            guard let remote = URL(string: url),
                  let data = try? await Net.data(URLRequest(url: remote)) else { return nil }
            let file = Self.file(for: url)
            guard !Task.isCancelled, !PhonePolicy.offline, data.count <= 12_000_000 else { return nil }
            do { try data.write(to: file, options: .atomic) } catch { return nil }
            return file
        }
        inflight[url] = task
        let result = await task.value
        inflight[url] = nil
        return result
    }
}
