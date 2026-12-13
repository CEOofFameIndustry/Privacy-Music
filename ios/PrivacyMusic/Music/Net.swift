import Foundation

/// Policy for our URLSession only. AVFoundation and the local Link transport are separate.
enum Net {
    struct Blocked: LocalizedError {
        let host: String
        var errorDescription: String? { T("Мережевий запит заблоковано: {0}", host) }
    }
    struct HTTPError: LocalizedError {
        let code: Int
        var errorDescription: String? { T("Помилка сервера: {0}", code) }
    }

    enum Purpose { case catalogue, player, artwork, media }

    static func allowed(_ url: URL, for purpose: Purpose) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased(),
              !url.absoluteString.contains("\\"), !url.pathComponents.contains("..") else { return false }
        let path = url.path.lowercased()
        if ["/api/stats", "/ptracking", "/pagead", "/generate_204", "/youtubei/v1/log_event", "/youtubei/v1/att"].contains(where: { path.hasPrefix($0) }) { return false }
        switch purpose {
        case .catalogue: return host == "music.youtube.com"
        case .player: return host == "www.youtube.com"
        case .media: return host.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.googlevideo\.com$"#, options: .regularExpression) != nil
        case .artwork:
            return host == "i.ytimg.com" || host.range(of: #"^(i[0-9]|lh[0-9]|yt[0-9])\.(ytimg|googleusercontent|ggpht)\.com$"#, options: .regularExpression) != nil
        }
    }

    static func redirect(from original: URLRequest, to proposed: URLRequest) -> URLRequest? {
        guard let from = original.url, let to = proposed.url,
              original.httpMethod == "GET", proposed.httpMethod == "GET",
              original.httpBody == nil, original.httpBodyStream == nil,
              [Purpose.catalogue, .player, .media, .artwork].contains(where: { allowed(from, for: $0) && allowed(to, for: $0) })
        else { return nil }
        var clean = URLRequest(url: to)
        clean.setValue(original.value(forHTTPHeaderField: "Range"), forHTTPHeaderField: "Range")
        return clean
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(task.originalRequest.flatMap { Net.redirect(from: $0, to: request) })
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 25
        return URLSession(configuration: config, delegate: RedirectPolicy(), delegateQueue: nil)
    }()

    static func response(_ request: URLRequest, for purpose: Purpose) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, allowed(url, for: purpose),
              request.httpMethod == "GET" || (request.httpMethod == "POST" && (purpose == .catalogue || purpose == .player))
        else { throw Blocked(host: "?") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, let final = http.url, allowed(final, for: purpose)
        else { throw Blocked(host: "?") }
        guard http.statusCode == 200 || (purpose == .media && http.statusCode == 206) else { throw HTTPError(code: http.statusCode) }
        guard data.count <= (purpose == .media ? 2_000_000 : 16_777_216) else { throw URLError(.dataLengthExceedsMaximum) }
        return (data, http)
    }

    static func data(_ request: URLRequest, for purpose: Purpose = .catalogue) async throws -> Data {
        try await response(request, for: purpose).0
    }

    static func json(_ request: URLRequest, for purpose: Purpose = .catalogue) async throws -> JSONObj {
        let data = try await data(request, for: purpose)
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

    func load(_ url: String) async -> URL? {
        if let hit = Self.cached(url) { return hit }
        if let running = inflight[url] { return await running.value }
        let task = Task<URL?, Never> {
            guard let remote = URL(string: url),
                  let data = try? await Net.data(URLRequest(url: remote), for: .artwork) else { return nil }
            let file = Self.file(for: url)
            try? data.write(to: file, options: .atomic)
            return file
        }
        inflight[url] = task
        let result = await task.value
        inflight[url] = nil
        return result
    }
}
