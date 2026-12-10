enum HomeRecommendations {
    /// Counts a play after 30 seconds, or 90% of a shorter track, as in StatsView.
    static func frequentSongs(plays: [PlayRecord], songs: [String: Song], limit: Int) -> [Song] {
        guard limit > 0 else { return [] }
        var ranked: [String: (count: Int, latest: Int64)] = [:]
        for play in plays {
            guard let song = songs[play.song] else { continue }
            let duration = song.duration ?? 0
            let threshold: Int64 = (1..<30).contains(duration) ? Int64(duration) * 900 : 30_000
            guard play.ms >= threshold else { continue }
            let previous = ranked[play.song] ?? (count: 0, latest: play.at)
            ranked[play.song] = (previous.count + 1, max(previous.latest, play.at))
        }

        return ranked.sorted { left, right in
            if left.value.count != right.value.count { return left.value.count > right.value.count }
            if left.value.latest != right.value.latest { return left.value.latest > right.value.latest }
            return left.key < right.key
        }
        .prefix(limit)
        .compactMap { songs[$0.key] }
    }
}
