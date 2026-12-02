import ActivityKit
import Foundation

/// The Live Activity for the playing song (Dynamic Island and lock screen). Compiled into both the app and the
/// widget extension. No App Group: everything the extension shows travels inside the activity itself, including
/// a tiny cover thumbnail, and every text is already translated by the app.
struct PlayerActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var subtitle: String
        /// Small JPEG (≈64 px), or nil when there is no cover or the privacy mode hides it.
        var artwork: Data?
        var isPlaying: Bool
        /// Playback position at `since`. While playing, the widget extrapolates from it with timer views, so the
        /// app does not have to push an update every second.
        var elapsed: Double
        var duration: Double
        var since: Date
        var hasNext: Bool

        var startDate: Date { since.addingTimeInterval(-elapsed) }
        var endDate: Date { startDate.addingTimeInterval(max(duration, 1)) }
        var fraction: Double { duration > 0 ? min(max(elapsed / duration, 0), 1) : 0 }
    }

    /// Accessibility labels for the buttons, translated by the app when the activity starts.
    var playLabel: String
    var pauseLabel: String
    var nextLabel: String
    var previousLabel: String

    /// Tapping the activity opens the player (handled by RootView.onOpenURL).
    static let openURL = URL(string: "privacymusic://player")!
    /// ActivityKit refuses content larger than 4 KB; the app drops the artwork when the state gets near it.
    static let maxStateBytes = 3500
}

/// What a Live Activity button asks the player to do.
enum PlaybackCommand: String {
    case toggle, next, previous
}
