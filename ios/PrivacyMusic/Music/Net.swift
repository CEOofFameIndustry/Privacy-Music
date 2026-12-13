import Foundation
import ImageIO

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
            guard !PhonePolicy.offline else { completionHandler(nil); return }
            completionHandler(task.originalRequest.flatMap { Net.redirect(from: $0, to: request) })
        }
    }

    // A server cooldown applies to new operations for that origin only. Never sleep and retry.
    actor Cooldowns {
        private var deadlines: [String: Date] = [:]

        func check(_ host: String, now: Date = Date()) throws {
            guard let deadline = deadlines[host] else { return }
            if deadline > now { throw HTTPError(code: 429) }
            deadlines[host] = nil
        }

        func record(_ host: String, header: String?, now: Date = Date()) {
            let value = header?.trimmingCharacters(in: .whitespaces) ?? ""
            let until: Date
            if let seconds = Int(value), seconds >= 0 {
                until = now.addingTimeInterval(Double(seconds))
            } else {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                until = formatter.date(from: value) ?? now.addingTimeInterval(30)
            }
            deadlines = deadlines.filter { $0.value > now }
            deadlines[host] = max(until, deadlines[host] ?? now)
        }
    }

    private static let cooldowns = Cooldowns()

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

    static func cancelPending() {
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
    }

    static func response(_ request: URLRequest, for purpose: Purpose) async throws -> (Data, HTTPURLResponse) {
        guard !PhonePolicy.offline else { throw URLError(.notConnectedToInternet) }
        guard let url = request.url, allowed(url, for: purpose),
              request.httpMethod == "GET" || (request.httpMethod == "POST" && (purpose == .catalogue || purpose == .player))
        else { throw Blocked(host: "?") }
        try await cooldowns.check(url.host?.lowercased() ?? "")
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard !PhonePolicy.offline else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse, let final = http.url, allowed(final, for: purpose)
        else { throw Blocked(host: "?") }
        if http.statusCode == 429 {
            await cooldowns.record(final.host?.lowercased() ?? "", header: http.value(forHTTPHeaderField: "Retry-After"))
        }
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
              let data = try? await Net.data(URLRequest(url: remote), for: .artwork),
              !Task.isCancelled, !PhonePolicy.offline, !data.isEmpty, data.count <= 12_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 25_000_000 / h else { return nil }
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
