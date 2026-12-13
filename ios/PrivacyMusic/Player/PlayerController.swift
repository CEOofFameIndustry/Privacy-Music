import AVFoundation
import Foundation
import Network
import SwiftUI // IndexSet-based move/remove used by the queue list

/// The one playback controller: an AVPlayer plus our own queue (so "previous" and restoring work simply).
///
/// Rules from the tester's report: background audio; pause when headphones are unplugged; interruptions (calls,
/// Siri) pause and never auto-resume; the queue and position come back after a relaunch but playback only starts
/// on a user action; a broken file shows an error with a Skip button; buffering is visible.
@MainActor
final class PlayerController: ObservableObject {
    struct Failure: Identifiable {
        let id = UUID()
        let track: Track
        let message: String
    }

    /// How far the current queue entry is from making sound. One value; `isBuffering` is derived from it.
    enum Phase: Equatable {
        /// Nothing prepared: empty queue, or restored/enqueued paused (no network, no item until Play).
        case idle
        /// Waiting for a YouTube Music song's audio address.
        case resolving
        /// An AVPlayerItem is in the player but not ready yet.
        case preparing
        /// The item is ready and the start position is being applied; sound waits for it.
        case seeking
        /// The item is ready; `player` may play.
        case ready
        /// The entry could not be prepared (`failure` says why); Play tries again.
        case failed
    }

    /// What the controller reaches outside itself. Tests replace the resolver and turn off persistence and the
    /// system integrations (Now Playing, Live Activity, audio-session observers).
    struct Dependencies {
        var resolve: @Sendable (String) async throws -> URL
        var prefetch: @Sendable (String) async -> Void
        var downloadedFile: (String) -> URL?
        var stateFile: URL?
        var systemIntegration: Bool

        static var live: Dependencies {
            Dependencies(resolve: { try await StreamResolver.shared.url(for: $0) },
                         prefetch: { _ = try? await StreamResolver.shared.url(for: $0) },
                         downloadedFile: { Downloads.localFile($0) },
                         stateFile: Storage.playerStateFile,
                         systemIntegration: true)
        }
    }

    @Published private(set) var queue: [Track] = []
    @Published private(set) var index = 0
    /// The user's intent: true from Play until Pause, including while the song is still being prepared.
    /// Whether sound actually comes out is `player.timeControlStatus`; nothing else may set this to true.
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    final class Progress: ObservableObject {
        @Published fileprivate(set) var seconds: Double = 0
    }
    let progress = Progress()
    private(set) var position: Double {
        get { progress.seconds }
        set { if newValue.isFinite && progress.seconds != newValue { progress.seconds = max(0, newValue) } }
    }
    var loadingLabel: String? {
        guard isBuffering else { return nil }
        return phase == .resolving || waitingForEQ ? T("Підготовка…") : T("Буферизація…")
    }
    @Published private(set) var duration: Double = 0
    @Published var failure: Failure?

    /// Repeat: off → the whole queue → this track (same order as on Android and the computer).
    enum RepeatMode: Int { case off, all, one }
    @Published private(set) var repeatMode: RepeatMode = .off

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    /// The entry Next / end of song moves to, or nil at the end of the queue.
    private var nextIndex: Int? {
        if index + 1 < queue.count { return index + 1 }
        return repeatMode == .all && !queue.isEmpty ? 0 : nil
    }
    var hasNext: Bool { nextIndex != nil }

    /// The controller the Live Activity buttons drive (see PlaybackIntentHandler).
    private(set) static weak var shared: PlayerController?

    private let player = AVPlayer()
    private let nowPlaying = NowPlaying()
    private lazy var liveActivity = LiveActivity()
    private let library: LibraryStore
    private let deps: Dependencies
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var itemObservers: [NSObjectProtocol] = []
    private var sessionObservers: [NSObjectProtocol] = []
    @Published private(set) var phase: Phase = .idle
    /// The position the next seek (or the start of the item being prepared) must reach. The latest seek wins.
    private var pendingSeek: Double?
    /// Bumped by every load and by clearing: a resolver result or item callback from an older load is ignored.
    private(set) var loadGeneration = 0
    /// Bumped by every seek and load: only the latest seek's completion may clear `pendingSeek` or start sound.
    private(set) var seekGeneration = 0
    /// Bumped by every new queue: a late radio answer must not extend a queue it was not asked for.
    private var radioGeneration = 0
    /// The EQ and resolver waits belong to this load only.
    private var eqTask: Task<Void, Never>?
    private var waitingForEQ = false
    private var loadTask: Task<Void, Never>?
    /// Resolver results that arrived for a replaced or cancelled load and were dropped (diagnostics and tests).
    private(set) var staleResultsIgnored = 0
    private var lastSaved = Date.distantPast

    init(library: LibraryStore, dependencies: Dependencies = .live) {
        self.library = library
        self.deps = dependencies
        if dependencies.systemIntegration {
            repeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "repeatMode")) ?? .off
            configureSession()
        }
        observePlayer()
        restoreState()
        if dependencies.systemIntegration {
            Self.shared = self
            NowPlaying.registerCommands(for: self)
        }
        publishState()
    }

    // MARK: Audio session

    private func configureSession() {
        let center = NotificationCenter.default
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            sessionObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.prepareNext() }
            })
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let allowed = path.status == .satisfied && !path.isConstrained
            Task { @MainActor in
                self?.networkAllowsPrefetch = allowed
                self?.prepareNext()
            }
        }
        monitor.start(queue: .main)
        networkMonitor = monitor
        sessionObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            // Headphones (wired or Bluetooth) went away: never continue on the speaker.
            Task { @MainActor in self?.pause() }
        })
        sessionObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { @MainActor in
                self?.interrupted = type == .began
                if type == .began { self?.pause() }
            }
        })
    }

    private var networkMonitor: NWPathMonitor?
    private var networkAllowsPrefetch = false
    private var sessionConfigured = false
    private var interrupted = false
    private var trace = PlaybackTrace()
    private var firstTime: Double?
    private var radioTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?

    private func startIfReady() {
        defer { refreshBuffering(); publishState() }
        guard isPlaying, !interrupted, phase == .ready, !waitingForEQ,
              pendingSeek == nil, player.currentItem?.status == .readyToPlay,
              player.rate == 0 else { return }
        if deps.systemIntegration {
            trace.mark("Activate session")
            do {
                let session = AVAudioSession.sharedInstance()
                if !sessionConfigured {
                    try session.setCategory(.playback, mode: .default)
                    sessionConfigured = true
                }
                try session.setActive(true)
            }
            catch {
                isPlaying = false
                if let current { failure = Failure(track: current, message: error.localizedDescription) }
                return
            }
        }
        firstTime = player.currentTime().seconds
        trace.mark("Play command")
        player.play()
        prepareNext()
    }

    // MARK: Observing AVPlayer

    private func observePlayer() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        controlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.transportChanged() }
        }
    }

    /// AVPlayer's own state changed. Re-reads it here: the KVO value may be stale after the hop to the main actor.
    private func transportChanged() {
        // A natural end can publish .paused before the end notification. KVO does not own intent.
        if player.timeControlStatus == .playing { trace.mark("Transport playing") }
        prepareNext()
        if player.timeControlStatus != .playing { lastMediaTime = nil }
        refreshBuffering()
        publishState()
    }

    /// Buffering is shown only while the user wants sound and it is not coming yet.
    private func refreshBuffering() {
        let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate && player.reasonForWaitingToPlay != .noItemToPlay
        let preparing = waitingForEQ || phase == .resolving || phase == .preparing || phase == .seeking
        let value = isPlaying && (preparing || waiting)
        if isBuffering != value { isBuffering = value }
    }

    // MARK: Listening statistics (YouTube Music songs; Spotify's rules are applied when counting)

    private var listen: (record: PlayRecord?, heard: Int64, saved: Int64)?
    private var lastMediaTime: Double?

    private func countListening(_ seconds: Double) {
        guard deps.systemIntegration, MusicLibrary.shared.statsOn, let track = current,
              let song = MusicLibrary.song(from: track) else {
            listen = nil
            lastMediaTime = nil
            return
        }
        defer { lastMediaTime = seconds }
        guard let previous = lastMediaTime else { return }
        let delta = seconds - previous
        guard delta > 0, delta < 2 else { return }
        var entry = listen ?? (record: nil, heard: 0, saved: 0)
        entry.heard += Int64((delta * 1000).rounded())
        if entry.record == nil, entry.heard >= 5000 { entry.record = MusicLibrary.shared.startPlay(song) }
        if let record = entry.record, entry.heard - entry.saved >= 30_000 {
            MusicLibrary.shared.updatePlay(record, ms: entry.heard, final: true)
            entry.saved = entry.heard
        }
        listen = entry
    }

    private func finishListening() {
        if let l = listen, let r = l.record { MusicLibrary.shared.updatePlay(r, ms: l.heard, final: true) }
        listen = nil
        lastMediaTime = nil
    }

    private func tick() {
        guard phase == .ready, pendingSeek == nil, isPlaying, player.timeControlStatus == .playing else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else { return }
        if let firstTime, seconds > firstTime {
            trace.mark("First observed advance")
            self.firstTime = nil
        }
        countListening(seconds)
        position = seconds
        if Date().timeIntervalSince(lastSaved) > 5 { saveState() }
    }

    // MARK: Loading items

    /// Ends everything that belongs to the previous load: resolver wait, item callbacks, seeks.
    private func invalidateLoad() {
        artworkTask?.cancel()
        radioTask?.cancel()
        loadGeneration += 1
        seekGeneration += 1
        cancelPrefetch()
        eqTask?.cancel()
        eqTask = nil
        waitingForEQ = false
        loadTask?.cancel()
        loadTask = nil
        statusObservation = nil
        for observer in itemObservers { NotificationCenter.default.removeObserver(observer) }
        itemObservers = []
        pendingSeek = nil
    }

    /// Makes `current` the one playback operation, replacing any earlier one.
    /// `prepare: false` (restoring, enqueueing into an empty queue) only shows the entry: no network, no item,
    /// no audio session, no equalizer; Play prepares it from `position`.
    private func loadCurrent(autoplay: Bool, startAt: Double = 0, prepare: Bool = true) {
        restoredOnly = false
        invalidateLoad()
        trace = PlaybackTrace()
        trace.mark("Load accepted")
        finishListening()
        failure = nil
        let start = startAt.isFinite && startAt > 0 ? startAt : 0
        position = start
        pendingSeek = start > 0 ? start : nil
        duration = current?.duration ?? 0
        isPlaying = autoplay && !interrupted && current != nil
        guard let track = current else {
            // Empty queue: stop the old item and clear the system's Now Playing / Live Activity.
            player.pause()
            player.replaceCurrentItem(with: nil)
            phase = .idle
            refreshBuffering()
            saveState()
            publishState()
            return
        }
        guard prepare, !interrupted else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            phase = .idle
            refreshBuffering()
            saveState()
            publishState()
            return
        }
        if let videoId = track.videoId, let file = deps.downloadedFile(videoId) {
            // Downloaded: plays from the iPhone, no network.
            attach(AVPlayerItem(url: file), track: track)
            return
        }
        if let videoId = track.videoId {
            // A YouTube Music song: find its audio address first (a few seconds; the next one is prepared ahead).
            player.pause()
            player.replaceCurrentItem(with: nil)
            phase = .resolving
            refreshBuffering()
            if deps.systemIntegration, let thumb = track.thumbnail {
                artworkTask = Task { [weak self] in
                    guard await ImageCache.shared.load(thumb) != nil, !Task.isCancelled else { return }
                    self?.publishState()
                }
            }
            let generation = loadGeneration
            let resolve = deps.resolve
            loadTask = Task { [weak self] in
                guard !Task.isCancelled else { return }
                let result: Result<URL, Error>
                do { result = .success(try await resolve(videoId)) } catch { result = .failure(error) }
                // Checked and acted on in one main-actor step: nothing can replace the load in between.
                guard let self else { return }
                guard !Task.isCancelled, self.loadGeneration == generation else {
                    self.staleResultsIgnored += 1
                    return
                }
                self.loadTask = nil
                switch result {
                case .success(let url): self.attach(AVPlayerItem(url: url), track: track)
                case .failure(let error): self.loadFailed(track, error)
                }
            }
            saveState()
            publishState()
            return
        }
        guard let url = track.fileURL, FileManager.default.fileExists(atPath: url.path) else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            fail(track, T("Файл не знайдено. Можливо, його видалено."))
            saveState()
            return
        }
        attach(AVPlayerItem(url: url), track: track)
    }

    private func loadFailed(_ track: Track, _ error: Error) {
        if StreamResolver.kind(of: error) == .cancelled {
            // Not the user's problem: no alert. Play starts a new load.
            phase = .idle
            isPlaying = false
            refreshBuffering()
            publishState()
            return
        }
        fail(track, error.localizedDescription)
    }

    /// Puts a ready item into the player (a local file, or a YouTube Music song once its address is known).
    /// Preparation runs in parallel with EQ. Only startIfReady can issue Play.
    private func attach(_ item: AVPlayerItem, track: Track) {
        let generation = loadGeneration
        let itemID = ObjectIdentifier(item)
        trace.mark("Item preparation")
        phase = .preparing
        if deps.systemIntegration {
            Equalizer.shared.forSong(track.videoId ?? track.id)
            waitingForEQ = Equalizer.shared.needsPreparation
            eqTask = Task { [weak self] in
                guard let self, self.isCurrent(itemID, generation) else { return }
                self.trace.mark("EQ begin")
                await Equalizer.shared.attach(to: item)
                guard !Task.isCancelled, self.isCurrent(itemID, generation) else { return }
                self.trace.mark("EQ finished")
                let required = self.waitingForEQ
                self.waitingForEQ = false
                self.eqTask = nil
                if required { self.startIfReady() }
            }
        }
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.itemStatusChanged(itemID, generation: generation, track: track) }
        }
        let center = NotificationCenter.default
        itemObservers.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.finishedCurrent(itemID, generation: generation) }
        })
        itemObservers.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isCurrent(itemID, generation) else { return }
                self.fail(track, track.isRemote ? T("Зв'язок із YouTube перервався.") : T("Файл пошкоджено або цей формат не підтримується."))
            }
        })
        player.pause()
        player.replaceCurrentItem(with: item)
        refreshBuffering()
        saveState()
        publishState()
        itemStatusChanged(itemID, generation: generation, track: track)
    }

    /// The callback belongs to the item now in the player, from the current load (not an older item or load).
    private func isCurrent(_ itemID: ObjectIdentifier, _ generation: Int) -> Bool {
        generation == loadGeneration && player.currentItem.map(ObjectIdentifier.init) == itemID
    }

    private var prefetchTask: Task<Void, Never>?
    private var prefetchID: String?

    private func cancelPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchID = nil
    }

    /// Address only. Never opens a second AVPlayerItem.
    private func prepareNext() {
        if deps.systemIntegration {
            let process = ProcessInfo.processInfo
            guard networkAllowsPrefetch, !process.isLowPowerModeEnabled,
                  process.thermalState != .serious, process.thermalState != .critical,
                  player.timeControlStatus == .playing else { cancelPrefetch(); return }
        }
        guard isPlaying, phase == .ready, !waitingForEQ, repeatMode != .one,
              let next = nextIndex, next != index, let id = queue[next].videoId,
              deps.downloadedFile(id) == nil else { cancelPrefetch(); return }
        guard prefetchID != id else { return }
        cancelPrefetch()
        prefetchID = id
        let prefetch = deps.prefetch
        prefetchTask = Task { if !Task.isCancelled { await prefetch(id) } }
    }

    private func itemStatusChanged(_ itemID: ObjectIdentifier, generation: Int, track: Track) {
        guard isCurrent(itemID, generation), let item = player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            guard phase == .preparing else { return }
            let seconds = item.duration.seconds
            if seconds.isFinite && seconds > 0 { duration = seconds }
            if let target = pendingSeek {
                if seconds.isFinite && seconds > 0 && target >= seconds {
                    // The saved position is past this item's end: start from the beginning, visibly, not mid-air.
                    pendingSeek = nil
                    position = 0
                    becomeReady()
                } else {
                    startSeek(to: target)
                }
            } else {
                becomeReady()
            }
        case .failed:
            fail(track, track.isRemote ? T("Не вдалося відтворити пісню з YouTube Music. Спробуйте ще раз.") : T("Файл пошкоджено або цей формат не підтримується."))
        default:
            break
        }
    }

    /// The item is ready and at the right place: sound starts now if the user still wants it.
    private func becomeReady() {
        phase = .ready
        trace.mark("Ready at position")
        startIfReady()
    }

    /// Seeks the current item. Only this seek's completion may clear `pendingSeek` or start sound.
    private func startSeek(to target: Double) {
        seekGeneration += 1
        let seek = seekGeneration
        let generation = loadGeneration
        pendingSeek = target
        trace.mark("Seek begin")
        lastMediaTime = nil
        firstTime = nil
        phase = .seeking
        player.pause()
        refreshBuffering()
        let tolerance: CMTime = loadedItemURL?.isFileURL == true ? .zero : CMTime(seconds: 0.1, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] finished in
            Task { @MainActor in self?.seekFinished(finished, seek: seek, generation: generation) }
        }
    }

    /// Internal (not private) so tests can deliver an old completion on purpose.
    func seekFinished(_ finished: Bool, seek: Int, generation: Int) {
        // A newer seek or load owns the state now: this completion must not touch it.
        guard seek == seekGeneration, generation == loadGeneration, phase == .seeking else { return }
        pendingSeek = nil
        let now = player.currentTime().seconds
        if now.isFinite { position = now }
        saveState()
        if finished {
            becomeReady()
        } else {
            // The start position could not be reached and no newer seek replaced it: do not play from an
            // unknown place. Show where the player really is, paused; Play continues from there.
            phase = .ready
            isPlaying = false
            player.pause()
            refreshBuffering()
            publishState()
        }
    }

    /// The entry could not be prepared or played: stop, show why, keep the queue.
    private func fail(_ track: Track, _ message: String) {
        invalidateLoad()
        player.pause()
        seekGeneration += 1
        pendingSeek = nil
        phase = .failed
        isPlaying = false
        failure = Failure(track: track, message: message)
        refreshBuffering()
        publishState()
    }

    /// Internal (not private) so tests can deliver a late end-of-item notification on purpose.
    func finishedCurrent(_ itemID: ObjectIdentifier, generation: Int) {
        // A late notification for an item that was already replaced must not move the queue again.
        guard isCurrent(itemID, generation), phase == .ready, isPlaying, !interrupted, pendingSeek == nil else { return }
        if repeatMode == .one {
            loadCurrent(autoplay: true)
        } else if let next = nextIndex {
            index = next
            loadCurrent(autoplay: true)
        } else {
            loadCurrent(autoplay: false, prepare: false)
            if deps.systemIntegration { liveActivity.end() }
        }
    }

    // MARK: User actions

    func play(_ tracks: [Track], startAt start: Int) {
        guard tracks.indices.contains(start) else { return }
        radioGeneration += 1
        queue = tracks
        index = start
        loadCurrent(autoplay: true)
    }

    /// Plays a YouTube Music song and then what YouTube Music would play after it (its radio).
    func playRadio(_ song: Song) {
        play([song.track], startAt: 0)
        let first = song.id
        let request = radioGeneration
        radioTask = Task { [weak self] in
            guard let more = try? await YTMusic.shared.radio(first) else { return }
            // Only the queue this answer was asked for: not a later queue that happens to start with the same song.
            guard !Task.isCancelled, let self, self.radioGeneration == request, self.current?.videoId == first, self.queue.count == 1 else { return }
            self.queue += more.filter { $0.id != first && !$0.isVideo }.prefix(40).map(\.track)
            self.saveState()
            self.publishState()
            self.prepareNext()
        }
    }

    func playSongs(_ songs: [Song], startAt start: Int, shuffled: Bool = false) {
        var tracks = songs.map(\.track)
        var startIndex = start
        if shuffled { tracks.shuffle(); startIndex = 0 }
        play(tracks, startAt: startIndex)
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func resume() {
        guard current != nil, !interrupted else { return }
        failure = nil
        switch phase {
        case .idle, .failed:
            // Nothing prepared (restored, enqueued, failed): prepare now, from the shown position.
            loadCurrent(autoplay: true, startAt: position)
        case .resolving, .preparing, .seeking:
            // The load in progress starts sound when it is ready (and at the right position).
            isPlaying = true
            refreshBuffering()
            publishState()
        case .ready:
            isPlaying = true
            startIfReady()
        }
    }

    /// Stops sound now and clears the intent, so no resolver result, seek completion or item callback can start it.
    func pause() {
        isPlaying = false
        lastMediaTime = nil
        cancelPrefetch()
        artworkTask?.cancel()
        radioTask?.cancel()
        if phase == .resolving {
            invalidateLoad()
            phase = .idle
        }
        player.pause()
        if phase == .ready, pendingSeek == nil {
            let now = player.currentTime().seconds
            if now.isFinite { position = now }
        }
        refreshBuffering()
        saveState()
        publishState()
    }

    func next() {
        guard let next = nextIndex else { return }
        let wasPlaying = isPlaying
        index = next
        loadCurrent(autoplay: wasPlaying, prepare: wasPlaying)
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
        if deps.systemIntegration { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode") }
        prepareNext()
        publishState()
    }

    func previous() {
        if position > 3 || index == 0 {
            seek(to: 0)
            return
        }
        let wasPlaying = isPlaying
        index -= 1
        loadCurrent(autoplay: wasPlaying, prepare: wasPlaying)
    }

    /// The latest seek wins, whatever state the item is in: before the item is ready it replaces the start position.
    func seek(to seconds: Double) {
        guard current != nil, seconds.isFinite else { return }
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        restoredOnly = false
        position = target
        switch phase {
        case .ready, .seeking:
            startSeek(to: target)
        case .idle, .failed, .resolving, .preparing:
            seekGeneration += 1
            pendingSeek = target
        }
        saveState()
        publishState()
    }

    /// Skip button on the error alert. One step per tap: never an automatic cascade through the queue.
    func skipFailed() {
        failure = nil
        if let next = nextIndex, next != index {
            index = next
            loadCurrent(autoplay: true)
        } else {
            invalidateLoad()
            isPlaying = false
            phase = .idle
            player.pause()
            player.replaceCurrentItem(with: nil)
            position = 0
            refreshBuffering()
            saveState()
            publishState()
            if deps.systemIntegration { liveActivity.end() }
        }
    }

    // MARK: Queue editing

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        loadCurrent(autoplay: true)
    }

    func playNext(_ track: Track) {
        if queue.isEmpty { play([track], startAt: 0); return }
        restoredOnly = false
        queue.insert(track, at: index + 1)
        prepareNext()
        saveState()
        publishState()
    }

    func enqueue(_ track: Track) {
        if queue.isEmpty { queue = [track]; index = 0; loadCurrent(autoplay: false, prepare: false); return }
        restoredOnly = false
        queue.append(track)
        prepareNext()
        saveState()
        publishState()
    }

    /// Removes rows other than the current one (the queue view does not offer deleting the playing track).
    /// Editing other rows never touches the current load.
    func remove(at offsets: IndexSet) {
        let removable = offsets.filter { $0 != index && queue.indices.contains($0) }
        let before = removable.filter { $0 < index }.count
        restoredOnly = false
        queue.remove(atOffsets: IndexSet(removable))
        index -= before
        prepareNext()
        saveState()
        publishState()
    }

    func move(from offsets: IndexSet, to destination: Int) {
        let currentID = current?.id
        let currentIndex = index
        var order = Array(queue.indices)
        order.move(fromOffsets: offsets, toOffset: destination)
        let old = queue
        restoredOnly = false
        queue = order.map { old[$0] }
        index = order.firstIndex(of: currentIndex) ?? 0
        assert(current?.id == currentID)
        prepareNext()
        saveState()
        publishState()
    }

    /// Called when a track is deleted from the library.
    func forget(_ track: Track) {
        let wasCurrent = current?.id == track.id
        let before = queue[..<min(index, queue.count)].filter { $0.id == track.id }.count
        restoredOnly = false
        queue.removeAll { $0.id == track.id }
        index = max(0, index - before)
        if index >= queue.count { index = max(0, queue.count - 1) }
        if wasCurrent {
            // Invalidates the old load, so its resolver result cannot bring the deleted track back.
            loadCurrent(autoplay: false, prepare: false)
        } else {
            prepareNext()
            saveState()
            publishState()
        }
    }

    // MARK: Lock screen, Control Center, Dynamic Island

    /// Tells the system Now Playing (lock screen, Control Center, AirPods, CarPlay) and the Live Activity what is
    /// playing. Called on track changes, play/pause, seeks and queue edits only, never per second.
    func publishState() {
        guard deps.systemIntegration else { return }
        let advancing = isPlaying && phase == .ready && player.timeControlStatus == .playing
        nowPlaying.update(track: current, isPlaying: advancing, position: position, duration: duration,
                          index: index, count: queue.count, hasNext: hasNext)
        liveActivity.update(track: current, isPlaying: advancing, position: position, duration: duration, hasNext: hasNext)
    }

    // MARK: Saving and restoring the queue

    private struct SavedState: Codable {
        var trackIDs: [String]
        var index: Int
        var position: Double
        /// YouTube Music songs in the queue (they are not in the device library).
        var remote: [Track]?
    }

    private var stateWritable = true
    private var restoredOnly = false

    func saveState() {
        guard stateWritable, !restoredOnly, let file = deps.stateFile else { return }
        lastSaved = Date()
        let state = SavedState(trackIDs: queue.map(\.id), index: index, position: position, remote: queue.filter(\.isRemote))
        do { try Storage.write(JSONEncoder().encode(state), to: file) }
        catch {
            if deps.systemIntegration {
                MusicLibrary.shared.storageError = T("Не вдалося зберегти медіатеку: {0}", error.localizedDescription)
            }
        }
    }

    /// Brings back the last queue and position, paused. Playback starts only when the user presses Play.
    /// Nothing is prepared here: no address lookup, no prefetch, no audio session, no equalizer.
    private func restoreState() {
        guard let file = deps.stateFile else { return }
        let state: SavedState
        do {
            guard let saved = try Storage.read(SavedState.self, from: file) else { return }
            state = saved
        } catch {
            stateWritable = false
            return
        }
        var restored: [Track] = []
        var selected: Int?
        for (i, id) in state.trackIDs.enumerated() {
            guard let track = library.track(id: id) ?? state.remote?.first(where: { $0.id == id }) else { continue }
            if i == state.index { selected = restored.count }
            restored.append(track)
        }
        restoredOnly = true
        guard !restored.isEmpty else { return }
        queue = restored
        index = selected ?? 0
        duration = current?.duration ?? 0
        position = selected != nil && state.position.isFinite ? max(0, state.position) : 0
    }

    func shutdown() {
        networkMonitor?.cancel()
        networkMonitor = nil
        invalidateLoad()
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        controlObservation = nil
        for observer in sessionObservers { NotificationCenter.default.removeObserver(observer) }
        sessionObservers.removeAll()
        player.replaceCurrentItem(with: nil)
    }

    // MARK: Test seams (read-only)

    /// The address of the item in the player, if any.
    var loadedItemURL: URL? { (player.currentItem?.asset as? AVURLAsset)?.url }
    /// The item in the player, as callbacks identify it.
    var loadedItemID: ObjectIdentifier? { player.currentItem.map(ObjectIdentifier.init) }
    /// The start/seek position still waiting to be applied.
    var pendingSeekTarget: Double? { pendingSeek }
    /// AVPlayer's own clock for the current item.
    var transportTime: Double { player.currentTime().seconds }
    /// Whether AVPlayer has been told to make sound (rate > 0).
    var transportIsRunning: Bool { player.rate > 0 }
}
