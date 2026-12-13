import Foundation

/// Sharing a playlist so it arrives as a playlist — the same two formats as the phone and the computer:
/// a link `https://www.youtube.com/watch_videos?video_ids=…&title=…` (a playlist in YouTube for anyone, a playlist
/// to save in Privacy Music), and a file `<name>.pmplaylist.json` with all titles and artists.
enum PlaylistShare {
    static func isID(_ s: String) -> Bool {
        s.count == 11 && s.allSatisfy { $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || $0 == "-" || $0 == "_" }
    }

    static func link(name: String, songs: [Song]) -> URL? {
        var ids: [String] = []
        for s in songs where isID(s.id) && !ids.contains(s.id) { ids.append(s.id) }
        guard !ids.isEmpty else { return nil }
        var c = URLComponents(string: "https://www.youtube.com/watch_videos")!
        c.queryItems = [URLQueryItem(name: "video_ids", value: ids.joined(separator: ",")), URLQueryItem(name: "title", value: name)]
        return c.url
    }

    /// (name, video ids) from a shared link anywhere in the text.
    static func parseLink(_ text: String) -> (name: String, ids: [String])? {
        guard let start = text.range(of: "watch_videos?") else { return nil }
        let rest = text[start.upperBound...].split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init) ?? ""
        let q = StreamResolver.query(rest)
        var ids: [String] = []
        for id in (q["video_ids"] ?? "").split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where isID(id) && !ids.contains(id) { ids.append(id) }
        guard !ids.isEmpty else { return nil }
        return (String((q["title"] ?? "").trimmingCharacters(in: .whitespaces).prefix(120)), ids)
    }

    // The file uses the phone's song JSON: {"id", "title", "artists": [{"n", "i"}], "album": {"n", "i"}, "duration", "thumb"}.
    static func wire(_ s: Song) -> JSONObj {
        func ref(_ a: NameRef) -> JSONObj { var r: JSONObj = ["n": a.name]; if let i = a.id { r["i"] = i }; return r }
        var o: JSONObj = ["id": s.id, "title": s.title, "artists": s.artists.map(ref), "duration": s.duration ?? -1]
        if let year = s.year { o["year"] = year }
        if let a = s.album { o["album"] = ref(a) }
        if let t = s.thumbnail { o["thumb"] = t }
        return o
    }

    static func song(_ o: JSONObj) -> Song? {
        guard let id = o.s("id"), !id.hasPrefix("content:"), !id.hasPrefix("file:") else { return nil }
        func ref(_ x: JSONObj) -> NameRef { NameRef(name: x.s("n") ?? "", id: x.s("i").flatMap { $0 == "null" ? nil : $0 }) }
        let duration = (o["duration"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        return Song(id: id, title: o.s("title") ?? "", artists: o.a("artists").map(ref), album: (o["album"] as? JSONObj).map(ref),
                    duration: duration, thumbnail: o.s("thumb").flatMap { $0 == "null" ? nil : $0 }, year: o["year"] as? Int)
    }

    static func fileData(name: String, description: String, songs: [Song]) -> Data {
        let o: JSONObj = ["pm": "playlist", "v": 1, "name": name, "desc": description, "songs": songs.map(wire)]
        return (try? JSONSerialization.data(withJSONObject: o)) ?? Data()
    }

    static func parseFile(_ data: Data) -> (name: String, description: String, songs: [Song])? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? JSONObj, o.s("pm") == "playlist" else { return nil }
        return (String((o.s("name") ?? "").prefix(120)), String((o.s("desc") ?? "").prefix(2000)), o.a("songs").compactMap(song))
    }

    /// Writes the playlist file into the temporary folder for the share sheet.
    static func fileURL(name: String, description: String, songs: [Song]) -> URL {
        let safe = String(name.map { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" || $0 == "_" ? $0 : "_" }).trimmingCharacters(in: .whitespaces)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((safe.isEmpty ? "playlist" : safe) + ".pmplaylist.json")
        try? fileData(name: name, description: description, songs: songs).write(to: url, options: .atomic)
        return url
    }

    static func asText(name: String, songs: [Song]) -> String {
        var out = name + "\n\n"
        for (i, s) in songs.enumerated() { out += "\(i + 1). \(s.artistText) — \(s.title)  https://music.youtube.com/watch?v=\(s.id)\n" }
        return out
    }
}
