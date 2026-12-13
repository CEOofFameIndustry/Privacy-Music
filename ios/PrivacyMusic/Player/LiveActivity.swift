import ActivityKit
import Foundation
import UIKit

/// Starts, updates and ends the Live Activity (Dynamic Island, lock screen). Updates only on track changes,
/// play/pause and seeks; the progress moves by itself in the widget. No push notifications, no App Group.
@MainActor
final class LiveActivity {
    static let enabledKey = "live_activity"
    static let hideDetailsKey = "live_activity_private"

    private var activity: Activity<PlayerActivityAttributes>?
    private var lastState: PlayerActivityAttributes.ContentState?
    private var thumbnail: (trackID: String, data: Data?)?

    init() {
        // An activity left over from a previous run (the app was closed): keep one, update it below, end the rest.
        // iPhone already has Now Playing. Dismiss any custom banner from a previous install.
        if UIDevice.current.userInterfaceIdiom == .phone { end(); return }
        let existing = Activity<PlayerActivityAttributes>.activities
        activity = existing.first
        for extra in existing.dropFirst() {
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
    }

    static var isEnabled: Bool {
        UIDevice.current.userInterfaceIdiom != .phone && (UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true)
    }
    static var hidesDetails: Bool { UserDefaults.standard.bool(forKey: hideDetailsKey) }
    static var systemAllows: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func update(track: Track?, isPlaying: Bool, position: Double, duration: Double, hasNext: Bool) {
        guard let track, Self.isEnabled, Self.systemAllows else {
            end()
            return
        }
        let state = makeState(track: track, isPlaying: isPlaying, position: position, duration: duration, hasNext: hasNext)
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            if let lastState, Self.same(lastState, state) { return }
            lastState = state
            Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
            return
        }
        // A new activity only when the user starts playback (ActivityKit also allows it only in the foreground).
        guard isPlaying, UIApplication.shared.applicationState != .background else { return }
        let attributes = PlayerActivityAttributes(playLabel: T("Відтворити"), pauseLabel: T("Пауза"),
                                                  nextLabel: T("Наступна"), previousLabel: T("Попередня"))
        activity = try? Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil),
                                         pushType: nil)
        lastState = activity == nil ? nil : state
    }

    /// The queue stopped, the setting was switched off, or there is nothing to show.
    func end() {
        lastState = nil
        let ending = Activity<PlayerActivityAttributes>.activities
        activity = nil
        for activity in ending {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func makeState(track: Track, isPlaying: Bool, position: Double, duration: Double,
                           hasNext: Bool) -> PlayerActivityAttributes.ContentState {
        let hidden = Self.hidesDetails
        var state = PlayerActivityAttributes.ContentState(
            title: hidden ? "Privacy Music" : track.displayTitle,
            subtitle: hidden ? (isPlaying ? T("Відтворення") : T("Пауза")) : track.displayArtist,
            artwork: hidden ? nil : thumbnail(for: track),
            isPlaying: isPlaying,
            elapsed: max(0, position),
            duration: max(0, duration),
            since: Date(),
            hasNext: hasNext)
        if (try? JSONEncoder().encode(state).count) ?? 0 > PlayerActivityAttributes.maxStateBytes {
            state.artwork = nil
        }
        return state
    }

    /// Same song, same play state and (within a second) the same position: nothing new to show.
    private static func same(_ a: PlayerActivityAttributes.ContentState, _ b: PlayerActivityAttributes.ContentState) -> Bool {
        a.title == b.title && a.subtitle == b.subtitle && a.artwork == b.artwork && a.isPlaying == b.isPlaying
            && a.hasNext == b.hasNext && abs(a.duration - b.duration) < 1
            && (a.isPlaying ? abs(a.startDate.timeIntervalSince(b.startDate)) < 1.5 : abs(a.elapsed - b.elapsed) < 1)
    }

    private func thumbnail(for track: Track) -> Data? {
        if let cached = thumbnail, cached.trackID == track.id, let data = cached.data { return data }
        var data: Data?
        if let url = track.coverURL, let cover = UIImage(contentsOfFile: url.path) {
            data = Self.thumbnailData(cover)
        }
        thumbnail = (track.id, data)
        return data
    }

    /// A square JPEG small enough for the 4 KB ActivityKit limit (base64 in the payload adds a third).
    nonisolated static func thumbnailData(_ image: UIImage) -> Data? {
        let attempts: [(side: CGFloat, quality: CGFloat)] = [(64, 0.6), (56, 0.5), (44, 0.4)]
        for (side, quality) in attempts {
            let size = CGSize(width: side, height: side)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                let scale = max(side / max(image.size.width, 1), side / max(image.size.height, 1))
                let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2,
                                      width: drawn.width, height: drawn.height))
            }
            if let data = scaled.jpegData(compressionQuality: quality), data.count <= 1800 { return data }
        }
        return nil
    }
}

/// App-side handler for the Live Activity buttons (the extension has a no-op copy).
enum PlaybackIntentHandler {
    @MainActor
    static func handle(_ command: PlaybackCommand) async {
        guard let player = PlayerController.shared else { return }
        switch command {
        case .toggle: player.togglePlayPause()
        case .next: player.next()
        case .previous: player.previous()
        }
    }
}
