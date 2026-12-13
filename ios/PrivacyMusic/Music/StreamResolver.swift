import Foundation
import JavaScriptCore

/// Finds a playable audio address (AAC in MP4, which AVPlayer plays) for a YouTube Music song.
///
/// The same open method yt-dlp uses (the Android app uses NewPipe, the computer yt-dlp): YouTube's TV player answer,
/// whose addresses carry two small puzzles from YouTube's player script. The puzzles are solved on the phone by
/// yt-dlp's public-domain solver (Resources/ejs) running in Apple's JavaScriptCore. The server may enforce
/// an availability window. Requests that require verification are never treated as playable.
/// Only guest requests: no account, no cookies.
actor StreamResolver {
    static let shared = StreamResolver()

    struct Failure: LocalizedError {
        let message: String
        var kind: ErrorKind = .unknown
        var needsLogin: Bool { [.authenticationRequired, .verificationRequired, .ageRestricted].contains(kind) }
        var errorDescription: String? { message }
    }

    /// Why a song could not be prepared, as far as the answer actually shows. Unknown stays unknown.
    enum ErrorKind: Equatable, Sendable {
        case cancelled
        case offline
        case authenticationRequired
        case verificationRequired
        case ageRestricted
        case rateLimited
        case unavailable
        case invalidResponse
        case transport
        case policyBlocked
        case unknown

        /// Nothing in the app retries automatically today. If a retry is ever added, only these may be retried,
        /// once, for the current user intent, and the budget belongs to the whole load (not Net, not each layer).
        var mayRetry: Bool { self == .offline || self == .transport }
    }

    struct Resolved {
        let url: URL
        let expires: Date
        let duration: Double?
        var artist: String?
        var stages: ResolverStages?
        var joined = false
    }

    private static let userAgent = "Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1"
    private static let clientVersion = "5.20260707"

    private var blockedUntil = Date.distantPast

    func preparationAllowed() -> Bool { Date() >= blockedUntil && PhonePolicy.canPrepare }

    private var initialization = SingleFlight<(url: String, sts: Int, visitor: String?)>()
    private var cache: [String: Resolved] = [:]
    private var flights = SingleFlight<Resolved>()
    private var running: [String: (id: UUID, count: Int)] = [:]
    private var pendingCode: (url: String, text: String)?
    /// The TV player script (address, signature timestamp) and the guest visitor token, refreshed every few hours.
    private var player: (url: String, sts: Int, visitor: String?, fetched: Date)?
    private var preprocessed: (url: String, code: String)?
    private var context: JSContext?

    func url(for videoId: String) async throws -> URL {
        try await stream(for: videoId).url
    }

    func stream(for videoId: String) async throws -> Resolved {
        guard !PhonePolicy.offline else { throw URLError(.notConnectedToInternet) }
        let quality = UserDefaults.standard.string(forKey: "phone.quality") ?? "auto"
        let key = YTMusic.language + ":" + YTMusic.region + ":" + quality + ":" + videoId
        try Task.checkCancellation()
        if let hit = cache[key], hit.expires > Date().addingTimeInterval(120) { return hit }
        let joined = running[key] != nil
        let generation = running[key]?.id ?? UUID()
        running[key] = (generation, (running[key]?.count ?? 0) + 1)
        defer {
            if running[key]?.id == generation {
                running[key]?.count -= 1
                if running[key]?.count == 0 { running.removeValue(forKey: key) }
            }
        }
        var resolved = try await flights.run(key + generation.uuidString) {
            try await self.resolve(videoId, quality: quality)
        }
        try Task.checkCancellation()
        guard running[key]?.id == generation, !PhonePolicy.offline else { throw CancellationError() }
        if cache[key] == nil, cache.count >= 40 {
            cache = cache.filter { $0.value.expires > Date().addingTimeInterval(120) }
            if cache.count >= 40, let oldest = cache.min(by: { $0.value.expires < $1.value.expires })?.key {
                cache.removeValue(forKey: oldest)
            }
        }
        cache[key] = resolved
        cache[key]?.stages = nil
        resolved.joined = joined
        return resolved
    }

    func forget(_ videoId: String) {
        cache = cache.filter { !$0.key.hasSuffix(":" + videoId) }
        running = running.filter { !$0.key.hasSuffix(":" + videoId) }
    }

    nonisolated static func accessReason(_ reason: String?) -> String {
        if let reason, ["Sign in to confirm you’re not a bot", "Sign in to confirm your age",
                        "Увійдіть, щоб підтвердити, що ви не бот"].contains(reason) { return reason }
        return T("YouTube вимагає входу. Спробуйте іншу версію пісні.")
    }

    nonisolated static func validatePlayback(_ answer: JSONObj) throws {
        let status = answer.o("playabilityStatus")?.s("status") ?? ""
        if status != "OK" { throw classify(answer.o("playabilityStatus") ?? [:]) }
    }

    static func classify(_ playability: JSONObj) -> Failure {
        let status = playability.s("status") ?? ""
        let reason = playability.s("reason") ?? ""
        let fallback = T("YouTube не віддав цю пісню.")
        let english = reason.lowercased()
        switch status {
        case "AGE_VERIFICATION_REQUIRED", "AGE_CHECK_REQUIRED":
            return Failure(message: T("YouTube дозволяє слухати цю пісню лише після входу (обмеження за віком)."), kind: .ageRestricted)
        case "LOGIN_REQUIRED":
            if playability["desktopLegacyAgeGateReason"] != nil || ageCheck(reason) {
                return Failure(message: T("YouTube дозволяє слухати цю пісню лише після входу (обмеження за віком)."), kind: .ageRestricted)
            }
            if english.contains("not a bot") || english.contains("не бот") {
                return Failure(message: accessReason(reason), kind: .verificationRequired)
            }
            return Failure(message: accessReason(reason), kind: .authenticationRequired)
        case "UNPLAYABLE", "ERROR", "LIVE_STREAM_OFFLINE":
            return Failure(message: T("YouTube не віддав цю пісню."), kind: .unavailable)
        default:
            return Failure(message: fallback, kind: .unknown)
        }
    }

    /// The kind of any error a load can end with (resolver, network layer, task cancellation).
    static func kind(of error: Error) -> ErrorKind {
        if error is CancellationError { return .cancelled }
        if let failure = error as? Failure { return failure.kind }
        if error is Net.Blocked { return .policyBlocked }
        if let http = error as? Net.HTTPError {
            if http.code == 429 { return .rateLimited }
            if http.code == -1 { return .invalidResponse }
            // 403 and others: not assumed to mean "address expired" or anything else specific.
            return .unknown
        }
        if let url = error as? URLError {
            switch url.code {
            case .cancelled: return .cancelled
            case .notConnectedToInternet:
                return .offline
            default: return .transport
            }
        }
        return .unknown
    }

    func clear() async {
        let active = flights, setup = initialization
        flights = SingleFlight()
        initialization = SingleFlight()
        running.removeAll()
        pendingCode = nil
        cache.removeAll()
        player = nil
        context = nil
        preprocessed = nil
        await active.cancelAll()
        await setup.cancelAll()
    }

    nonisolated static func ageCheck(_ message: String) -> Bool {
        let normalized = message.lowercased()
        return ["confirm your age", "verify your age", "age-restricted", "age verification",
                "свій вік", "ваш вік", "за віком", "підтвердження віку", "возраст"].contains { normalized.contains($0) }
    }

    // MARK: - steps

    private func request(_ url: String, body: JSONObj? = nil, headers: [String: String] = [:]) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if let body {
            r.httpMethod = "POST"
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private func playerInfo() async throws -> (url: String, sts: Int, visitor: String?) {
        if let p = player, Date().timeIntervalSince(p.fetched) < 4 * 3600 { return (p.url, p.sts, p.visitor) }
        return try await initialization.run("player") { try await self.fetchPlayerInfo() }
    }

    private func fetchPlayerInfo() async throws -> (url: String, sts: Int, visitor: String?) {
        let page = String(decoding: try await Net.data(request("https://www.youtube.com/tv"), for: .player), as: UTF8.self)
        guard let js = page.firstMatch(#""jsUrl":"([^"]+)""#) else { throw Failure(message: T("Не вдалося отримати дані програвача YouTube.")) }
        let visitor = page.firstMatch(#""visitorData":"([^"]+)""#) ?? page.firstMatch(#""VISITOR_DATA":"([^"]+)""#)
        let url = js.hasPrefix("http") ? js : "https://www.youtube.com" + js
        let code = try await playerCode(url)
        try Task.checkCancellation()
        guard let sts = code.firstMatch(#"(?:signatureTimestamp|sts)\s*:\s*(\d{5})"#).flatMap(Int.init) else {
            throw Failure(message: T("Не вдалося отримати дані програвача YouTube."))
        }
        pendingCode = preprocessed?.url == url ? nil : (url, code)
        player = (url, sts, visitor, Date())
        return (url, sts, visitor)
    }

    /// The player script (a few MB): kept in the cache folder, it changes every few weeks.
    private func playerCode(_ url: String) async throws -> String {
        guard let address = URL(string: url), Net.allowed(address, for: .player) else { throw URLError(.badURL) }
        if let pendingCode, pendingCode.url == url { return pendingCode.text }
        let file = ImageCache.file(for: url).deletingPathExtension().lastPathComponent
        let path = Storage.playerJSCache.appendingPathComponent(file + ".js")
        if let saved = try? String(contentsOf: path, encoding: .utf8), !saved.isEmpty { return saved }
        let code = String(decoding: try await Net.data(request(url), for: .player), as: UTF8.self)
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: Storage.playerJSCache)
        try? FileManager.default.createDirectory(at: Storage.playerJSCache, withIntermediateDirectories: true)
        try? code.write(to: path, atomically: true, encoding: .utf8)
        return code
    }

    private func resolve(_ videoId: String, quality: String) async throws -> Resolved {
        try Task.checkCancellation()
        let began = ProcessInfo.processInfo.systemUptime
        let info = try await playerInfo()
        try Task.checkCancellation()
        let prepared = ProcessInfo.processInfo.systemUptime
        var client: JSONObj = ["clientName": "TVHTML5", "clientVersion": Self.clientVersion, "deviceMake": "Samsung", "deviceModel": "UKS9800",
                               "userAgent": Self.userAgent, "osName": "Tizen", "osVersion": "2.4.0", "hl": YTMusic.language, "gl": YTMusic.region]
        if let v = info.visitor { client["visitorData"] = v }
        let body: JSONObj = ["context": ["client": client], "videoId": videoId, "contentCheckOk": true, "racyCheckOk": true,
                             "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS", "signatureTimestamp": info.sts]]]
        var headers = ["X-YouTube-Client-Name": "7", "X-YouTube-Client-Version": Self.clientVersion, "Origin": "https://www.youtube.com"]
        if let v = info.visitor { headers["X-Goog-Visitor-Id"] = v }
        let answer = try await Net.json(request("https://www.youtube.com/youtubei/v1/player?prettyPrint=false", body: body, headers: headers), for: .player)
        try Task.checkCancellation()
        let received = ProcessInfo.processInfo.systemUptime

        do { try Self.validatePlayback(answer) }
        catch let failure as Failure {
            if failure.needsLogin { blockedUntil = Date().addingTimeInterval(600) }
            throw failure
        }
        let formats = answer.o("streamingData")?.a("adaptiveFormats") ?? []
        // AAC in MP4 (AVPlayer has no Opus/WebM): itag 140 (128 kbps), else the best other MP4 audio.
        let aac = formats.filter { ($0.s("mimeType") ?? "").hasPrefix("audio/mp4") }
        let ranked = aac.sorted { (($0["bitrate"] as? Int) ?? 0) < (($1["bitrate"] as? Int) ?? 0) }
        let standard = aac.first { ($0["itag"] as? Int) == 140 } ?? ranked.last
        guard let format = quality == "low" ? ranked.first : (quality == "high" ? ranked.last : standard) else {
            throw Failure(message: T("Для цієї пісні немає звуку у форматі, який підтримує iPhone."))
        }

        var address: String
        var sig: (value: String, param: String)?
        if let plain = format.s("url") {
            address = plain
        } else if let cipher = format.s("signatureCipher") {
            let q = Self.query(cipher)
            guard let u = q["url"], let s = q["s"] else { throw Failure(message: T("YouTube не віддав цю пісню.")) }
            address = u; sig = (s, q["sp"] ?? "signature")
        } else {
            throw Failure(message: T("YouTube не віддав цю пісню."))
        }
        let n = URLComponents(string: address)?.queryItems?.first(where: { $0.name == "n" })?.value
        if n != nil || sig != nil {
            let code = preprocessed?.url == info.url ? "" : try await playerCode(info.url)
            try Task.checkCancellation()
            let solved = try solve(playerURL: info.url, code: code, n: n, sig: sig?.value)
            if preprocessed?.url == info.url { pendingCode = nil }
            guard var parts = URLComponents(string: address) else { throw Failure(message: T("YouTube не віддав цю пісню.")) }
            var items = parts.queryItems ?? []
            if n != nil, let value = solved.n { items = items.map { $0.name == "n" ? URLQueryItem(name: "n", value: value) : $0 } }
            if let sig, let value = solved.sig { items.append(URLQueryItem(name: sig.param, value: value)) }
            parts.percentEncodedQuery = items.map { "\($0.name)=\(Self.encode($0.value ?? ""))" }.joined(separator: "&")
            address = parts.string ?? address
        }
        guard let url = URL(string: address), Net.allowed(url, for: .media) else { throw Failure(message: T("YouTube не віддав цю пісню.")) }

        try Task.checkCancellation()
        let solvedAt = ProcessInfo.processInfo.systemUptime
        let deadline = received + Self.adWait(answer)
        // Respect the provider window without an extra probe or repeated requests.
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        if remaining > 0 {
            try await Task.sleep(nanoseconds: UInt64((remaining + 0.1) * 1e9))
        }
        try Task.checkCancellation()
        #if DEBUG
        print("Stream stages (s): setup", prepared - began, "catalog", received - prepared,
              "address", solvedAt - received, "availability", ProcessInfo.processInfo.systemUptime - solvedAt)
        #endif

        let expire = address.firstMatch(#"[?&]expire=(\d+)"#).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) } ?? Date().addingTimeInterval(5 * 3600)
        // Keep the selected audio representation's timebase alongside its URL, including
        // prefetched items. Some fragmented AAC containers report twice this length on iOS.
        let millis = format.s("approxDurationMs").flatMap(Double.init) ?? (format["approxDurationMs"] as? NSNumber)?.doubleValue
        let seconds = millis.map { $0 / 1000 } ?? answer.o("videoDetails")?.s("lengthSeconds").flatMap(Double.init)
        let duration = seconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let artist = answer.o("videoDetails")?.s("author")?.replacingOccurrences(of: " - Topic", with: "")
        let stages = ResolverStages(setup: prepared - began, catalog: received - prepared,
                                    processing: solvedAt - received, wait: ProcessInfo.processInfo.systemUptime - solvedAt)
        return Resolved(url: url, expires: expire, duration: duration, artist: artist, stages: stages)
    }

    /// Seconds of the pre-roll ad (its skip point if it can be skipped), as yt-dlp reads them.
    static func adWait(_ answer: JSONObj) -> Double {
        var longest = 0.0
        func walk(_ x: Any?) {
            if let o = x as? JSONObj {
                if let ad = o["instreamVideoAdRenderer"] as? JSONObj {
                    var seconds: Double?
                    if let skip = ad["skipOffsetMilliseconds"] as? Double { seconds = skip / 1000 }
                    else if let skip = ad["skipOffsetMilliseconds"] as? Int { seconds = Double(skip) / 1000 }
                    else if let vars = ad.s("playerVars"), let len = query(vars)["length_seconds"] { seconds = Double(len) }
                    longest = max(longest, seconds ?? 0)
                }
                for value in o.values { walk(value) }
            } else if let list = x as? [Any] {
                for value in list { walk(value) }
            }
        }
        walk(answer["adPlacements"])
        walk(answer["adSlots"])
        return min(longest, 60)
    }

    // MARK: - the puzzles (JavaScriptCore + yt-dlp's solver)

    private func makeContext() throws -> JSContext {
        if let context { return context }
        guard let ctx = JSContext(),
              let libURL = Bundle.main.url(forResource: "lib.min", withExtension: "js", subdirectory: "ejs"),
              let coreURL = Bundle.main.url(forResource: "core.min", withExtension: "js", subdirectory: "ejs"),
              let lib = try? String(contentsOf: libURL, encoding: .utf8),
              let core = try? String(contentsOf: coreURL, encoding: .utf8) else {
            throw Failure(message: T("Не вдалося запустити розшифровку адреси звуку."))
        }
        var thrown: String?
        ctx.exceptionHandler = { _, value in thrown = value?.toString() }
        ctx.evaluateScript(lib)
        ctx.evaluateScript("""
            var console = { log() {}, warn() {}, error() {} };
            function require(name) { const r = (lib?.lib ?? lib)[name]; if (!r) { throw 'Missing library: ' + name; } return r; }
            if (typeof structuredClone !== "function") { var structuredClone = function (x) { return JSON.parse(JSON.stringify(x)); }; }
            """)
        ctx.evaluateScript(core)
        ctx.evaluateScript("function pmSolve(s) { return JSON.stringify(jsc.default(JSON.parse(s))); }")
        if thrown != nil { throw Failure(message: T("Не вдалося запустити розшифровку адреси звуку.")) }
        context = ctx
        return ctx
    }

    private func solve(playerURL: String, code: String, n: String?, sig: String?) throws -> (n: String?, sig: String?) {
        let ctx = try makeContext()
        var requests: [JSONObj] = []
        if let n { requests.append(["type": "n", "challenges": [n]]) }
        if let sig { requests.append(["type": "sig", "challenges": [sig]]) }
        var input: JSONObj = ["requests": requests]
        if let p = preprocessed, p.url == playerURL {
            input["type"] = "preprocessed"; input["preprocessed_player"] = p.code
        } else {
            input["type"] = "player"; input["player"] = code; input["output_preprocessed"] = true
        }
        let text = String(decoding: try JSONSerialization.data(withJSONObject: input), as: UTF8.self)
        guard let out = ctx.objectForKeyedSubscript("pmSolve").call(withArguments: [text])?.toString(),
              let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? JSONObj else {
            throw Failure(message: T("Не вдалося розшифрувати адресу звуку."))
        }
        guard json.s("type") == "result" else { throw Failure(message: T("Не вдалося розшифрувати адресу звуку.")) }
        if let pre = json.s("preprocessed_player") { preprocessed = (playerURL, pre) }
        var result: (n: String?, sig: String?) = (nil, nil)
        for (i, r) in json.a("responses").enumerated() where i < requests.count {
            guard r.s("type") == "result", let data = r["data"] as? [String: String] else { continue }
            if requests[i].s("type") == "n", let n { result.n = data[n] }
            if requests[i].s("type") == "sig", let sig { result.sig = data[sig] }
        }
        if (n != nil && result.n == nil) || (sig != nil && result.sig == nil) { throw Failure(message: T("Не вдалося розшифрувати адресу звуку.")) }
        return result
    }

    // MARK: - helpers

    static func query(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in s.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            let key = kv[0].removingPercentEncoding ?? kv[0]
            let value = kv.count > 1 ? (kv[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? kv[1]) : ""
            out[key] = value
        }
        return out
    }

    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

extension String {
    /// The first capture group of a regular expression, or nil.
    func firstMatch(_ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: self) else { return nil }
        return String(self[r])
    }
}

actor SingleFlight<Value: Sendable> {
    private struct Entry {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Value, Error>]
    }
    private var running: [String: Entry] = [:]
    private(set) var joins = 0
    var count: Int { running.count }

    func run(_ key: String, _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let waiter = UUID()
        let result: Value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                if running[key] != nil {
                    joins += 1
                    running[key]?.waiters[waiter] = continuation
                    return
                }
                let id = UUID()
                let task = Task {
                    do {
                        try Task.checkCancellation()
                        let value = try await work()
                        finish(key, id, .success(value))
                    } catch { finish(key, id, .failure(error)) }
                }
                running[key] = Entry(id: id, task: task, waiters: [waiter: continuation])
            }
        } onCancel: {
            Task { await self.cancel(key, waiter) }
        }
        try Task.checkCancellation()
        return result
    }

    func cancelAll() {
        let entries = running
        running.removeAll()
        for entry in entries.values {
            entry.task.cancel()
            for waiter in entry.waiters.values { waiter.resume(throwing: CancellationError()) }
        }
    }

    private func cancel(_ key: String, _ waiter: UUID) {
        guard let continuation = running[key]?.waiters.removeValue(forKey: waiter) else { return }
        if running[key]?.waiters.isEmpty == true {
            running.removeValue(forKey: key)?.task.cancel()
        }
        continuation.resume(throwing: CancellationError())
    }

    private func finish(_ key: String, _ id: UUID, _ result: Result<Value, Error>) {
        guard running[key]?.id == id, let entry = running.removeValue(forKey: key) else { return }
        for continuation in entry.waiters.values { continuation.resume(with: result) }
    }
}
