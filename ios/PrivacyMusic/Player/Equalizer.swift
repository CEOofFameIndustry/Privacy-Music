import AVFoundation
import Foundation
import MediaToolbox

/// The 10-band equalizer — the same bands, presets and rules as on the phone and the computer: one setting for all
/// songs, its own setting for single songs, and presets of one's own. It runs inside the player (an audio tap on
/// every song), so changes are heard at once, for streamed and downloaded songs and files alike.
@MainActor
final class Equalizer: ObservableObject {
    static let shared = Equalizer()
    nonisolated static let freqs: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    nonisolated static let flat = [Float](repeating: 0, count: 10)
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

    private var pendingSave: Task<Void, Never>?

    private func update(_ change: (inout State) -> Void) {
        change(&state)
        apply()
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        guard pendingSave != nil, let data = try? JSONEncoder().encode(state) else { return }
        pendingSave?.cancel()
        pendingSave = nil
        UserDefaults.standard.set(data, forKey: Self.key)
        MusicLibrary.shared.touch()
    }

    private weak var currentDSP: EqDSP?
    var needsPreparation: Bool { effectiveGains != nil }
    func forSong(_ id: String?) {
        currentDSP = nil
        songID = id
    }

    private var effectiveGains: [Float]? {
        let g = songID.flatMap { state.songs[$0] } ?? (state.on ? state.gains : nil)
        return g.flatMap { $0.count == 10 && $0.contains { abs($0) > 0.05 } ? $0 : nil }
    }

    private func apply() {
        currentDSP?.set(effectiveGains)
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
    func attach(to item: AVPlayerItem) async {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first,
              !Task.isCancelled else { return }
        guard let tap = Self.makeTap() else { return }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        currentDSP = EqDSP.context(tap)
        apply()
        item.audioMix = mix
    }

    private nonisolated static func makeTap() -> MTAudioProcessingTap? {
        // Each tap owns exactly one retain from init until finalize. No shared filter history.
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: nil,
            init: { _, _, storage in storage.pointee = Unmanaged.passRetained(EqDSP()).toOpaque() },
            finalize: { tap in Unmanaged<EqDSP>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in EqDSP.context(tap).prepare(format.pointee) },
            unprepare: { tap in EqDSP.context(tap).unprepare() },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr,
                      framesOut.pointee > 0, framesOut.pointee <= frames else {
                    framesOut.pointee = 0
                    return
                }
                EqDSP.context(tap).process(UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee))
            })
        #if compiler(>=6.2)
        var tapOut: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapOut) == noErr else { return nil }
        return tapOut
        #else
        var tapOut: Unmanaged<MTAudioProcessingTap>?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapOut) == noErr,
              let tap = tapOut?.takeRetainedValue() else { return nil }
        return tap
        #endif
    }
}

/// The filters themselves (RBJ peaking, Q 1.1, peak-band headroom), used from the audio thread.
final class EqDSP {
    static func context(_ tap: MTAudioProcessingTap) -> EqDSP {
        Unmanaged<EqDSP>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }
    private let lock = NSLock()
    private var gains: [Float]?
    private var rate = 44100.0
    private var channels = 0
    private var interleaved = false
    // Flat arrays: 5 coefficients per band; 2 state values per band per channel (up to 8 channels).
    private var coef = [Double](repeating: 0, count: 50)
    private var z = [Double](repeating: 0, count: 160)
    private var pre = 1.0
    private var on = false

    func set(_ g: [Float]?) { lock.lock(); gains = g; recompute(); lock.unlock() }

    func unprepare() {
        lock.lock()
        channels = 0
        lock.unlock()
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        lock.lock()
        defer { lock.unlock() }
        channels = 0
        let flags = format.mFormatFlags
        let count = Int(format.mChannelsPerFrame)
        let planar = flags & kAudioFormatFlagIsNonInterleaved != 0
        guard format.mFormatID == kAudioFormatLinearPCM,
              flags & kAudioFormatFlagIsFloat != 0, flags & kAudioFormatFlagIsBigEndian == 0,
              format.mBitsPerChannel == 32, (1...8).contains(count),
              Int(format.mBytesPerFrame) == (planar ? 1 : count) * MemoryLayout<Float>.stride,
              format.mSampleRate.isFinite, format.mSampleRate > 0 else { return }
        rate = format.mSampleRate
        channels = count
        interleaved = !planar
        for i in z.indices { z[i] = 0 }
        recompute()
    }

    private func recompute() {
        guard let g = gains, g.count == 10, g.allSatisfy(\.isFinite) else {
            on = false
            for i in z.indices { z[i] = 0 }
            return
        }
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
        // Never block the render callback behind a slider update. Bypass this entire block on contention.
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard on, channels > 0, frames > 0, list.count == (interleaved ? 1 : channels) else { return }
        let stride = interleaved ? channels : 1
        // Validate every plane before touching any sample. Divide first to avoid overflow.
        for buffer in list {
            guard Int(buffer.mNumberChannels) == stride, let data = buffer.mData,
                  Int(bitPattern: data) % MemoryLayout<Float>.alignment == 0,
                  frames <= Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride / stride else { return }
        }
        for (plane, buffer) in list.enumerated() {
            guard let data = buffer.mData else { return }
            let samples = data.assumingMemoryBound(to: Float.self)
            for frame in 0..<frames {
                for channel in 0..<stride {
                    let index = frame * stride + channel
                    samples[index] = Float(run(Double(samples[index]), plane + channel))
                }
            }
        }
    }
}
