import Foundation

/// Turns YouTube Music (WEB_REMIX) answers into the app's models. Same rules as the Android app's Parser.kt:
/// every page (home, album, artist, playlist, search) is a header plus shelves of items.
enum YTParser {
    static func text(_ o: JSONObj?) -> String {
        guard let o else { return "" }
        if let simple = o.s("simpleText") { return simple }
        return o.a("runs").map { ($0["text"] as? String) ?? "" }.joined()
    }

    /// The largest thumbnail inside any thumbnail renderer shape.
    static func thumbnail(_ o: JSONObj?) -> String? {
        func find(_ x: Any?) -> [JSONObj]? {
            guard let obj = x as? JSONObj else { return nil }
            if let list = obj["thumbnails"] as? [Any] { return list.compactMap { $0 as? JSONObj } }
            for (key, value) in obj where key != "thumbnailOverlay" && key != "overlay" {
                if let found = find(value) { return found }
            }
            return nil
        }
        let best = find(o)?.max { (($0["width"] as? Int) ?? 0) < (($1["width"] as? Int) ?? 0) }
        guard let url = best?.s("url"), url.hasPrefix("http") else { return nil }
        return url
    }

    /// A bigger copy from Google's image servers (same host, only a size suffix changes).
    static func resize(_ url: String?, _ size: Int) -> String? {
        guard let url else { return nil }
        guard url.contains("googleusercontent.com") || url.contains("ggpht.com") else { return url }
        if let range = url.range(of: #"=w\d+-h\d+.*$"#, options: .regularExpression) {
            return url.replacingCharacters(in: range, with: "=w\(size)-h\(size)-l90-rj")
        }
        return url.contains("=") ? url : url + "=w\(size)-h\(size)-l90-rj"
    }

    static func endpoint(_ o: JSONObj?) -> Endpoint? {
        guard let o else { return nil }
        if let b = o["browseEndpoint"] as? JSONObj, let id = b.s("browseId") {
            let pageType = b.o("browseEndpointContextSupportedConfigs", "browseEndpointContextMusicConfig")?.s("pageType")
            return .browse(id: id, params: b.s("params"), pageType: pageType)
        }
        if let w = o["watchEndpoint"] as? JSONObj { return .watch(videoId: w.s("videoId"), playlistId: w.s("playlistId"), params: w.s("params")) }
        if let w = o["watchPlaylistEndpoint"] as? JSONObj { return .watch(videoId: nil, playlistId: w.s("playlistId"), params: w.s("params")) }
        if let q = o["searchEndpoint"] as? JSONObj, let query = q.s("query") { return .search(query: query) }
        return nil
    }

    private static func isArtist(_ id: String, _ type: String?) -> Bool {
        type == "MUSIC_PAGE_TYPE_ARTIST" || type == "MUSIC_PAGE_TYPE_USER_CHANNEL" || (type == nil && id.hasPrefix("UC"))
    }
    private static func isAlbum(_ id: String, _ type: String?) -> Bool { type == "MUSIC_PAGE_TYPE_ALBUM" || (type == nil && id.hasPrefix("MPRE")) }
    private static func isPlaylist(_ id: String, _ type: String?) -> Bool {
        type == "MUSIC_PAGE_TYPE_PLAYLIST" || (type == nil && (id.hasPrefix("VL") || id.hasPrefix("PL")))
    }

    static func duration(_ s: String?) -> Int? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), s.range(of: #"^(\d+:)?\d{1,2}:\d{2}$"#, options: .regularExpression) != nil else { return nil }
        return s.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    private struct Meta { var artists: [NameRef] = []; var album: NameRef?; var duration: Int?; var year: String?; var rest: String = "" }

    /// Splits subtitle runs ("Artist & Artist • Album • 3:21") into fields.
    private static func meta(_ runs: [JSONObj], dropLabel: Bool) -> Meta {
        var groups: [[JSONObj]] = [[]]
        for r in runs {
            let t = (r["text"] as? String) ?? ""
            if t == " • " || t == " · " || t == "•" { groups.append([]) } else { groups[groups.count - 1].append(r) }
        }
        groups.removeAll { $0.isEmpty }
        var m = Meta()
        var rest: [String] = []
        for (gi, g) in groups.enumerated() {
            let joined = g.map { ($0["text"] as? String) ?? "" }.joined().trimmingCharacters(in: .whitespaces)
            if g.contains(where: { $0["navigationEndpoint"] != nil }) {
                for r in g {
                    let t = (r["text"] as? String) ?? ""
                    guard case .browse(let id, _, let type)? = endpoint(r["navigationEndpoint"] as? JSONObj) else { continue }
                    if isAlbum(id, type) { m.album = NameRef(name: t, id: id) } else { m.artists.append(NameRef(name: t, id: id)) }
                }
            } else if let d = duration(joined) {
                m.duration = d
            } else if joined.range(of: #"^\d{4}$"#, options: .regularExpression) != nil {
                m.year = joined
            } else if gi == 0 && dropLabel && groups.count > 1 {
                continue // "Song" / "Album" type label in search results
            } else {
                rest.append(joined)
            }
        }
        m.rest = rest.joined(separator: " • ")
        return m
    }

    private static func flexRuns(_ item: JSONObj, _ i: Int) -> [JSONObj] {
        let columns = item.a("flexColumns")
        guard i < columns.count else { return [] }
        return columns[i].o("musicResponsiveListItemFlexColumnRenderer", "text")?.a("runs") ?? []
    }

    private static func isVideo(_ nav: JSONObj?) -> Bool {
        guard let t = nav?.o("watchEndpoint", "watchEndpointMusicSupportedConfigs", "watchEndpointMusicConfig")?.s("musicVideoType") else { return false }
        return t != "MUSIC_VIDEO_TYPE_ATV"
    }

    private static func overlayPlaylistId(_ item: JSONObj) -> String? {
        let play = item.o("thumbnailOverlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer", "playNavigationEndpoint")
        if case .watch(_, let pid, _)? = endpoint(play) { return pid }
        return nil
    }

    // MARK: items

    static func item(_ w: JSONObj, search: Bool = false) -> Item? {
        if let r = w["musicResponsiveListItemRenderer"] as? JSONObj { return responsive(r, search: search) }
        if let r = w["musicTwoRowItemRenderer"] as? JSONObj { return twoRow(r) }
        if let r = w["playlistPanelVideoRenderer"] as? JSONObj { return panel(r).map(Item.song) }
        if let r = w.o("playlistPanelVideoWrapperRenderer", "primaryRenderer") { return item(r) }
        return nil
    }

    private static func responsive(_ r: JSONObj, search: Bool) -> Item? {
        let titleRuns = flexRuns(r, 0)
        let title = titleRuns.map { ($0["text"] as? String) ?? "" }.joined().trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        let thumb = thumbnail(r["thumbnail"] as? JSONObj)
        let titleNav = titleRuns.first?["navigationEndpoint"] as? JSONObj
        var videoId = r.o("playlistItemData")?.s("videoId")
        if videoId == nil, case .watch(let v, _, _)? = endpoint(titleNav) { videoId = v }
        if videoId == nil, case .watch(let v, _, _)? = endpoint(r.o("overlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer", "playNavigationEndpoint")) { videoId = v }
        let nav = endpoint(r["navigationEndpoint"] as? JSONObj)
        var navIsWatchOrNil = true
        if case .browse? = nav { navIsWatchOrNil = false }
        if let videoId, navIsWatchOrNil {
            var columns: [JSONObj] = []
            for i in 1..<max(1, r.a("flexColumns").count) {
                if i > 1 { columns.append(["text": " • "]) }
                columns += flexRuns(r, i)
            }
            let m = meta(columns, dropLabel: search)
            let fixed = r.a("fixedColumns").map { text($0.o("musicResponsiveListItemFixedColumnRenderer", "text")) }
            return .song(Song(id: videoId, title: title, artists: m.artists, album: m.album,
                              duration: m.duration ?? fixed.compactMap { duration($0) }.first, thumbnail: thumb, isVideo: isVideo(titleNav), year: m.year.flatMap(Int.init)))
        }
        var browse: (String, String?)?
        if case .browse(let id, _, let type)? = nav { browse = (id, type) }
        else if case .browse(let id, _, let type)? = endpoint(titleNav) { browse = (id, type) }
        guard let found = browse else { return nil }
        let (id, type) = found
        let m = meta(flexRuns(r, 1), dropLabel: search)
        var parts: [String] = []
        if !m.artists.isEmpty { parts.append(m.artists.map(\.name).joined(separator: ", ")) }
        if let y = m.year { parts.append(y) }
        if !m.rest.isEmpty { parts.append(m.rest) }
        let subtitle = parts.joined(separator: " • ")
        if isArtist(id, type) { return .artist(ArtistItem(browseId: id, name: title, subtitle: m.rest.isEmpty ? subtitle : m.rest, thumbnail: thumb)) }
        if isAlbum(id, type) { return .album(AlbumItem(browseId: id, playlistId: overlayPlaylistId(r), title: title, subtitle: subtitle, thumbnail: thumb)) }
        return .playlist(PlaylistItem(browseId: id, title: title, subtitle: subtitle, thumbnail: thumb,
                                      playlistId: overlayPlaylistId(r) ?? (id.hasPrefix("VL") ? String(id.dropFirst(2)) : id)))
    }

    private static func twoRow(_ r: JSONObj) -> Item? {
        let title = text(r["title"] as? JSONObj).trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        let thumb = thumbnail(r["thumbnailRenderer"] as? JSONObj)
        let m = meta(r.o("subtitle")?.a("runs") ?? [], dropLabel: false)
        let subtitle = text(r["subtitle"] as? JSONObj)
        let navObj = r["navigationEndpoint"] as? JSONObj
        switch endpoint(navObj) {
        case .watch(let v, let pid, _)?:
            if let v { return .song(Song(id: v, title: title, artists: m.artists, album: m.album, duration: m.duration, thumbnail: thumb, isVideo: isVideo(navObj), year: m.year.flatMap(Int.init))) }
            guard let pid else { return nil }
            return .playlist(PlaylistItem(browseId: "VL" + pid, title: title, subtitle: subtitle, thumbnail: thumb, playlistId: pid))
        case .browse(let id, _, let type)?:
            if isArtist(id, type) { return .artist(ArtistItem(browseId: id, name: title, subtitle: subtitle, thumbnail: thumb)) }
            if isAlbum(id, type) { return .album(AlbumItem(browseId: id, playlistId: overlayPlaylistId(r), title: title, subtitle: subtitle, thumbnail: thumb)) }
            if isPlaylist(id, type) {
                return .playlist(PlaylistItem(browseId: id, title: title, subtitle: subtitle, thumbnail: thumb,
                                              playlistId: overlayPlaylistId(r) ?? (id.hasPrefix("VL") ? String(id.dropFirst(2)) : id)))
            }
            return nil
        default:
            return nil
        }
    }

    static func panel(_ r: JSONObj) -> Song? {
        guard let id = r.s("videoId") else { return nil }
        let m = meta(r.o("longBylineText")?.a("runs") ?? [], dropLabel: false)
        return Song(id: id, title: text(r["title"] as? JSONObj), artists: m.artists, album: m.album,
                    duration: duration(text(r["lengthText"] as? JSONObj)), thumbnail: thumbnail(r["thumbnail"] as? JSONObj),
                    isVideo: isVideo(r["navigationEndpoint"] as? JSONObj), year: m.year.flatMap(Int.init))
    }

    // MARK: shelves

    static func shelf(_ section: JSONObj, search: Bool = false) -> Shelf? {
        if let c = section["musicCarouselShelfRenderer"] as? JSONObj {
            let h = c.o("header", "musicCarouselShelfBasicHeaderRenderer")
            let items = c.a("contents").compactMap { item($0) }
            guard !items.isEmpty else { return nil }
            let listy = c.a("contents").first?["musicResponsiveListItemRenderer"] != nil
            let title = text(h?["title"] as? JSONObj)
            return Shelf(title: title.isEmpty ? nil : title, items: items, style: listy ? .list : .carousel)
        }
        if let s = section["musicShelfRenderer"] as? JSONObj {
            let items = s.a("contents").compactMap { item($0, search: search) }
            guard !items.isEmpty else { return nil }
            let title = text(s["title"] as? JSONObj)
            return Shelf(title: title.isEmpty ? nil : title, items: items, style: .list)
        }
        if let s = section["musicPlaylistShelfRenderer"] as? JSONObj {
            let items = s.a("contents").compactMap { item($0) }
            return items.isEmpty ? nil : Shelf(title: nil, items: items, style: .list)
        }
        if let g = section["gridRenderer"] as? JSONObj {
            let items = g.a("items").compactMap { item($0) }
            guard !items.isEmpty else { return nil }
            let title = text(g.o("header", "gridHeaderRenderer", "title"))
            return Shelf(title: title.isEmpty ? nil : title, items: items, style: .carousel)
        }
        if let c = section["musicCardShelfRenderer"] as? JSONObj {
            let titleRun = c.o("title")?.a("runs").first
            let e = endpoint(titleRun?["navigationEndpoint"] as? JSONObj) ?? endpoint(c["onTap"] as? JSONObj)
            let thumb = thumbnail(c["thumbnail"] as? JSONObj)
            let title = text(c["title"] as? JSONObj)
            let m = meta(c.o("subtitle")?.a("runs") ?? [], dropLabel: true)
            let subtitle = text(c["subtitle"] as? JSONObj)
            var main: Item?
            switch e {
            case .watch(let v?, _, _)?:
                main = .song(Song(id: v, title: title, artists: m.artists, album: m.album, duration: m.duration, thumbnail: thumb, year: m.year.flatMap(Int.init)))
            case .browse(let id, _, let type)?:
                if isArtist(id, type) { main = .artist(ArtistItem(browseId: id, name: title, subtitle: subtitle, thumbnail: thumb)) }
                else if isAlbum(id, type) { main = .album(AlbumItem(browseId: id, title: title, subtitle: subtitle, thumbnail: thumb)) }
                else { main = .playlist(PlaylistItem(browseId: id, title: title, subtitle: subtitle, thumbnail: thumb)) }
            default:
                main = nil
            }
            let items = (main.map { [$0] } ?? []) + c.a("contents").compactMap { item($0, search: true) }
            guard !items.isEmpty else { return nil }
            let header = text(c.o("header", "musicCardShelfHeaderBasicRenderer", "title"))
            return Shelf(title: header.isEmpty ? nil : header, items: items, style: .list, isTopResult: true)
        }
        if let s = section["itemSectionRenderer"] as? JSONObj {
            let items = s.a("contents").compactMap { item($0, search: search) }
            return items.isEmpty ? nil : Shelf(title: nil, items: items, style: .list)
        }
        return nil
    }

    static func shelves(_ sectionList: JSONObj?, search: Bool = false) -> [Shelf] {
        var out: [Shelf] = []
        for s in (sectionList?.a("contents") ?? []).compactMap({ shelf($0, search: search) }) {
            // Consecutive untitled list sections (new-style search results) become one.
            if let last = out.last, last.title == nil, s.title == nil, last.style == .list, s.style == .list, !last.isTopResult {
                out[out.count - 1].items += s.items
            } else {
                out.append(s)
            }
        }
        return out
    }

    // MARK: pages

    static func header(_ o: JSONObj?, browseId: String) -> PageHeader? {
        guard let o else { return nil }
        let kind: PageKind = browseId.hasPrefix("MPRE") ? .album
            : (browseId.hasPrefix("VL") || browseId.hasPrefix("PL") || browseId.hasPrefix("RD") || browseId.hasPrefix("OLAK")) ? .playlist
            : browseId.hasPrefix("UC") ? .artist : .other
        if let h = o["musicResponsiveHeaderRenderer"] as? JSONObj {
            var playlist: String?
            for b in h.a("buttons") {
                if case .watch(_, let pid?, _)? = endpoint(b.o("musicPlayButtonRenderer", "playNavigationEndpoint")) { playlist = pid }
            }
            let desc = text(h.o("description", "musicDescriptionShelfRenderer", "description"))
            return PageHeader(title: text(h["title"] as? JSONObj), subtitle: text(h["straplineTextOne"] as? JSONObj).isEmpty ? text(h["subtitle"] as? JSONObj) : text(h["straplineTextOne"] as? JSONObj) + " • " + text(h["subtitle"] as? JSONObj),
                              secondSubtitle: text(h["secondSubtitle"] as? JSONObj), description: desc.isEmpty ? nil : desc,
                              thumbnail: thumbnail(h["thumbnail"] as? JSONObj), playlistId: playlist, kind: kind)
        }
        if let h = (o["musicImmersiveHeaderRenderer"] as? JSONObj) ?? (o["musicVisualHeaderRenderer"] as? JSONObj) {
            var radio: String?
            if case .watch(_, let pid?, _)? = endpoint(h.o("startRadioButton", "buttonRenderer", "navigationEndpoint")) { radio = pid }
            var play: String?
            if case .watch(_, let pid?, _)? = endpoint(h.o("playButton", "buttonRenderer", "navigationEndpoint")) { play = pid }
            let desc = text(h["description"] as? JSONObj)
            return PageHeader(title: text(h["title"] as? JSONObj),
                              subtitle: text(h.o("subscriptionButton", "subscribeButtonRenderer", "longSubscriberCountText")),
                              secondSubtitle: text(h["monthlyListenerCount"] as? JSONObj), description: desc.isEmpty ? nil : desc,
                              thumbnail: thumbnail(h["thumbnail"] as? JSONObj) ?? thumbnail(h["foregroundThumbnail"] as? JSONObj),
                              playlistId: play, radioPlaylistId: radio, kind: .artist)
        }
        if let h = (o["musicDetailHeaderRenderer"] as? JSONObj) ?? o.o("musicEditablePlaylistDetailHeaderRenderer", "header", "musicDetailHeaderRenderer") {
            let desc = text(h["description"] as? JSONObj)
            return PageHeader(title: text(h["title"] as? JSONObj), subtitle: text(h["subtitle"] as? JSONObj),
                              secondSubtitle: text(h["secondSubtitle"] as? JSONObj), description: desc.isEmpty ? nil : desc,
                              thumbnail: thumbnail(h["thumbnail"] as? JSONObj), kind: kind)
        }
        if let inner = o.o("musicEditablePlaylistDetailHeaderRenderer", "header") { return header(inner, browseId: browseId) }
        return nil
    }

    static func page(_ json: JSONObj, browseId: String) -> Page {
        let contents = json["contents"] as? JSONObj
        var head = header(json["header"] as? JSONObj, browseId: browseId)
        var sectionList: JSONObj?
        var shelvesOut: [Shelf] = []
        if let single = contents?.o("singleColumnBrowseResultsRenderer")?.a("tabs").first?.o("tabRenderer", "content", "sectionListRenderer") {
            sectionList = single
        }
        if let two = contents?["twoColumnBrowseResultsRenderer"] as? JSONObj {
            let primary = two.a("tabs").first?.o("tabRenderer", "content", "sectionListRenderer")
            for s in primary?.a("contents") ?? [] {
                if head == nil { head = header(s, browseId: browseId) }
                if s["musicResponsiveHeaderRenderer"] == nil && s["musicEditablePlaylistDetailHeaderRenderer"] == nil, let sh = shelf(s) { shelvesOut.append(sh) }
            }
            sectionList = two.o("secondaryContents", "sectionListRenderer")
        }
        if let list = contents?["sectionListRenderer"] as? JSONObj { sectionList = list }
        shelvesOut += shelves(sectionList)
        if var h = head, h.playlistId == nil, h.kind == .playlist || h.kind == .album, browseId.hasPrefix("VL") {
            h.playlistId = String(browseId.dropFirst(2)); head = h
        }
        // Album tracks don't repeat the cover, artists and album: fill them in like the official client shows them.
        if let h = head, h.kind == .album, let first = shelvesOut.firstIndex(where: { $0.style == .list }) {
            let artists = h.subtitle.isEmpty ? [] : [NameRef(name: h.subtitle.components(separatedBy: " • ").first ?? "", id: nil)]
            shelvesOut[first].items = shelvesOut[first].items.map { item in
                guard var s = item.song else { return item }
                if s.thumbnail == nil { s.thumbnail = h.thumbnail }
                if s.album == nil { s.album = NameRef(name: h.title, id: browseId) }
                if s.artists.isEmpty { s.artists = artists }
                if s.year == nil {
                    let last = h.subtitle.components(separatedBy: "•").last?.trimmingCharacters(in: .whitespaces) ?? ""
                    if let year = Int(last), (1900...2100).contains(year) { s.year = year }
                }
                return .song(s)
            }
        }
        return Page(header: head, shelves: shelvesOut)
    }

    static func search(_ json: JSONObj) -> [Shelf] {
        let tab = json.o("contents", "tabbedSearchResultsRenderer")?.a("tabs").first?.o("tabRenderer", "content", "sectionListRenderer")
            ?? json.o("contents", "sectionListRenderer")
        return shelves(tab, search: true)
    }

    static func suggestions(_ json: JSONObj) -> [String] {
        var out: [String] = []
        for section in json.a("contents").compactMap({ $0["searchSuggestionsSectionRenderer"] as? JSONObj }) {
            for c in section.a("contents") {
                if let r = c["searchSuggestionRenderer"] as? JSONObj, case .search(let q)? = endpoint(r["navigationEndpoint"] as? JSONObj) { out.append(q) }
            }
        }
        return out
    }

    /// The queue YouTube Music plays for a song or playlist ("next" answer), and the continuation token.
    static func watch(_ json: JSONObj) -> (songs: [Song], continuation: String?) {
        let tabs = json.o("contents", "singleColumnMusicWatchNextResultsRenderer", "tabbedRenderer", "watchNextTabbedResultsRenderer")?.a("tabs") ?? []
        let panel = tabs.first?.o("tabRenderer", "content", "musicQueueRenderer", "content", "playlistPanelRenderer")
        let songs = (panel?.a("contents") ?? []).compactMap { item($0)?.song }
        let token = panel?.a("continuations").first.flatMap { ($0["nextRadioContinuationData"] as? JSONObj ?? $0["nextContinuationData"] as? JSONObj)?.s("continuation") }
        return (songs, token)
    }

    /// The lyrics tab of a "next" answer (a browse id), if YouTube Music has lyrics for the song.
    static func lyricsBrowseId(_ json: JSONObj) -> String? {
        let tabs = json.o("contents", "singleColumnMusicWatchNextResultsRenderer", "tabbedRenderer", "watchNextTabbedResultsRenderer")?.a("tabs") ?? []
        for t in tabs {
            if case .browse(let id, _, let type)? = endpoint(t.o("tabRenderer", "endpoint")), type == "MUSIC_PAGE_TYPE_TRACK_LYRICS" { return id }
        }
        return nil
    }

    /// Lyrics text and their source line ("Source: …").
    static func lyrics(_ json: JSONObj) -> (text: String, source: String)? {
        for s in json.o("contents", "sectionListRenderer")?.a("contents") ?? [] {
            if let d = s["musicDescriptionShelfRenderer"] as? JSONObj {
                let t = text(d["description"] as? JSONObj)
                if !t.isEmpty { return (t, text(d["footer"] as? JSONObj)) }
            }
        }
        return nil
    }

    static func watchContinuation(_ json: JSONObj) -> (songs: [Song], continuation: String?) {
        guard let p = json.o("continuationContents", "playlistPanelContinuation") else { return ([], nil) }
        let songs = p.a("contents").compactMap { item($0)?.song }
        let token = p.a("continuations").first.flatMap { ($0["nextRadioContinuationData"] as? JSONObj ?? $0["nextContinuationData"] as? JSONObj)?.s("continuation") }
        return (songs, token)
    }
}
