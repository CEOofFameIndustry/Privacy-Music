import AVFoundation
import Foundation
import MediaToolbox

/// The 10-band equalizer — the same bands, presets and rules as on the phone and the computer: one setting for all
/// songs, its own setting for single songs, and presets of one's own. It runs inside the player (an audio tap only
/// for non-flat curves), so changes are heard at once, for streamed and downloaded songs and files alike.
@MainActor
final class Equalizer: ObservableObject {
    static let shared = Equalizer()
    static let freqs = EqualizerFilter.frequencies
    static let flat = EqualizerFilter.flat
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
        var gains = EqualizerFilter.flat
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
        apply()
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            self?.flush()
        }
    }

    private var pendingSave: Task<Void, Never>?
    func flush() {
        guard let pendingSave else { return }
        pendingSave.cancel()
        self.pendingSave = nil
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data, forKey: Self.key) }
        MusicLibrary.shared.touch()
    }

    private weak var processor: EqualizerAudioTap?
    private weak var boundItem: AVPlayerItem?
    private var install: Task<Void, Never>?

    @discardableResult
    func bind(_ item: AVPlayerItem?, song: String? = nil) -> Task<Void, Never>? {
        processor = nil
        songID = song
        install?.cancel()
        install = nil
        boundItem = item
        apply()
        return install
    }

    private func apply() {
        let g = songID.flatMap { state.songs[$0] } ?? (state.on ? state.gains : nil)
        processor?.set(g)
        guard let item = boundItem else { return }
        guard let g, g.contains(where: { abs($0) > 0.05 }) else {
            install?.cancel()
            install = nil
            if item.audioMix != nil { item.audioMix = nil }
            return
        }
        guard item.audioMix == nil, install == nil else { return }
        let tap = EqualizerAudioTap()
        tap.set(g)
        processor = tap
        install = Task { [weak self] in
            await Self.attach(to: item, processor: tap)
            if !Task.isCancelled { self?.install = nil }
        }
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
    static func attach(to item: AVPlayerItem, processor: EqualizerAudioTap) async {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
        guard !Task.isCancelled, let tap = makeTap(processor) else { return }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix
    }

    // Callback functions execute on audio threads and must never inherit main-actor isolation.
    nonisolated private static func makeTap(_ processor: EqualizerAudioTap) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(processor).toOpaque(),
            init: { _, clientInfo, storage in
                storage.pointee = clientInfo
                if let clientInfo { _ = Unmanaged<EqualizerAudioTap>.fromOpaque(clientInfo).retain() }
            },
            finalize: { tap in EqualizerAudioTap.storage(in: tap)?.release() },
            prepare: { tap, _, format in EqualizerAudioTap.storage(in: tap)?.takeUnretainedValue().prepare(format.pointee) },
            unprepare: { tap in EqualizerAudioTap.storage(in: tap)?.takeUnretainedValue().unprepare() },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else {
                    framesOut.pointee = 0
                    return
                }
                guard framesOut.pointee > 0, framesOut.pointee <= frames else { framesOut.pointee = 0; return }
                let restart = flagsOut.pointee & kMTAudioProcessingTapFlag_StartOfStream != 0
                EqualizerAudioTap.storage(in: tap)?.takeUnretainedValue().process(
                    UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee), restart: restart)
            })
        var tapOut: MTAudioProcessingTap?
        let status = withExtendedLifetime(processor) {
            MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapOut)
        }
        guard status == noErr else { return nil }
        return tapOut
    }
}

/// One processor per item. Only the current item receives slider updates.
final class EqualizerAudioTap: @unchecked Sendable {
    private let filter = EqualizerFilter()
    private let mailbox = NSLock()
    private var gains: [Float]?
    private var sampleRate = 0.0
    private var pending: EqualizerFilter.Coefficients?
    private var hasUpdate = false

    // Written by prepare and used only by this tap's audio callbacks.
    private var channels = 0
    private var interleaved = false

    static func storage(in tap: MTAudioProcessingTap) -> Unmanaged<EqualizerAudioTap>? {
        let pointer: UnsafeMutableRawPointer? = MTAudioProcessingTapGetStorage(tap)
        return pointer.map { Unmanaged<EqualizerAudioTap>.fromOpaque($0) }
    }

    func set(_ gains: [Float]?) {
        mailbox.lock()
        defer { mailbox.unlock() }
        self.gains = gains
        pending = .init(gains: gains, rate: sampleRate)
        hasUpdate = true
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        filter.reset()
        let flags = format.mFormatFlags
        let count = Int(format.mChannelsPerFrame)
        interleaved = flags & kAudioFormatFlagIsNonInterleaved == 0
        let stride = MemoryLayout<Float>.size * (interleaved ? count : 1)
        let isFloat32PCM = format.mFormatID == kAudioFormatLinearPCM &&
            flags & kAudioFormatFlagIsFloat != 0 && flags & kAudioFormatFlagIsBigEndian == 0 &&
            format.mBitsPerChannel == 32 && format.mBytesPerFrame == stride &&
            format.mSampleRate.isFinite && format.mSampleRate > 0
        channels = isFloat32PCM && (1...EqualizerFilter.maxChannels).contains(count) ? count : 0

        mailbox.lock()
        defer { mailbox.unlock() }
        sampleRate = channels == 0 ? 0 : format.mSampleRate
        pending = .init(gains: gains, rate: sampleRate)
        // Apply the new format before the first render callback.
        filter.configure(pending)
        hasUpdate = false
    }

    func unprepare() { channels = 0; filter.reset() }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, restart: Bool = false) {
        guard channels > 0, frames > 0 else { return }
        let width = interleaved ? channels : 1
        guard buffers.count == (interleaved ? 1 : channels) else { return }
        for buffer in buffers {
            guard Int(buffer.mNumberChannels) == width, let data = buffer.mData,
                  Int(bitPattern: data) % MemoryLayout<Float>.alignment == 0,
                  frames <= Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / width else { return }
        }
        if mailbox.try() {
            if hasUpdate {
                filter.configure(pending)
                hasUpdate = false
            }
            mailbox.unlock()
        }
        if restart { filter.reset() }

        if interleaved {
            guard buffers.count == 1, let buffer = buffers.first, buffer.mNumberChannels == channels,
                  let data = buffer.mData else { return }
            filter.processInterleaved(samples(data, bytes: buffer.mDataByteSize), frames: frames, channels: channels)
        } else {
            guard buffers.count == channels else { return }
            for (channel, buffer) in buffers.enumerated() {
                guard buffer.mNumberChannels == 1, let data = buffer.mData else { continue }
                filter.processPlanar(samples(data, bytes: buffer.mDataByteSize), frames: frames, channel: channel)
            }
        }
    }

    private func samples(_ data: UnsafeMutableRawPointer, bytes: UInt32) -> UnsafeMutableBufferPointer<Float> {
        UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                   count: Int(bytes) / MemoryLayout<Float>.size)
    }
}
