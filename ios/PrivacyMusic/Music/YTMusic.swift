import Foundation

/// A small YouTube Music (WEB_REMIX) client, like the Android app's YouTubeMusic.kt.
/// Guest requests only: no account, no cookies. YouTube hands out a visitorData token that "load more" needs; it is
/// kept in memory only (gone when the app closes) and never written to disk.
actor YTMusic {
    static let shared = YTMusic()
    private static let origin = "https://music.youtube.com"
    private static let clientName = "WEB_REMIX"
    private static let clientID = "67"
    private static let clientVersion = "1.20251110.01.00"
    private var visitorData: String?

    static var language: String {
        let lang = I18n.current
        return lang == "zh" ? "zh-CN" : lang
    }
    static var region: String {
        let selected = UserDefaults.standard.string(forKey: "phone.region") ?? "global"
        if selected == "device" { return Locale.current.region?.identifier ?? "US" }
        return selected.count == 2 ? selected : "US"
    }

    func resetVisitor() { visitorData = nil }

    func post(_ endpoint: String, _ body: JSONObj) async throws -> JSONObj {
        var body = body
        var client: JSONObj = ["clientName": Self.clientName, "clientVersion": Self.clientVersion, "hl": Self.language, "gl": Self.region]
        if let visitorData { client["visitorData"] = visitorData }
        body["context"] = ["client": client, "user": ["lockedSafetyMode": false]]
        var request = URLRequest(url: URL(string: "\(Self.origin)/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.origin, forHTTPHeaderField: "Origin")
        request.setValue(Self.origin + "/", forHTTPHeaderField: "Referer")
        request.setValue(Self.clientID, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(Self.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(Self.language, forHTTPHeaderField: "Accept-Language")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        if let visitorData { request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        let json = try await Net.json(request)
        if visitorData == nil, let v = json.o("responseContext")?.s("visitorData") { visitorData = v }
        return json
    }

    func home() async throws -> Page { try await browse("FEmusic_home") }

    func browse(_ browseId: String, params: String? = nil) async throws -> Page {
        var body: JSONObj = ["browseId": browseId]
        if let params { body["params"] = params }
        let page = YTParser.page(try await post("browse", body), browseId: browseId)
        // Album playlists (OLAK5uy_…) answer without a header: show the album page instead.
        if page.header == nil, browseId.hasPrefix("VLOLAK5uy_"), let albumId = page.songs.compactMap({ $0.album?.id }).first {
            return try await browse(albumId)
        }
        return page
    }

    func search(_ query: String) async throws -> [Shelf] {
        YTParser.search(try await post("search", ["query": query]))
    }

    func suggestions(_ input: String) async throws -> [String] {
        YTParser.suggestions(try await post("music/get_search_suggestions", ["input": input]))
    }

    /// What YouTube Music would play: a song's radio (playlistId "RDAMVM<id>") or a playlist / album.
    func queue(videoId: String? = nil, playlistId: String? = nil, params: String? = nil) async throws -> (songs: [Song], continuation: String?) {
        var body: JSONObj = ["enablePersistentPlaylistPanel": true, "isAudioOnly": true, "tunerSettingValue": "AUTOMIX_SETTING_NORMAL"]
        if let videoId { body["videoId"] = videoId }
        if let playlistId { body["playlistId"] = playlistId }
        if let params { body["params"] = params }
        return YTParser.watch(try await post("next", body))
    }

    func queueContinuation(_ token: String) async throws -> (songs: [Song], continuation: String?) {
        YTParser.watchContinuation(try await post("next", ["continuation": token, "enablePersistentPlaylistPanel": true, "isAudioOnly": true]))
    }

    /// All songs of a playlist or album (follows "load more" a few times).
    func playlistSongs(_ playlistId: String, limit: Int = 300) async throws -> [Song] {
        var (songs, token) = try await queue(playlistId: playlistId)
        var rounds = 0
        while let t = token, songs.count < limit, rounds < 6 {
            let more = try await queueContinuation(t)
            if more.songs.isEmpty { break }
            songs += more.songs; token = more.continuation; rounds += 1
        }
        var seen = Set<String>()
        return songs.filter { seen.insert($0.id).inserted }
    }

    func lyrics(_ videoId: String) async throws -> (text: String, source: String)? {
        let next = try await post("next", ["videoId": videoId, "isAudioOnly": true])
        guard let id = YTParser.lyricsBrowseId(next) else { return nil }
        return YTParser.lyrics(try await post("browse", ["browseId": id]))
    }

    /// Titles and artists for songs that came as bare ids (a shared playlist link), 50 at a time.
    func songs(ids: [String]) async throws -> [Song] {
        var found: [String: Song] = [:]
        var i = 0
        while i < ids.count {
            let chunk = Array(ids[i..<min(i + 50, ids.count)])
            let json = try await post("music/get_queue", ["videoIds": chunk])
            for q in json.a("queueDatas") {
                if let content = q["content"] as? JSONObj, let s = YTParser.item(content)?.song { found[s.id] = s }
            }
            i += 50
        }
        return ids.compactMap { found[$0] }
    }

    func radio(_ videoId: String) async throws -> [Song] {
        try await queue(videoId: videoId, playlistId: "RDAMVM" + videoId).songs
    }
}
