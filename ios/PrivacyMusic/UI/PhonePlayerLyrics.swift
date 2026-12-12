import SwiftUI

/// Explicit timestamps win. Plain text stays distinguishable from synchronized lyrics.
struct PhoneLyrics {
    struct Line: Equatable {
        let text: String
        let start: Double?
    }

    let lines: [Line]
    let source: String
    var estimated: Bool { lines.first?.start == nil }

    static func load(_ id: String) async throws -> Self? {
        let next = try await YTMusic.shared.post("next", ["videoId": id, "isAudioOnly": true])
        guard let browseID = YTParser.lyricsBrowseId(next) else { return nil }
        try Task.checkCancellation()
        return parse(try await YTMusic.shared.post("browse", ["browseId": browseID]))
    }

    static func parse(_ response: JSONObj) -> Self? {
        let data = response.o("contents", "elementRenderer", "newElement", "type", "componentType",
                              "model", "timedLyricsModel", "lyricsData")
        let timed: [Line] = (data?.a("timedLyricsData") ?? []).compactMap { line in
            guard let text = line.s("lyricLine"), let range = line.o("cueRange") else { return nil }
            let ms = range.s("startTimeMilliseconds").flatMap(Double.init)
                ?? (range["startTimeMilliseconds"] as? NSNumber)?.doubleValue
            guard let ms, ms.isFinite, ms >= 0 else { return nil }
            return Line(text: text, start: ms / 1000)
        }
        if !timed.isEmpty {
            return Self(lines: sorted(timed), source: data?.s("sourceMessage") ?? "")
        }
        guard let plain = YTParser.lyrics(response) else { return nil }
        let rows = plain.text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !rows.isEmpty else { return nil }
        let stamped: [Line] = rows.compactMap { row in
            guard row.hasPrefix("["), let end = row.firstIndex(of: "]") else { return nil }
            let parts = row[..<end].dropFirst().split(separator: ":")
            guard parts.count == 2, let minutes = Int(parts[0]), minutes >= 0,
                  let seconds = Double(parts[1]), (0..<60).contains(seconds) else { return nil }
            let text = row[row.index(after: end)...].trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return Line(text: text, start: Double(minutes) * 60 + seconds)
        }
        let lines = stamped.count == rows.count ? sorted(stamped) : rows.map { Line(text: $0, start: nil) }
        return Self(lines: lines, source: plain.source)
    }

    private static func sorted(_ rows: [Line]) -> [Line] {
        rows.sorted { ($0.start ?? 0) < ($1.start ?? 0) }
    }

    func time(_ index: Int, duration: Double) -> Double {
        guard lines.indices.contains(index) else { return duration }
        return lines[index].start ?? (duration * Double(index) / Double(lines.count))
    }

    func active(at position: Double, duration: Double) -> Int? {
        guard !estimated || duration > 0 else { return nil }
        return lines.indices.last { time($0, duration: duration) <= position }
    }

    func fraction(_ index: Int, at position: Double, duration: Double) -> Double {
        let start = time(index, duration: duration)
        let length = max(0.1, time(index + 1, duration: duration) - start)
        return min(1, max(0, (position - start) / length))
    }
}

struct PhonePlayerLyrics: View {
    @EnvironmentObject private var player: PlayerController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("phone.lyrics.progressive") private var progressive = false
    @State private var lyrics: PhoneLyrics?
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    @State private var follow = true
    @State private var tenths = 0
    let track: Track

    private var offset: Double { Double(tenths) / 10 }
    private var position: Double { player.position - offset }

    var body: some View {
        Group {
            if let lyrics {
                VStack(spacing: 8) {
                    controls
                    if lyrics.estimated {
                        Text(T("Приблизна синхронізація")).font(.caption).foregroundStyle(.secondary)
                    }
                    lines(lyrics)
                }
            } else if loading {
                ProgressView()
            } else if failed {
                LoadError(message: T("Не вдалося завантажити текст")) { attempt += 1 }
            } else {
                ContentUnavailableView(T("Тексту немає"), systemImage: "text.quote")
            }
        }
        .task(id: attempt) {
            guard let id = track.videoId else { loading = false; return }
            loading = true
            failed = false
            do {
                let result = try await PhoneLyrics.load(id)
                if !Task.isCancelled { lyrics = result }
            } catch { if !Task.isCancelled { failed = true } }
            if !Task.isCancelled { loading = false }
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Picker(T("Точність підсвічування тексту"), selection: $progressive) {
                Text(T("Рядками")).tag(false)
                Text(T("Поступово")).tag(true)
            }.pickerStyle(.segmented)
            Button { tenths = max(-300, tenths - 1) } label: {
                Image(systemName: "minus").frame(width: 40, height: 44)
            }.accessibilityLabel(T("Текст раніше"))
            Button { tenths = 0 } label: {
                Text(String(format: "%+.1f s", offset)).font(.caption.monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .accessibilityLabel(T("Зсув тексту"))
            .accessibilityValue(String(format: "%+.1f s", offset))
            .accessibilityHint(T("Скинути"))
            Button { tenths = min(300, tenths + 1) } label: {
                Image(systemName: "plus").frame(width: 40, height: 44)
            }.accessibilityLabel(T("Текст пізніше"))
        }.padding(.leading, 6).phoneGlass(radius: 22)
    }

    private func lines(_ song: PhoneLyrics) -> some View {
        let active = song.active(at: position, duration: player.duration)
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(song.lines.indices, id: \.self) { i in
                        Button {
                            player.seek(to: max(0, song.time(i, duration: player.duration) + offset))
                            follow = true
                        } label: {
                            lyric(song, i, active: i == active)
                                .font(.title2.bold()).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .disabled(song.estimated && player.duration <= 0)
                        .id(i)
                    }
                    if !song.source.isEmpty { Text(song.source).font(.caption).foregroundStyle(.secondary) }
                }.padding(.vertical, 24)
            }
            .simultaneousGesture(DragGesture(minimumDistance: 15).onChanged { _ in follow = false })
            .onChange(of: active, initial: true) { _, index in
                guard follow, let index else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) {
                    proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.35))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !follow {
                    Button {
                        follow = true
                        if let active { proxy.scrollTo(active, anchor: .center) }
                    } label: {
                        Image(systemName: "waveform").frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }.accessibilityLabel(T("Текст у такт музиці"))
                }
            }
        }
    }

    private func lyric(_ song: PhoneLyrics, _ index: Int, active: Bool) -> Text {
        let text = song.lines[index].text
        if !active { return Text(verbatim: text).foregroundColor(.secondary) }
        if !progressive { return Text(verbatim: text) }
        let fraction = song.fraction(index, at: position, duration: player.duration)
        let split = text.index(text.startIndex, offsetBy: Int(fraction * Double(text.count)))
        return Text(verbatim: String(text[..<split])) + Text(verbatim: String(text[split...])).foregroundColor(.secondary)
    }
}
