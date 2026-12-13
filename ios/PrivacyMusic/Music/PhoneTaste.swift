import Foundation
import Combine

/// A seed can be picked offline, before the catalogue supplies its portrait and channel.
struct TasteArtist: Codable, Identifiable, Hashable {
    var name: String
    var browseID: String?
    var thumbnail: String?
    var id: String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    func matches(_ other: Self) -> Bool {
        if let browseID, let otherChannel = other.browseID { return browseID == otherChannel }
        return id == other.id
    }

    static func unique(_ artists: [Self]) -> [Self] {
        var names = Set<String>()
        var channels = Set<String>()
        return artists.filter {
            guard !$0.id.isEmpty, names.insert($0.id).inserted else { return false }
            if let channel = $0.browseID { return channels.insert(channel).inserted }
            return true
        }
    }

    private static let families = [
        ["Linkin Park", "Evanescence", "Bring Me The Horizon", "Paramore", "System Of A Down", "Korn"],
        ["Billie Eilish", "Lana Del Rey", "Olivia Rodrigo", "Sabrina Carpenter", "Taylor Swift", "Lorde"],
        ["Океан Ельзи", "The Hardkiss", "Бумбокс", "Один в каное", "Без Обмежень", "Скрябін"],
        ["The Weeknd", "SZA", "Frank Ocean", "Bruno Mars", "Rihanna", "Ariana Grande"],
        ["Arctic Monkeys", "The Neighbourhood", "The 1975", "Tame Impala", "Gorillaz", "Radiohead"],
        ["Kendrick Lamar", "Tyler, The Creator", "J. Cole", "Travis Scott", "Eminem", "Drake"],
        ["KOLA", "Klavdia Petrivna", "Jerry Heil", "DOROFEEVA", "alyona alyona", "YAKTAK"],
        ["Daft Punk", "The Chemical Brothers", "Justice", "Disclosure", "Fred again..", "Skrillex"],
        ["BLACKPINK", "BTS", "Stray Kids", "aespa", "TWICE", "NewJeans"],
        ["Queen", "David Bowie", "Pink Floyd", "AC/DC", "Led Zeppelin", "Metallica"],
        ["Bad Bunny", "KAROL G", "J Balvin", "Shakira", "ROSALÍA", "Rauw Alejandro"],
        ["Adele", "Coldplay", "Ed Sheeran", "Harry Styles", "Sam Smith", "Dua Lipa"]
    ]
    static let seeds = families.map { TasteArtist(name: $0[0]) }

    static func neighbours(of artist: Self) -> [Self] {
        guard let group = families.first(where: { $0.contains(where: { $0.lowercased() == artist.id }) }) else { return [] }
        return group.map { Self(name: $0) }.filter { !$0.matches(artist) }
    }

    static func catalogue(_ shelves: [Shelf], includeCredits: Bool = false) -> [Self] {
        let items = shelves.flatMap(\.items)
        var artists = items.compactMap { item -> Self? in
            guard case .artist(let a) = item else { return nil }
            return Self(name: a.name, browseID: a.browseId, thumbnail: a.thumbnail)
        }
        if includeCredits {
            for song in items.compactMap(\.song) {
                for ref in song.artists where ref.id != nil {
                    artists.append(Self(name: ref.name, browseID: ref.id))
                }
            }
        }
        return unique(artists)
    }

    /// Preserve the selected label. A credit from another artist on a duet cannot redirect a tap.
    func accepts(_ header: PageHeader?) -> Bool {
        guard let header, header.kind == .artist else { return false }
        return Self(name: header.title).id == id
    }

    /// A search credit often contains only the channel. Use that channel's own
    /// header for the photo, never the cover of the track where it was credited.
    func portrait(from header: PageHeader?) -> Self? {
        guard accepts(header), let thumbnail = header?.thumbnail, !thumbnail.isEmpty else { return nil }
        return Self(name: name, browseID: browseID, thumbnail: thumbnail)
    }

    func enriched(with result: Self) -> Self {
        guard result.id == id, matches(result) else { return self }
        return Self(name: name, browseID: browseID ?? result.browseID, thumbnail: result.thumbnail ?? thumbnail)
    }

    func confirmedPage() async throws -> (Self, Page) {
        let first = await resolved()
        if let channel = first.browseID {
            try Task.checkCancellation()
            let page = try await YTMusic.shared.browse(channel)
            if accepts(page.header) { return (first, page) }
        }
        // A stored channel can be stale. Re-resolve by exact name before displaying another page.
        if browseID != nil {
            try Task.checkCancellation()
            let fresh = await Self(name: name).resolved()
            if let channel = fresh.browseID, channel != browseID {
                try Task.checkCancellation()
                let page = try await YTMusic.shared.browse(channel)
                if accepts(page.header) { return (fresh, page) }
            }
        }
        throw ArtistUnavailable(name: name)
    }

    private struct ArtistUnavailable: LocalizedError {
        let name: String
        var errorDescription: String? { T("Нічого не вдалося знайти") + " · " + name }
    }

    func resolved() async -> Self {
        if browseID != nil || PhonePolicy.offline || Task.isCancelled { return self }
        guard let result = try? await YTMusic.shared.search(name) else { return self }
        return Self.catalogue(result, includeCredits: true).first(where: { matches($0) }) ?? self
    }
}

/// Only visible seed cells lacking art need catalogue metadata. Queue these
/// separately from image downloads so typing or manual playback never waits.
actor PortraitLookup {
    static let shared = PortraitLookup()
    private var recent: [String: TasteArtist] = [:]
    private var active = 0
    private var waiting: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []
    private var capacity: Int { PhonePolicy.energySaving ? 1 : 2 }

    private func release() {
        active -= 1
        if active < capacity, !waiting.isEmpty {
            active += 1
            waiting.removeFirst().continuation.resume(returning: true)
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(returning: false)
    }

    private func acquire() async -> Bool {
        if active < capacity { active += 1; return true }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiting.append((id, $0)) }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    func lookup(_ seed: TasteArtist) async -> TasteArtist? {
        guard seed.thumbnail == nil, !Task.isCancelled else { return nil }
        if let hit = recent[seed.id], seed.matches(hit) { return hit }
        guard !PhonePolicy.offline, !PhonePolicy.deferExtras, await acquire() else { return nil }
        defer { release() }
        guard !Task.isCancelled, !PhonePolicy.offline, !PhonePolicy.deferExtras else { return nil }
        if let hit = recent[seed.id], seed.matches(hit) { return hit }
        var artist = seed.enriched(with: await seed.resolved())
        guard !Task.isCancelled, let channel = artist.browseID else { return nil }
        if artist.thumbnail == nil {
            guard !PhonePolicy.offline, !PhonePolicy.deferExtras,
                  let page = try? await YTMusic.shared.browse(channel),
                  let verified = artist.portrait(from: page.header) else { return nil }
            artist = verified
        }
        guard !Task.isCancelled else { return nil }
        if recent.count >= 80, let first = recent.keys.first { recent[first] = nil }
        recent[seed.id] = artist
        return artist
    }
}

@MainActor
final class PhoneTaste: ObservableObject {
    static let shared = PhoneTaste()
    private struct Preferences: Codable {
        var artists: [TasteArtist] = []
        var pins: [Song] = []
        var hidden: [Song] = []
    }
    @Published private var preferences = Preferences()
    @Published private(set) var profileID = ""
    private let defaults: UserDefaults
    private let currentProfile: () -> String
    private var key: String { "phone.taste." + profileID }
    var artists: [TasteArtist] { preferences.artists }
    var pins: [Song] { preferences.pins }
    var hidden: [Song] { preferences.hidden }

    init(defaults: UserDefaults = .standard, currentProfile: @escaping () -> String = { PhoneProfile.currentID }) {
        self.defaults = defaults
        self.currentProfile = currentProfile
        reload()
    }

    func reload() {
        profileID = currentProfile()
        preferences = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: key) }
    }

    func setArtists(_ updated: [TasteArtist], restoring ids: Set<String> = []) {
        preferences.artists = TasteArtist.unique(updated)
        preferences.hidden.removeAll { ids.contains($0.id) }
        save()
    }

    func isPinned(_ id: String) -> Bool { pins.contains { $0.id == id } }
    func isHidden(_ id: String) -> Bool { hidden.contains { $0.id == id } }

    func togglePin(_ song: Song) {
        if isPinned(song.id) {
            preferences.pins.removeAll { $0.id == song.id }
        } else {
            preferences.hidden.removeAll { $0.id == song.id }
            preferences.pins.insert(song, at: 0)
        }
        save()
    }

    func toggleHidden(_ song: Song) {
        if isHidden(song.id) {
            preferences.hidden.removeAll { $0.id == song.id }
        } else {
            preferences.pins.removeAll { $0.id == song.id }
            preferences.hidden.insert(song, at: 0)
        }
        save()
    }
}

struct TasteMix: Identifiable {
    let artist: TasteArtist
    let songs: [Song]
    let related: [TasteArtist]
    var discoveries: [Song] = []
    var id: String { artist.id }

    /// Network responses finish out of order. Keep each cell tied to its original selection.
    static func ordered(_ mixes: [Self], for artists: [TasteArtist]) -> [Self] {
        let byName = Dictionary(mixes.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return artists.compactMap { byName[$0.id] }
    }

    static func recommendations(from mixes: [Self], familiar: [[Song]], hidden: Set<String>) -> [Song] {
        let known = Set(familiar.flatMap { $0.map(\.id) })
        let fresh = weave(mixes.map(\.discoveries), excluding: hidden.union(known), limit: 24)
        let artists = weave(mixes.map(\.songs), excluding: hidden, limit: max(40, mixes.count))
        let favourites = weave(familiar, excluding: hidden, limit: 18)
        return weave([artists, fresh, favourites], excluding: hidden, limit: max(40, mixes.count * 3))
    }

    /// Only explicit artist choices reach this function. Likes and play history are merged locally below.
    static func fetch(_ choice: TasteArtist) async -> Self {
        var artist = choice
        var related: [TasteArtist] = []
        var songs: [Song] = []
        var radio: [Song] = []
        if !Task.isCancelled, !PhonePolicy.deferExtras, let (confirmed, page) = try? await choice.confirmedPage() {
            artist = confirmed
            artist.thumbnail = artist.thumbnail ?? page.header?.thumbnail
            related = TasteArtist.catalogue(page.shelves)
            songs = page.shelves.flatMap(\.items).compactMap(\.song).filter { !$0.isVideo }
            if !Task.isCancelled, !PhonePolicy.energySaving, let playlist = page.header?.radioPlaylistId {
                radio = (try? await YTMusic.shared.queue(playlistId: playlist).songs) ?? []
            } else if !Task.isCancelled, !PhonePolicy.energySaving, let seed = songs.first {
                radio = (try? await YTMusic.shared.radio(seed.id)) ?? []
            }
        }
        if songs.isEmpty && radio.isEmpty && !Task.isCancelled && !PhonePolicy.deferExtras {
            let matches = (try? await YTMusic.shared.search(artist.name)) ?? []
            songs = matches.flatMap(\.items).compactMap(\.song).filter { song in
                song.artists.contains { artist.matches(TasteArtist(name: $0.name, browseID: $0.id)) }
            }
        }
        let discoveries = radio.filter { song in
            !song.artists.isEmpty && !song.artists.contains { artist.matches(TasteArtist(name: $0.name, browseID: $0.id)) }
        }
        return Self(artist: artist, songs: weave([songs, radio], excluding: [], limit: 30),
                    related: related, discoveries: discoveries)
    }

    /// Round-robin lets a small source contribute even if the first source contains hundreds of songs.
    static func weave(_ sources: [[Song]], excluding hidden: Set<String>, limit: Int) -> [Song] {
        guard limit > 0 else { return [] }
        var seen = hidden
        var iterators = sources.map { $0.makeIterator() }
        var result: [Song] = []
        while result.count < limit {
            let before = result.count
            for i in iterators.indices {
                while let song = iterators[i].next() {
                    guard !song.isVideo, !song.id.isEmpty, !song.id.hasPrefix("local:"), seen.insert(song.id).inserted else { continue }
                    result.append(song)
                    if result.count == limit { return result }
                    break
                }
            }
            if result.count == before { break }
        }
        return result
    }
}

enum PhoneGenre {
    static let names = ["Pop", "Rock", "Hip-Hop", "R&B", "Indie", "K-Pop", "Jazz", "Lo-Fi",
                        "Dance", "Metal", "Soul", "Techno", "Ambient", "Acoustic", "Chill", "Workout"]

    static func playlistQuery(_ input: String) -> String {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.localizedCaseInsensitiveContains("playlist") || term.localizedCaseInsensitiveContains("плейлист")
            ? term : term + " playlist"
    }
}
