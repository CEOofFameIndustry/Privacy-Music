import AVFoundation
import Foundation
import MediaToolbox

/// The 10-band equalizer — the same bands, presets and rules as on the phone and the computer: one setting for all
/// songs, its own setting for single songs, and presets of one's own. It runs inside the player (an audio tap on
/// every song), so changes are heard at once, for streamed and downloaded songs and files alike.
@MainActor
final class Equalizer: ObservableObject {
    static let shared = Equalizer()
    static let freqs: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let flat = [Float](repeating: 0, count: 10)
    /// Built-in presets; names are Ukrainian source strings shown through T(). Same values as the other apps.
    static let presets: [(String, [Float])] = [
        ("Рівно", flat),
        ("Більше басів", [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        ("Менше басів", [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        ("Вокал", [-2, -2, -1, 0, 2, 3, 3, 2, 0, -1]),
        ("Високі", [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        ("Рок", [4, 3, 2, 0, -1, -1, 1, 2, 3, 4]),
        ("Поп", [-1, 0, 2, 3, 3, 2, 0, -1, -1, -1]),
        ("Електронна", [5, 4, 2, 0, -1, 1, 0, 1, 3, 4]),
        ("Акустика", [3, 2, 1, 1, 2, 2, 3, 2, 2, 1]),
        ("Тихо вночі", [4, 3, 1, 0, 0, 0, 0, 1, 3, 4]),
    ]

    struct State: Codable, Equatable {
        var on = false
        var gains = Equalizer.flat
        var songs: [String: [Float]] = [:]
        var presets: [Preset] = []
    }
    struct Preset: Codable, Equatable, Hashable { var name: String; var gains: [Float] }

    @Published private(set) var state = State()
    private(set) var songID: String?
    private static let key = "eq"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let s = try? JSONDecoder().decode(State.self, from: data) { state = s }
        apply()
    }

    private func update(_ change: (inout State) -> Void) {
        change(&state)
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data, forKey: Self.key) }
        apply()
        MusicLibrary.shared.touch()
    }

    func forSong(_ id: String?) { songID = id; apply() }

    private func apply() {
        let g = songID.flatMap { state.songs[$0] } ?? (state.on ? state.gains : nil)
        EqDSP.shared.set(g.flatMap { $0.contains { abs($0) > 0.05 } ? $0 : nil })
    }

    func setOn(_ on: Bool) { update { $0.on = on } }
    func setGains(_ g: [Float]) { update { $0.gains = g; $0.on = true } }
    func setSong(_ id: String, _ g: [Float]) { update { $0.songs[id] = g } }
    func clearSong(_ id: String) { update { $0.songs[id] = nil } }
    func savePreset(_ name: String, _ g: [Float]) { update { s in s.presets.removeAll { $0.name == name }; s.presets.append(Preset(name: name, gains: g)) } }
    func deletePreset(_ name: String) { update { s in s.presets.removeAll { $0.name == name } } }

    /// Presets and per-song settings from another device (link sync): only what is missing here is added.
    func merge(presets: [Preset], songs: [String: [Float]]) {
        let newPresets = presets.filter { p in !state.presets.contains { $0.name == p.name } && p.gains.count == 10 }
        let newSongs = songs.filter { state.songs[$0.key] == nil && $0.value.count == 10 }
        guard !newPresets.isEmpty || !newSongs.isEmpty else { return }
        update { s in s.presets += newPresets; s.songs.merge(newSongs) { a, _ in a } }
    }

    // MARK: the audio tap

    /// An audio mix that runs the equalizer on this item's sound.
    nonisolated static func attach(to item: AVPlayerItem) async {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: nil,
            init: { _, _, storage in storage.pointee = nil },
            finalize: { _ in },
            prepare: { _, _, format in EqDSP.shared.prepare(rate: format.pointee.mSampleRate, channels: Int(format.pointee.mChannelsPerFrame),
                                                               interleaved: format.pointee.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0) },
            unprepare: { _ in },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
                EqDSP.shared.process(UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee))
            })
        var tapOut: Unmanaged<MTAudioProcessingTap>?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapOut) == noErr,
              let tap = tapOut?.takeRetainedValue() else { return }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        await MainActor.run { item.audioMix = mix }
    }
}

/// The filters themselves (RBJ peaking, Q 1.1, headroom so boosts never clip), used from the audio thread.
final class EqDSP: @unchecked Sendable {
    static let shared = EqDSP()
    private let lock = NSLock()
    private var gains: [Float]?
    private var rate = 44100.0
    private var channels = 2
    private var interleaved = false
    // Flat arrays: 5 coefficients per band; 2 state values per band per channel (up to 8 channels).
    private var coef = [Double](repeating: 0, count: 50)
    private var z = [Double](repeating: 0, count: 160)
    private var pre = 1.0
    private var on = false

    func set(_ g: [Float]?) { lock.lock(); gains = g; recompute(); lock.unlock() }

    func prepare(rate: Double, channels: Int, interleaved: Bool) {
        lock.lock()
        self.rate = rate > 0 ? rate : 44100; self.channels = max(1, min(channels, 8)); self.interleaved = interleaved
        for i in z.indices { z[i] = 0 }
        recompute()
        lock.unlock()
    }

    private func recompute() {
        guard let g = gains, g.count == 10 else { on = false; return }
        for i in 0..<10 {
            let a = pow(10.0, Double(max(-12, min(12, g[i]))) / 40)
            let w0 = 2 * Double.pi * min(Double(Equalizer.freqs[i]) / rate, 0.49)
            let alpha = sin(w0) / (2 * 1.1)
            let cs = cos(w0), a0 = 1 + alpha / a
            coef[i * 5] = (1 + alpha * a) / a0; coef[i * 5 + 1] = -2 * cs / a0; coef[i * 5 + 2] = (1 - alpha * a) / a0
            coef[i * 5 + 3] = -2 * cs / a0; coef[i * 5 + 4] = (1 - alpha / a) / a0
        }
        pre = pow(10.0, -Double(max(0, min(12, g.max() ?? 0))) / 20)
        on = true
    }

    @inline(__always) private func run(_ x0: Double, _ ch: Int) -> Double {
        var x = x0 * pre
        for i in 0..<10 {
            let k = i * 5, s = (ch * 10 + i) * 2
            let y = coef[k] * x + z[s]
            z[s] = coef[k + 1] * x - coef[k + 3] * y + z[s + 1]
            z[s + 1] = coef[k + 2] * x - coef[k + 4] * y
            x = y
        }
        return x
    }

    func process(_ list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        lock.lock(); defer { lock.unlock() }
        guard on else { return }
        if interleaved, let buf = list.first, let data = buf.mData {
            let p = data.assumingMemoryBound(to: Float.self)
            let ch = Int(buf.mNumberChannels)
            for f in 0..<frames { for c in 0..<min(ch, 8) { p[f * ch + c] = Float(run(Double(p[f * ch + c]), c)) } }
        } else {
            for (c, buf) in list.enumerated() where c < 8 {
                guard let data = buf.mData else { continue }
                let p = data.assumingMemoryBound(to: Float.self)
                let n = min(frames, Int(buf.mDataByteSize) / MemoryLayout<Float>.size)
                for i in 0..<n { p[i] = Float(run(Double(p[i]), c)) }
            }
        }
    }
}
