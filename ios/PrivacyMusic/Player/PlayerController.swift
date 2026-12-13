import AVFoundation
import UIKit
import Foundation
import SwiftUI // IndexSet-based move/remove used by the queue list

@MainActor
final class PlaybackClock: ObservableObject {
    @Published var position = 0.0
}

/// One audible AVPlayer with a restorable queue. Standby players stay muted and paused.
///
/// Rules from the tester's report: background audio; pause when headphones are unplugged; interruptions (calls,
/// Siri) pause and never auto-resume; the queue and position come back after a relaunch but playback only starts
/// on a user action; a broken file shows an error with a Skip button; buffering is visible.
@MainActor
final class PlayerController: ObservableObject {
    struct Failure: Identifiable {
        let id: UUID
        let track: Track
        let message: String
        var needsLogin = false
    }

    @Published private(set) var queue: [Track] = [] { didSet { queueDirty = true } }
    @Published private(set) var index = 0
    /// True while the user wants playback (playing or waiting for data).
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    let clock = PlaybackClock()
    private(set) var position: Double {
        get { clock.position }
        set {
            if UIDevice.current.userInterfaceIdiom != .phone { objectWillChange.send() }
            clock.position = newValue
        }
    }
    @Published var officialTrack: Track?
    private var transitionPoint: Any?
    private var fade: Task<Void, Never>?
    private var outgoing: AVPlayer?
    private var mixTask: Task<Void, Never>?
    private var privateQueue = PhonePolicy.offline
    private var queueDirty = true
    private let writer = DispatchQueue(label: "music.queue", qos: .utility)
    @Published private(set) var duration: Double = 0
    @Published var failure: Failure?

    /// Repeat: off → the whole queue → this track (same order as on Android and the computer).
    enum RepeatMode: Int { case off, all, one }
    @Published private(set) var repeatMode: RepeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "repeatMode")) ?? .off

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var hasNext: Bool { index + 1 < queue.count || (repeatMode == .all && !queue.isEmpty) }

    /// The controller the Live Activity buttons drive (see PlaybackIntentHandler).
    private(set) static weak var shared: PlayerController?

    private var player = AVPlayer()
    private let nowPlaying = NowPlaying()
    private let liveActivity = LiveActivity()
    private let library: LibraryStore
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var itemObservers: [NSObjectProtocol] = []
    private var sessionObservers: [NSObjectProtocol] = []
    private var pendingSeek: Double?
    /// Waiting for a YouTube Music song's address (shown as buffering).
    private var resolving = false
    private var loadToken: UUID?
    private var loadTask: Task<Void, Never>?
    private var startup: PlaybackDiagnostics?
    private var monitor: Task<Void, Never>?
    private var timing = PlaybackTiming()
    private var sourceDuration: Double?
    private var streaming = false
    private var retried = false
    private var seekToken = UUID()
    // One muted, paused buffer shared by the queue and the visible suggestion.
    private struct Standby {
        let id: String
        let url: URL
        let player: AVPlayer
    }
    private var standby: Standby? {
        willSet {
            standbyItemObservation = nil
            standbyPlayerObservation = nil
            standby?.player.cancelPendingPrerolls()
        }
    }
    private var standbyItemObservation: NSKeyValueObservation?
    private var standbyPlayerObservation: NSKeyValueObservation?
    #if DEBUG
    private(set) var usedPreparedAudio = false
    func hasPreparedAudio(_ id: String) -> Bool {
        guard let entry = standby, entry.id == id, entry.player.rate == 0, entry.player.isMuted,
              let item = entry.player.currentItem, item.status == .readyToPlay else { return false }
        return item.loadedTimeRanges.contains { $0.timeRangeValue.duration.seconds > 0.1 }
    }
    #endif
    private var tailTask: Task<Void, Never>?
    private var prepareTask: Task<Void, Never>?
    private var preparingID: String?
    private var radioRequest = UUID()
    private var sleepTask: Task<Void, Never>?
    private var order: [Int]?
    @Published private(set) var shuffled = false
    @Published private(set) var sleepMinutes = 0
    private var lastSaved = Date.distantPast

    struct Dependencies {
        let resolve: @Sendable (String) async throws -> URL
        let prefetch: @Sendable (String) -> Void
        let downloadedFile: (String) -> URL?
        let stateFile: URL?
        let systemIntegration: Bool
    }
    private let dependencies: Dependencies?
    private var integrated: Bool { dependencies?.systemIntegration ?? true }
    private var stateFile: URL? { if let dependencies { return dependencies.stateFile }; return Storage.playerStateFile }
    private var stateWritable = true
    private var waitingForEQ = false
    private var started = false
    private var radioTask: Task<Void, Never>?
    private(set) var loadGeneration = UUID()
    private(set) var staleResultsIgnored = 0
    var seekGeneration: UUID { seekToken }
    var loadedItemID: ObjectIdentifier? { player.currentItem.map { ObjectIdentifier($0) } }
    #if DEBUG
    enum Phase { case idle, resolving, preparing, ready, failed }
    var phase: Phase {
        if failure != nil { return .failed }
        if resolving { return .resolving }
        guard let item = player.currentItem else { return .idle }
        return item.status == .readyToPlay && (!isPlaying || started) && !waitingForEQ && pendingSeek == nil ? .ready : .preparing
    }
    var loadedItemURL: URL? { (player.currentItem?.asset as? AVURLAsset)?.url }
    var transportTime: Double { player.currentTime().seconds }
    var transportIsRunning: Bool { player.rate > 0 }
    var pendingSeekTarget: Double? { pendingSeek }
    func shutdown() {
        pause()
        tailTask?.cancel()
        sleepTask?.cancel()
        statusObservation = nil
        controlObservation = nil
        if let timeObserver { player.removeTimeObserver(timeObserver); self.timeObserver = nil }
        for observer in itemObservers + sessionObservers { NotificationCenter.default.removeObserver(observer) }
        player.replaceCurrentItem(with: nil)
        writer.sync {}
    }
    #endif

    init(library: LibraryStore, dependencies: Dependencies? = nil) {
        self.dependencies = dependencies
        self.library = library
        player.allowsExternalPlayback = true
        if !integrated { repeatMode = .off; restoreState(); return }
        configureSession()
        observePlayer()
        restoreState()
        Self.shared = self
        NowPlaying.registerCommands(for: self)
        publishState()
    }

    // MARK: Audio session

    private func configureSession() {
        // Setting the category does not activate audio or ask for any permission; activation happens on Play.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        let center = NotificationCenter.default
        sessionObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt else { return }
            guard AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else {
                Task { @MainActor in self?.refreshClock(); self?.publishState() }
                return
            }
            // Headphones (wired or Bluetooth) went away: never continue on the speaker.
            Task { @MainActor in self?.pause() }
        })
        sessionObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            // The system already paused us. On .ended we deliberately do nothing: no auto-resume after calls/Siri.
            Task { @MainActor in self?.pause() }
        })
    }

    private func startIfReady() {
        guard !started, isPlaying, !resolving, !waitingForEQ, pendingSeek == nil, failure == nil,
              let track = current, player.currentItem?.status == .readyToPlay else { return }
        if integrated {
            startup?.event("Session activation")
            do { try AVAudioSession.sharedInstance().setActive(true) }
            catch { report(track, T("Не вдалося відтворити")); return }
        }
        startup?.event("Play requested")
        started = true
        player.playImmediately(atRate: 1)
        monitorProgress()
        prepareNext()
    }

    // MARK: Observing AVPlayer

    private var limitedPower = false
    private func observePlayer() {
        limitedPower = PhonePolicy.energySaving
        let interval = CMTime(seconds: limitedPower ? 0.75 : 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let item = self.player.currentItem else { return }
                // An already queued callback can outlive its item. Read the active item's clock.
                self.tick(item.currentTime().seconds)
            }
        }
        controlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshClock() }
        }
    }

    private func refreshClock() {
        let waiting = isPlaying && (resolving || pendingSeek != nil || player.timeControlStatus != .playing)
        if isPlaying && !waiting { startup?.playing() }
        guard waiting != isBuffering else { return }
        isBuffering = waiting
        if pendingSeek == nil, let now = player.currentItem?.currentTime().seconds, now.isFinite {
            if !waiting && now > position { noteFirstProgress() }
            position = max(0, now)
        }
        publishState()
    }

    private func monitorProgress() {
        monitor?.cancel()
        timing.reset(now: ProcessInfo.processInfo.systemUptime, position: position)
        guard integrated, isPlaying, streaming else { return }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard !Task.isCancelled, let self, self.isPlaying, let track = self.current else { return }
                let seconds = self.player.currentItem?.currentTime().seconds ?? self.position
                let action = self.timing.check(now: ProcessInfo.processInfo.systemUptime, position: seconds,
                                               resolving: self.resolving, retried: self.retried)
                switch action {
                case .play:
                    self.refreshClock()
                case .buffer:
                    if !self.isBuffering { self.isBuffering = true; self.publishState() }
                case .retry, .fail:
                    self.streamFailure(track, allowRetry: action == .retry)
                    return
                }
            }
        }
    }

    private func streamFailure(_ track: Track, allowRetry: Bool = false) {
        guard isPlaying, failure == nil else { return }
        if streaming && !retried && allowRetry && !PhonePolicy.offline {
            loadCurrent(autoplay: true, startAt: position, retry: true)
        } else {
            report(track, streaming ? T("Зв'язок із YouTube перервався.") : T("Файл пошкоджено або цей формат не підтримується."))
        }
    }

    // Count media progress, never a seek jump or time spent waiting for the server.
    private var listen: (videoId: String, record: Int?, heard: Int64)?

    private func countListening(delta: Double) {
        guard isPlaying, !isBuffering, let track = current, !track.isBundled,
              !PhonePolicy.offline, MusicLibrary.shared.statsOn, delta > 0, delta < 3 else { return }
        let id = track.videoId ?? "local:" + track.id
        if let record = listen?.record, record != MusicLibrary.shared.activePlay { listen = nil }
        if listen?.videoId != id { finishListening(); listen = (id, nil, 0) }
        let before = listen!.heard
        listen!.heard += Int64((delta * 1000).rounded())
        if listen!.record == nil, listen!.heard >= 1000 {
            var song = MusicLibrary.song(from: track) ?? Song(id: id, title: track.title,
                artists: [NameRef(name: track.displayArtist, id: nil)], album: track.album.map { NameRef(name: $0, id: nil) })
            if duration > 0, duration < 604800 { song.duration = Int(duration.rounded()) }
            listen!.record = MusicLibrary.shared.startPlay(song)
        }
        if let r = listen!.record, before / 30_000 != listen!.heard / 30_000 {
            MusicLibrary.shared.updatePlay(r, ms: listen!.heard, final: true)
        }
    }

    private func finishListening() {
        if let l = listen, let r = l.record { MusicLibrary.shared.updatePlay(r, ms: l.heard, final: true) }
        listen = nil
    }

    private func noteFirstProgress() {
        guard let startup, isPlaying, player.currentItem?.status == .readyToPlay else { return }
        startup.ready()
        startup.progress()
        self.startup = nil
    }

    private func tick(_ seconds: Double) {
        guard pendingSeek == nil, seconds.isFinite, !resolving else { return }
        if seconds > position && player.timeControlStatus == .playing {
            if startup != nil { noteFirstProgress() }
            countListening(delta: seconds - position)
        }
        position = seconds
        if isPlaying, Date().timeIntervalSince(lastSaved) > 15 { saveState() }
    }

    // MARK: Loading items

    private func loadCurrent(autoplay: Bool, startAt: Double = 0, retry: Bool = false) {
        loadGeneration = UUID()
        started = false
        waitingForEQ = false
        player.pause()
        if integrated { Equalizer.shared.bind(nil, song: nil) }
        radioTask?.cancel()
        radioRequest = UUID()
        monitor?.cancel()
        startup?.cancel()
        startup = nil
        loadTask?.cancel()
        loadTask = nil
        stopFade()
        cancelTransition()
        tailTask?.cancel()
        retried = retry
        streaming = false
        sourceDuration = nil
        loadToken = nil
        seekToken = UUID()
        pendingSeek = nil
        resolving = false
        isPlaying = autoplay && current != nil
        isBuffering = isPlaying
        if !retry { finishListening() }
        if !autoplay || current?.videoId != preparingID { cancelPreparation() }
        if !autoplay || current?.videoId != standby?.id { standby = nil }
        statusObservation = nil
        for observer in itemObservers { NotificationCenter.default.removeObserver(observer) }
        itemObservers = []
        failure = nil
        position = startAt
        duration = current?.duration ?? 0
        guard autoplay, let track = current else {
            player.replaceCurrentItem(with: nil)
            saveState()
            publishState()
            return
        }
        if integrated, autoplay, !retry, startAt == 0, !PhonePolicy.offline, PlaybackDiagnostics.shared.enabled {
            startup = .shared
            startup?.begin()
        }
        if let dependencies, let id = track.videoId, let file = dependencies.downloadedFile(id) {
            attach(file, track: track, autoplay: autoplay, startAt: startAt)
            return
        }
        if dependencies == nil, let videoId = track.videoId, let file = Downloads.localFile(videoId) ?? TripCache.local(videoId) {
            // Offline metadata may predate precise stream lengths. Treat it as a hint only.
            let saved = Downloads.shared.songs.first { $0.id == videoId }?.duration
            if let saved, saved > 0 { duration = Double(saved) }
            attach(file, track: track, autoplay: autoplay, startAt: startAt)
            return
        }
        if let videoId = track.videoId {
            // A YouTube Music song: find its audio address first (a few seconds; the next one is prepared ahead).
            player.replaceCurrentItem(with: nil)
            if PhonePolicy.offline || !autoplay {
                isBuffering = false
                isPlaying = false
                if autoplay { report(track, "У приватному режимі доступні тільки збережені пісні.") }
                publishState()
                return
            }
            if UserDefaults.standard.bool(forKey: "phone.official"), PlaylistShare.isID(videoId) {
                isPlaying = false
                isBuffering = false
                startup?.cancel()
                startup = nil
                officialTrack = track
                publishState()
                return
            }
            resolving = true
            streaming = true
            monitorProgress()
            let token = UUID()
            loadToken = token
            loadTask = Task { [weak self, dependencies] in
                do {
                    try Task.checkCancellation()
                    if retry { await StreamResolver.shared.forget(videoId) }
                    let source: StreamResolver.Resolved
                    if let dependencies {
                        source = .init(url: try await dependencies.resolve(videoId), expires: .distantFuture, duration: nil)
                    } else {
                        source = try await StreamResolver.shared.stream(for: videoId)
                    }
                    guard let self else { return }
                    guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                    self.resolving = false
                    self.startup?.resolved(source)
                    if track.artist?.isEmpty != false, let artist = source.artist, !artist.isEmpty,
                       self.current?.id == track.id {
                        self.queue[self.index].artist = artist
                    }
                    self.sourceDuration = source.duration
                    if let duration = source.duration { self.duration = duration }
                    self.attach(source.url, track: track, autoplay: self.isPlaying, startAt: self.position)
                } catch {
                    guard let self else { return }
                    guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                    self.resolving = false
                    if StreamResolver.kind(of: error) == .cancelled { self.pause(); return }
                    let login = (error as? StreamResolver.Failure)?.needsLogin == true
                    if login { self.clearPreloading() }
                    self.report(track, error.localizedDescription, login: login)
                }
            }
            saveState()
            publishState()
            return
        }
        guard let url = track.fileURL, FileManager.default.fileExists(atPath: url.path) else {
            player.replaceCurrentItem(with: nil)
            report(track, T("Файл не знайдено. Можливо, його видалено."))
            saveState()
            publishState()
            return
        }
        attach(url, track: track, autoplay: autoplay, startAt: startAt)
    }

    /// Puts a ready item into the player (a local file, or a YouTube Music song once its address is known).
    private func attach(_ url: URL, track: Track, autoplay: Bool, startAt: Double) {
        let item: AVPlayerItem
        let prepared = standby?.url == url ? standby : nil
        clearPreloading()
        let useBuffer = fastStart && !externalRoute && startAt == 0 && autoplay
        if useBuffer, let standby = prepared?.player, let buffered = standby.currentItem,
           buffered.status != .failed, standby.status != .failed {
            // AVPlayerItem belongs to one player. Promote that player so its decoded buffer survives.
            player.pause()
            controlObservation = nil
            if let timeObserver { player.removeTimeObserver(timeObserver) }
            player.replaceCurrentItem(with: nil)
            player = standby
            player.cancelPendingPrerolls()
            player.allowsExternalPlayback = true
            player.isMuted = false
            item = buffered
            observePlayer()
        } else {
            item = AVPlayerItem(url: url)
        }
        let promoted = player.currentItem === item
        #if DEBUG
        usedPreparedAudio = promoted
        #endif
        if let startup {
            let ready = promoted && item.status == .readyToPlay &&
                item.loadedTimeRanges.contains { $0.timeRangeValue.duration.seconds > 0.1 }
            startup.attaching(prepared: ready)
            if item.status == .readyToPlay { startup.ready() }
        }
        item.preferredForwardBufferDuration = 1.5
        let generation = loadGeneration
        if integrated, let setup = Equalizer.shared.bind(item, song: track.videoId ?? track.id) {
            startup?.event("EQ installation")
            waitingForEQ = true
            Task { [weak self] in
                await setup.value
                guard let self, self.loadGeneration == generation, self.player.currentItem === item else { return }
                self.startup?.event("EQ installation finished")
                self.waitingForEQ = false
                self.startIfReady()
            }
        }
        pendingSeek = startAt > 0 ? startAt : nil
        statusObservation = item.observe(\.status, options: promoted ? [.initial, .new] : [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                self.itemStatusChanged(item, track: track)
            }
        }
        let center = NotificationCenter.default
        itemObservers.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item, self.isPlaying else { return }
                self.finishedCurrent(ObjectIdentifier(item), generation: generation)
            }
        })
        itemObservers.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                self.streamFailure(track)
            }
        })
        if !promoted { player.replaceCurrentItem(with: item) }
        monitorProgress()
        saveState()
        publishState()
    }

    private var fastStart: Bool { PhonePolicy.canPrepare }

    func changePrivacy(_ enabled: Bool) {
        clearPreloading()
        if enabled {
            PlaybackDiagnostics.shared.enabled = false
            privateQueue = true
            officialTrack = nil
            Link.shared.syncOn = false
            Link.shared.enabled = false
            TripCache.shared.cancel()
            Downloads.shared.cancelPending()
            if streaming { pause(); player.replaceCurrentItem(with: nil) }
            listen = nil
            Net.cancelPending()
            Task { await StreamResolver.shared.clear(); await YTMusic.shared.resetVisitor() }
        } else {
            // Do not publish private playback into the restored queue.
            leaveProfile()
            privateQueue = false
            enterProfile()
        }
        publishState()
    }

    private var externalRoute: Bool {
        player.isExternalPlaybackActive || AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    func powerChanged() {
        if !fastStart { clearPreloading() }
        guard limitedPower != PhonePolicy.energySaving else { return }
        if PhonePolicy.energySaving {
            cancelTransition()
            stopFade()
            tailTask?.cancel()
            CoverMemory.clear()
        }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        controlObservation = nil
        observePlayer()
    }

    private func cancelPreparation() {
        prepareTask?.cancel()
        prepareTask = nil
        preparingID = nil
    }

    func clearPreloading() {
        cancelPreparation()
        standby = nil
    }

    private func schedulePreparation(_ track: Track, delay: Double, queued: Bool) {
        guard fastStart, let id = track.videoId, !externalRoute,
              Downloads.localFile(id) == nil, TripCache.local(id) == nil else { clearPreloading(); return }
        if standby?.id == id { return }
        clearPreloading()
        preparingID = id
        prepareTask = Task(priority: .utility) { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) } catch { return }
            guard !Task.isCancelled, self?.isPlaying == queued, self?.resolving == false,
                  await StreamResolver.shared.preparationAllowed(),
                  let resolved = try? await StreamResolver.shared.stream(for: id),
                  !Task.isCancelled, let self, self.fastStart, !self.externalRoute,
                  self.isPlaying == queued, !self.resolving else { return }
            self.buffer(id, url: resolved.url)
        }
    }

    private func buffer(_ id: String, url: URL) {
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 1.5
        let silent = AVPlayer()
        silent.isMuted = true
        silent.allowsExternalPlayback = false
        standby = Standby(id: id, url: url, player: silent)
        // Both statuses must be ready before preroll. A stale callback must never
        // target an already promoted player or a newer queue entry.
        standbyItemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak silent] _, _ in
            Task { @MainActor in self?.checkStandby(silent) }
        }
        standbyPlayerObservation = silent.observe(\.status, options: [.initial, .new]) { [weak self, weak silent] _, _ in
            Task { @MainActor in self?.checkStandby(silent) }
        }
        silent.replaceCurrentItem(with: item)
    }

    private func checkStandby(_ candidate: AVPlayer?) {
        guard let candidate, candidate === standby?.player, standbyItemObservation != nil,
              let item = candidate.currentItem else { return }
        guard fastStart, !externalRoute, candidate.status != .failed, item.status != .failed else {
            clearPreloading()
            return
        }
        if candidate.status == .readyToPlay && item.status == .readyToPlay {
            standbyItemObservation = nil
            standbyPlayerObservation = nil
            candidate.preroll(atRate: 1) { _ in }
        }
    }

    func preheat(_ songs: [Song]) {
        guard !resolving, !isPlaying else { return }
        guard let song = songs.first(where: { !$0.isVideo }) else { clearPreloading(); return }
        schedulePreparation(song.track, delay: 0.22, queued: false)
    }

    private func prepareNext() {
        cancelTransition()
        guard isPlaying, started, !resolving, repeatMode != .one else { clearPreloading(); return }
        if let dependencies {
            if index + 1 < queue.count, let id = queue[index + 1].videoId, dependencies.downloadedFile(id) == nil {
                dependencies.prefetch(id)
            }
            return
        }
        if let item = player.currentItem, item.status == .readyToPlay { planTransition(item) }
        let next = repeatMode == .one ? current : (index + 1 < queue.count ? queue[index + 1] : (repeatMode == .all ? queue.first : nil))
        guard let next else { clearPreloading(); return }
        let delay = duration.isFinite && duration > 0 ? max(0, min(3600, duration - position - 24)) : 2
        schedulePreparation(next, delay: delay, queued: true)
    }

    private func cancelTransition() {
        mixTask?.cancel()
        mixTask = nil
        if let transitionPoint { player.removeTimeObserver(transitionPoint) }
        transitionPoint = nil
    }

    private func stopFade() {
        fade?.cancel()
        outgoing?.pause()
        outgoing = nil
        fade = nil
    }

    private func planTransition(_ item: AVPlayerItem) {
        let maximum = UserDefaults.standard.double(forKey: "phone.transition")
        guard maximum >= 0.5, !PhonePolicy.energySaving, !externalRoute, isPlaying, repeatMode != .one,
              index + 1 < queue.count, let current, !current.isBundled,
              let url = (item.asset as? AVURLAsset)?.url, url.isFileURL else { return }
        let next = queue[index + 1]
        guard current.album == nil || current.album != next.album,
              let target = next.fileURL ?? next.videoId.flatMap({ Downloads.localFile($0) ?? TripCache.local($0) }) else { return }
        let length = duration
        mixTask = Task { [weak self] in
            let work = Task.detached(priority: .utility) { () -> Double? in
                guard let a = QuietTail.envelope(url, tail: true), let b = QuietTail.envelope(target, tail: false) else { return nil }
                return BeatGrid.overlap(tail: a, head: b, maximum: maximum)
            }
            let seconds = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            guard let self, let seconds, !Task.isCancelled, self.player.currentItem === item,
                  abs(item.duration.seconds - length) < 0.15, self.position < length - seconds else { return }
            let point = NSValue(time: CMTime(seconds: length - seconds, preferredTimescale: 600))
            self.transitionPoint = self.player.addBoundaryTimeObserver(forTimes: [point], queue: .main) { [weak self] in
                Task { @MainActor in
                    guard let self, self.isPlaying, !self.externalRoute, !PhonePolicy.energySaving,
                          self.player.currentItem === item, self.repeatMode != .one, self.pendingSeek == nil,
                          self.index + 1 < self.queue.count, self.queue[self.index + 1] == next,
                          UserDefaults.standard.double(forKey: "phone.transition") >= seconds,
                          FileManager.default.fileExists(atPath: target.path),
                          abs(item.currentTime().seconds - (length - seconds)) < 0.12 else { return }
                    self.cancelTransition()
                    let old = self.player
                    if let observer = self.timeObserver { old.removeTimeObserver(observer) }
                    self.controlObservation = nil
                    self.player = AVPlayer()
                    self.observePlayer()
                    self.index += 1
                    self.loadCurrent(autoplay: true)
                    self.outgoing = old
                    self.fade = Task { [weak self] in
                        for _ in 0..<50 {
                            guard !Task.isCancelled, self?.outgoing === old else { return }
                            if self?.player.timeControlStatus == .playing { break }
                            do { try await Task.sleep(nanoseconds: 20_000_000) } catch { return }
                        }
                        guard self?.player.timeControlStatus == .playing else { self?.stopFade(); return }
                        for step in 1...24 {
                            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1e9 / 24)) } catch { return }
                            old.volume = 1 - Float(step) / 24
                        }
                        old.pause()
                        self?.outgoing = nil
                    }
                }
            }
        }
    }

    private func checkTail(_ item: AVPlayerItem, track: Track) {
        guard !PhonePolicy.energySaving, UIDevice.current.userInterfaceIdiom == .phone, hasNext, repeatMode != .one,
              UserDefaults.standard.object(forKey: "phone.trimTail") as? Bool != false,
              let url = (item.asset as? AVURLAsset)?.url, url.isFileURL, !track.isBundled else { return }
        let next = queue[index + 1 < queue.count ? index + 1 : 0]
        if let album = track.album, album == next.album { return }
        let length = duration
        tailTask = Task { [weak self] in
            let scan = Task.detached(priority: .utility) { QuietTail.end(of: url, duration: length) }
            let end = await withTaskCancellationHandler(operation: { await scan.value }, onCancel: { scan.cancel() })
            guard let end, !Task.isCancelled, let self, self.player.currentItem === item,
                  self.duration > end, self.position < end, self.hasNext else { return }
            item.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
            self.duration = end
            self.publishState()
        }
    }

    private func itemStatusChanged(_ item: AVPlayerItem, track: Track) {
        switch item.status {
        case .readyToPlay:
            startup?.ready()
            let seconds = item.duration.seconds
            if track.isRemote, let limit = PlaybackTiming.remoteLimit(container: seconds, source: sourceDuration,
                                                                        catalogue: duration) {
                #if DEBUG
                print("Adjusting native duration from \(seconds) to \(limit)")
                #endif
                duration = limit
                item.forwardPlaybackEndTime = CMTime(seconds: limit, preferredTimescale: 600)
            } else if seconds.isFinite && seconds > 0 {
                duration = seconds
            }
            if let target = pendingSeek {
                // A previously persisted position may land in the old empty tail.
                seek(to: duration > 0 && target >= duration ? 0 : target)
            }
            publishState()
            startIfReady()
            guard integrated else { return }
            checkTail(item, track: track)
            // Some containers continue long after their only audio track. Don't truncate
            // genuine extended versions based on catalogue estimates or another track's clock.
            Task { [weak self] in
                guard let tracks = try? await item.asset.loadTracks(withMediaType: .audio), tracks.count == 1,
                      let range = try? await tracks[0].load(.timeRange),
                      let limit = PlaybackTiming.audioLimit(container: seconds, audioEnd: range.end.seconds),
                      let self, self.player.currentItem === item, limit < self.duration else { return }
                item.forwardPlaybackEndTime = range.end
                self.duration = limit
                if self.position >= limit, self.isPlaying { self.finishedCurrent() }
                else { self.publishState() }
            }
        case .failed:
            streamFailure(track)
        default:
            break
        }
    }

    private func report(_ track: Track, _ message: String, login: Bool = false) {
        pause()
        player.replaceCurrentItem(with: nil)
        pendingSeek = nil
        failure = Failure(id: loadGeneration, track: track, message: message, needsLogin: login)
    }

    private func finishedCurrent() {
        guard let id = loadedItemID else { return }
        finishedCurrent(id, generation: loadGeneration)
    }

    func finishedCurrent(_ id: ObjectIdentifier, generation: UUID) {
        guard generation == loadGeneration, loadedItemID == id, isPlaying, started, pendingSeek == nil else { return }
        if repeatMode == .one {
            loadCurrent(autoplay: true)
        } else if hasNext {
            index = index + 1 < queue.count ? index + 1 : 0
            loadCurrent(autoplay: true)
        } else {
            // End of the queue: stop at the start of the last track, and close the Live Activity.
            loadCurrent(autoplay: false)
            liveActivity.end()
        }
    }

    // MARK: User actions

    func play(_ tracks: [Track], startAt start: Int) {
        guard tracks.indices.contains(start) else { return }
        radioRequest = UUID()
        resetShuffle()
        queue = tracks
        index = start
        loadCurrent(autoplay: true)
    }

    /// Plays a YouTube Music song and then what YouTube Music would play after it (its radio).
    func playRadio(_ song: Song) {
        play([song.track], startAt: 0)
        let first = song.id
        let token = radioRequest
        radioTask = Task { [weak self] in
            guard let more = try? await YTMusic.shared.radio(first) else { return }
            guard let self, self.radioRequest == token, self.current?.videoId == first, self.queue.count == 1 else { return }
            self.queue += more.filter { $0.id != first && !$0.isVideo && !PhoneTaste.shared.isHidden($0.id) }.prefix(40).map(\.track)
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
        guard current != nil, !isPlaying else { return }
        if player.currentItem == nil || player.currentItem?.status == .failed || failure != nil {
            loadCurrent(autoplay: true, startAt: position)
            return
        }
        isPlaying = true
        monitorProgress()
        startIfReady()
        refreshClock()
        publishState()
    }

    func pause() {
        started = false
        radioTask?.cancel()
        radioRequest = UUID()
        stopFade()
        cancelTransition()
        clearPreloading()
        loadTask?.cancel()
        loadTask = nil
        startup?.cancel()
        startup = nil
        monitor?.cancel()
        if resolving { loadToken = nil; resolving = false }
        player.pause()
        if let seconds = player.currentItem?.currentTime().seconds, seconds.isFinite, pendingSeek == nil {
            position = max(0, seconds)
        }
        if let entry = listen, let r = entry.record {
            MusicLibrary.shared.updatePlay(r, ms: entry.heard, final: true)
        }
        isPlaying = false
        isBuffering = false
        publishState()
        saveState()
    }

    func next() {
        guard hasNext else { return }
        let wasPlaying = isPlaying
        index = index + 1 < queue.count ? index + 1 : 0
        loadCurrent(autoplay: wasPlaying)
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
        prepareNext()
        if integrated { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode") }
        publishState()
    }

    func previous() {
        if position > 3 || index == 0 {
            seek(to: 0)
            return
        }
        let wasPlaying = isPlaying
        index -= 1
        loadCurrent(autoplay: wasPlaying)
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        startup?.cancel()
        startup = nil
        stopFade()
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        position = target
        pendingSeek = target
        let generation = loadGeneration
        let token = UUID()
        started = false
        player.pause()
        cancelTransition()
        seekToken = token
        if let item = player.currentItem, item.status == .readyToPlay {
            monitorProgress()
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] completed in
                Task { @MainActor in
                    guard let self, self.player.currentItem === item else { return }
                    self.seekFinished(completed, seek: token, generation: generation)
                }
            }
        }
        refreshClock()
        saveState()
        publishState()
    }

    func seekFinished(_ completed: Bool, seek: UUID, generation: UUID) {
        guard generation == loadGeneration, seek == seekToken, pendingSeek != nil else { return }
        pendingSeek = nil
        if !completed { pause(); return }
        if player.currentTime().seconds.isFinite { position = max(0, player.currentTime().seconds) }
        startIfReady()
        refreshClock()
        saveState()
        publishState()
    }

    /// Skip button on the error alert.
    func skipFailed() {
        failure = nil
        if hasNext {
            index = index + 1 < queue.count ? index + 1 : 0
            loadCurrent(autoplay: true)
        } else {
            player.replaceCurrentItem(with: nil)
            position = 0
            saveState()
            publishState()
            liveActivity.end()
        }
    }

    func setSleepTimer(_ minutes: Int) {
        sleepTask?.cancel()
        sleepMinutes = min(1440, max(0, minutes))
        guard sleepMinutes > 0 else { return }
        let end = Date().addingTimeInterval(Double(sleepMinutes) * 60)
        sleepTask = Task { [weak self] in
            while !Task.isCancelled {
                let remaining = end.timeIntervalSinceNow
                if remaining <= 0 { self?.sleepMinutes = 0; self?.pause(); return }
                self?.sleepMinutes = Int(ceil(remaining / 60))
                do { try await Task.sleep(nanoseconds: UInt64(min(60, remaining) * 1e9)) } catch { return }
            }
        }
    }

    private func resetShuffle() { shuffled = false; order = nil }

    func toggleShuffle() {
        guard queue.count > 1 else { return }
        let old = queue
        if let order, order.count == queue.count {
            index = order[index]
            for (i, original) in order.enumerated() { queue[original] = old[i] }
            resetShuffle()
        } else {
            let permutation = [index] + queue.indices.filter { $0 != index }.shuffled()
            queue = permutation.map { old[$0] }
            order = permutation
            index = 0
            shuffled = true
        }
        prepareNext()
        saveState()
        publishState()
    }

    func leaveProfile() {
        PlaybackDiagnostics.shared.enabled = false
        Equalizer.shared.flush()
        Equalizer.shared.bind(nil, song: nil)
        pause()
        finishListening()
        radioRequest = UUID()
        clearPreloading()
        resetShuffle()
        setSleepTimer(0)
        loadToken = nil
        loadGeneration = UUID()
        pendingSeek = nil
        waitingForEQ = false
        officialTrack = nil
        seekToken = UUID()
        player.replaceCurrentItem(with: nil)
        queue = []
        index = 0
        position = 0
        duration = 0
        failure = nil
        publishState()
    }

    func enterProfile() { restoreState(); publishState() }

    func playAlternative(_ song: Song, for track: Track) {
        guard current?.id == track.id else { return }
        queue[index] = song.track
        loadCurrent(autoplay: true)
    }

    // MARK: Queue editing

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        loadCurrent(autoplay: true)
    }

    func playNext(_ track: Track) {
        if queue.isEmpty { play([track], startAt: 0); return }
        resetShuffle()
        queue.insert(track, at: index + 1)
        prepareNext()
        saveState()
        publishState()
    }

    func enqueue(_ track: Track) {
        if queue.isEmpty { queue = [track]; index = 0; loadCurrent(autoplay: false); return }
        resetShuffle()
        queue.append(track)
        if index + 2 == queue.count { prepareNext() }
        saveState()
        publishState()
    }

    /// Removes rows other than the current one (the queue view does not offer deleting the playing track).
    func remove(at offsets: IndexSet) {
        resetShuffle()
        let removable = offsets.filter { $0 != index }
        let before = removable.filter { $0 < index }.count
        queue.remove(atOffsets: IndexSet(removable))
        index -= before
        prepareNext()
        saveState()
        publishState()
    }

    func move(from offsets: IndexSet, to destination: Int) {
        resetShuffle()
        let currentID = current?.id
        let currentIndex = index
        var order = Array(queue.indices)
        order.move(fromOffsets: offsets, toOffset: destination)
        let old = queue
        queue = order.map { old[$0] }
        index = order.firstIndex(of: currentIndex) ?? 0
        assert(current?.id == currentID)
        prepareNext()
        saveState()
        publishState()
    }

    /// Called when a track is deleted from the library.
    func forget(_ track: Track) {
        if current?.id == track.id {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        resetShuffle()
        let wasCurrent = current?.id == track.id
        let before = queue[..<min(index, queue.count)].filter { $0.id == track.id }.count
        queue.removeAll { $0.id == track.id }
        index = max(0, index - before)
        if index >= queue.count { index = max(0, queue.count - 1) }
        if wasCurrent {
            loadCurrent(autoplay: false)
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
        guard integrated else { return }
        let advancing = isPlaying && !isBuffering && pendingSeek == nil && player.timeControlStatus == .playing
        nowPlaying.update(track: current, isPlaying: advancing, position: position, duration: duration,
                          index: index, count: queue.count, hasNext: hasNext)
        if UIDevice.current.userInterfaceIdiom != .phone {
            liveActivity.update(track: current, isPlaying: advancing, position: position, duration: duration, hasNext: hasNext)
        }
    }

    // MARK: Saving and restoring the queue

    private struct SavedState: Codable {
        var trackIDs: [String]
        var index: Int
        var position: Double
        /// YouTube Music songs in the queue (they are not in the device library).
        var remote: [Track]?
        var revision: UUID?
    }

    private var revision = UUID()
    private struct Bookmark: Codable {
        let revision: UUID
        let index: Int
        let position: Double
    }

    func saveState() {
        lastSaved = Date()
        guard stateWritable, !privateQueue, !PhonePolicy.offline, let file = stateFile else { return }
        let changed = queueDirty
        queueDirty = false
        if changed { revision = UUID() }
        let mark = Bookmark(revision: revision, index: index, position: position)
        let tracks = changed ? queue : []
        writer.async {
            if changed {
                let snapshot = SavedState(trackIDs: tracks.map(\.id), index: mark.index, position: mark.position,
                                          remote: tracks.filter(\.isRemote), revision: mark.revision)
                guard let data = try? JSONEncoder().encode(snapshot),
                      (try? Storage.write(data, to: file)) != nil else { return }
            }
            if let data = try? JSONEncoder().encode(mark) {
                try? Storage.write(data, to: file.appendingPathExtension("position"))
            }
        }
    }

    /// Brings back the last queue and position, paused. Playback starts only when the user presses Play.
    private func restoreState() {
        stateWritable = true
        guard !PhonePolicy.offline, let file = stateFile else { return }
        writer.sync {}
        var state: SavedState
        do {
            guard let saved = try Storage.read(SavedState.self, from: file) else { return }
            state = saved
        } catch {
            stateWritable = false
            return
        }
        if let data = try? Data(contentsOf: file.appendingPathExtension("position")),
           let mark = try? JSONDecoder().decode(Bookmark.self, from: data), mark.revision == state.revision {
            state.index = mark.index
            state.position = mark.position
        }
        let byID = Dictionary((state.remote ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var restored: [Track] = []
        var newIndex = 0
        for (i, id) in state.trackIDs.enumerated() {
            guard let track = library.track(id: id) ?? byID[id] else { continue }
            if i == state.index { newIndex = restored.count }
            restored.append(track)
        }
        guard !restored.isEmpty else { return }
        let sameTrack = state.trackIDs.indices.contains(state.index) && restored[newIndex].id == state.trackIDs[state.index]
        queue = restored
        index = newIndex
        duration = current?.duration ?? 0
        position = sameTrack ? max(0, state.position) : 0
    }
}
