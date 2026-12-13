import Foundation

/// Only fetch public comments after an explicit tap. No stored session, writes, or third-party hosts.
struct PhoneSongComments {
    struct Comment: Equatable {
        let author: String
        let text: String
        let published: String
    }

    let rows: [Comment]
    let likes: String?

    static func load(_ id: String) async throws -> Self {
        guard let url = PhoneTrackDetails.comments(id),
              let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/next?prettyPrint=false") else {
            throw URLError(.badURL)
        }
        let agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.4 Safari/605.1.15"
        var page = URLRequest(url: url)
        page.setValue(agent, forHTTPHeaderField: "User-Agent")
        page.setValue(YTMusic.language, forHTTPHeaderField: "Accept-Language")
        let html = String(decoding: try await Net.data(page, for: .player), as: UTF8.self)
        try Task.checkCancellation()
        guard let initial = initialData(html) else { throw URLError(.cannotParseResponse) }
        let sections = initial.o("contents", "twoColumnWatchNextResults", "results", "results")?.a("contents") ?? []
        let likes = likeCount(sections)
        let embedded = comments(initial)
        if !embedded.isEmpty { return Self(rows: embedded, likes: likes) }
        guard let token = continuation(sections),
              let version = html.firstMatch(#""INNERTUBE_CLIENT_VERSION"\s*:\s*"([0-9.]+)""#) else {
            return Self(rows: [], likes: likes)
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        request.setValue("1", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(version, forHTTPHeaderField: "X-YouTube-Client-Version")
        let client = ["clientName": "WEB", "clientVersion": version, "hl": YTMusic.language, "gl": YTMusic.region]
        let body: JSONObj = ["context": ["client": client], "continuation": token]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        try Task.checkCancellation()
        let result = try await Net.json(request, for: .player)
        return Self(rows: comments(result), likes: likes)
    }

    static func initialData(_ html: String) -> JSONObj? {
        guard let start = html.range(of: "var ytInitialData = "),
              let scriptEnd = html.range(of: "</script>", range: start.upperBound..<html.endIndex) else { return nil }
        let payload = html[start.upperBound..<scriptEnd.lowerBound]
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ";")))
        return (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? JSONObj
    }

    static func continuation(_ sections: [JSONObj]) -> String? {
        for section in sections {
            guard let items = section.o("itemSectionRenderer"),
                  items.s("sectionIdentifier") == "comment-item-section" || items.s("targetId") == "comments-section"
            else { continue }
            for row in items.a("contents") {
                if let token = row.o("continuationItemRenderer", "continuationEndpoint", "continuationCommand")?.s("token") {
                    return token
                }
            }
        }
        return nil
    }

    private static func likeCount(_ sections: [JSONObj]) -> String? {
        for section in sections {
            let buttons = section.o("videoPrimaryInfoRenderer", "videoActions", "menuRenderer")?.a("topLevelButtons") ?? []
            for button in buttons {
                if let title = button.o("segmentedLikeDislikeButtonViewModel", "likeButtonViewModel", "likeButtonViewModel",
                                        "toggleButtonViewModel", "toggleButtonViewModel", "defaultButtonViewModel",
                                        "buttonViewModel")?.s("title"), title.contains(where: { $0.isNumber }) {
                    return title
                }
            }
        }
        return nil
    }

    static func comments(_ response: JSONObj) -> [Comment] {
        var result: [Comment] = []
        for mutation in response.o("frameworkUpdates", "entityBatchUpdate")?.a("mutations") ?? [] {
            guard let entry = mutation.o("payload", "commentEntityPayload"),
                  let text = entry.o("properties", "content")?.s("content") else { continue }
            let author = entry.o("author")?.s("displayName") ?? ""
            let timestamp = entry.o("properties")?.s("publishedTime") ?? ""
            result.append(Comment(author: author, text: text, published: timestamp))
        }
        if result.isEmpty {
            for command in response.a("onResponseReceivedEndpoints") {
                let continuation = command.o("reloadContinuationItemsCommand") ?? command.o("appendContinuationItemsAction")
                for row in continuation?.a("continuationItems") ?? [] {
                    guard let comment = row.o("commentThreadRenderer", "comment", "commentRenderer") else { continue }
                    let text = YTParser.text(comment.o("contentText"))
                    guard !text.isEmpty else { continue }
                    result.append(Comment(author: YTParser.text(comment.o("authorText")), text: text,
                                          published: YTParser.text(comment.o("publishedTimeText"))))
                }
            }
        }
        return Array(result.prefix(20))
    }
}
