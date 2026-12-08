import AVFoundation
import Foundation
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

    @Published private(set) var queue: [Track] = []
    @Published private(set) var index = 0
    /// True while the user wants playback (playing or waiting for data).
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var failure: Failure?

    /// Repeat: off → the whole queue → this track (same order as on Android and the computer).
    enum RepeatMode: Int { case off, all, one }
    @Published private(set) var repeatMode: RepeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "repeatMode")) ?? .off

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var hasNext: Bool { index + 1 < queue.count || (repeatMode == .all && !queue.isEmpty) }

    /// The controller the Live Activity buttons drive (see PlaybackIntentHandler).
    private(set) static weak var shared: PlayerController?

    private let player = AVPlayer()
    private let nowPlaying = NowPlaying()
    private let liveActivity = LiveActivity()
    private let library: LibraryStore
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var itemObservers: [NSObjectProtocol] = []
    private var sessionObservers: [NSObjectProtocol] = []
    private var pendingSeek: Double?
    private var lastSaved = Date.distantPast

    init(library: LibraryStore) {
        self.library = library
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
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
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

    private func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    // MARK: Observing AVPlayer

    private func observePlayer() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in self?.tick(time.seconds) }
        }
        controlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            let waitingForData = status == .waitingToPlayAtSpecifiedRate && player.reasonForWaitingToPlay != .noItemToPlay
            Task { @MainActor in
                guard let self else { return }
                let wasPlaying = self.isPlaying
                self.isBuffering = waitingForData
                self.isPlaying = status != .paused
                if wasPlaying != self.isPlaying {
                    let now = player.currentTime().seconds
                    if self.pendingSeek == nil, player.currentItem != nil, now.isFinite { self.position = now }
                    self.publishState()
                }
            }
        }
    }

    private func tick(_ seconds: Double) {
        guard pendingSeek == nil, seconds.isFinite else { return }
        position = seconds
        if isPlaying, Date().timeIntervalSince(lastSaved) > 5 { saveState() }
    }

    // MARK: Loading items

    private func loadCurrent(autoplay: Bool, startAt: Double = 0) {
        statusObservation = nil
        for observer in itemObservers { NotificationCenter.default.removeObserver(observer) }
        itemObservers = []
        failure = nil
        position = startAt
        duration = current?.duration ?? 0
        guard let track = current else {
            player.replaceCurrentItem(with: nil)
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
        let item = AVPlayerItem(url: url)
        pendingSeek = startAt > 0 ? startAt : nil
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            let seconds = item.duration.seconds
            Task { @MainActor in self?.itemStatusChanged(status, duration: seconds, track: track) }
        }
        let center = NotificationCenter.default
        itemObservers.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.finishedCurrent() }
        })
        itemObservers.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.report(track, T("Файл пошкоджено або цей формат не підтримується.")) }
        })
        player.replaceCurrentItem(with: item)
        if autoplay {
            activateSession()
            player.play()
        } else {
            player.pause()
        }
        saveState()
        publishState()
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, duration seconds: Double, track: Track) {
        guard track.id == current?.id else { return }
        switch status {
        case .readyToPlay:
            if seconds.isFinite && seconds > 0 { duration = seconds }
            if let target = pendingSeek {
                player.seek(to: CMTime(seconds: target, preferredTimescale: 600)) { [weak self] _ in
                    Task { @MainActor in self?.pendingSeek = nil }
                }
            }
            publishState()
        case .failed:
            report(track, T("Файл пошкоджено або цей формат не підтримується."))
        default:
            break
        }
    }

    private func report(_ track: Track, _ message: String) {
        player.pause()
        pendingSeek = nil
        failure = Failure(track: track, message: message)
    }

    private func finishedCurrent() {
        if repeatMode == .one {
            loadCurrent(autoplay: true)
        } else if hasNext {
            index = index + 1 < queue.count ? index + 1 : 0
            loadCurrent(autoplay: true)
        } else {
            // End of the queue: stop at the start of the last track, and close the Live Activity.
            player.pause()
            player.seek(to: .zero)
            position = 0
            saveState()
            publishState()
            liveActivity.end()
        }
    }

    // MARK: User actions

    func play(_ tracks: [Track], startAt start: Int) {
        guard tracks.indices.contains(start) else { return }
        queue = tracks
        index = start
        loadCurrent(autoplay: true)
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func resume() {
        guard current != nil else { return }
        if player.currentItem == nil || failure != nil {
            loadCurrent(autoplay: true, startAt: position)
            return
        }
        activateSession()
        player.play()
    }

    func pause() {
        player.pause()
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
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode")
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
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        position = target
        if player.currentItem?.status == .readyToPlay {
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            pendingSeek = target
        }
        saveState()
        publishState()
    }

    /// Skip button on the error alert.
    func skipFailed() {
        failure = nil
        if hasNext {
            index += 1
            loadCurrent(autoplay: true)
        } else {
            player.replaceCurrentItem(with: nil)
            position = 0
            saveState()
            publishState()
            liveActivity.end()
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
        queue.insert(track, at: index + 1)
        saveState()
        publishState()
    }

    func enqueue(_ track: Track) {
        if queue.isEmpty { queue = [track]; index = 0; loadCurrent(autoplay: false); return }
        queue.append(track)
        saveState()
        publishState()
    }

    /// Removes rows other than the current one (the queue view does not offer deleting the playing track).
    func remove(at offsets: IndexSet) {
        let removable = offsets.filter { $0 != index }
        let before = removable.filter { $0 < index }.count
        queue.remove(atOffsets: IndexSet(removable))
        index -= before
        saveState()
        publishState()
    }

    func move(from offsets: IndexSet, to destination: Int) {
        let currentID = current?.id
        let currentIndex = index
        var order = Array(queue.indices)
        order.move(fromOffsets: offsets, toOffset: destination)
        let old = queue
        queue = order.map { old[$0] }
        index = order.firstIndex(of: currentIndex) ?? 0
        assert(current?.id == currentID)
        saveState()
        publishState()
    }

    /// Called when a track is deleted from the library.
    func forget(_ track: Track) {
        if current?.id == track.id {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        let wasCurrent = current?.id == track.id
        let before = queue[..<min(index, queue.count)].filter { $0.id == track.id }.count
        queue.removeAll { $0.id == track.id }
        index = max(0, index - before)
        if index >= queue.count { index = max(0, queue.count - 1) }
        if wasCurrent {
            loadCurrent(autoplay: false)
        } else {
            saveState()
            publishState()
        }
    }

    // MARK: Lock screen, Control Center, Dynamic Island

    /// Tells the system Now Playing (lock screen, Control Center, AirPods, CarPlay) and the Live Activity what is
    /// playing. Called on track changes, play/pause, seeks and queue edits only, never per second.
    func publishState() {
        nowPlaying.update(track: current, isPlaying: isPlaying, position: position, duration: duration,
                          index: index, count: queue.count, hasNext: hasNext)
        liveActivity.update(track: current, isPlaying: isPlaying, position: position, duration: duration, hasNext: hasNext)
    }

    // MARK: Saving and restoring the queue

    private struct SavedState: Codable {
        var trackIDs: [String]
        var index: Int
        var position: Double
    }

    func saveState() {
        lastSaved = Date()
        let state = SavedState(trackIDs: queue.map(\.id), index: index, position: position)
        if let data = try? JSONEncoder().encode(state) {
            try? Storage.write(data, to: Storage.playerStateFile)
        }
    }

    /// Brings back the last queue and position, paused. Playback starts only when the user presses Play.
    private func restoreState() {
        guard let data = try? Data(contentsOf: Storage.playerStateFile),
              let state = try? JSONDecoder().decode(SavedState.self, from: data) else { return }
        var restored: [Track] = []
        var newIndex = 0
        for (i, id) in state.trackIDs.enumerated() {
            guard let track = library.track(id: id) else { continue }
            if i == state.index { newIndex = restored.count }
            restored.append(track)
        }
        guard !restored.isEmpty else { return }
        let sameTrack = state.trackIDs.indices.contains(state.index) && restored[newIndex].id == state.trackIDs[state.index]
        queue = restored
        index = newIndex
        loadCurrent(autoplay: false, startAt: sameTrack ? state.position : 0)
    }
}
