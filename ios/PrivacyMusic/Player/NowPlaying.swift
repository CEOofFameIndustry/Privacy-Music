import Foundation
import MediaPlayer
import UIKit

/// Lock screen, Control Center, AirPods and CarPlay: MPNowPlayingInfoCenter for what is playing and
/// MPRemoteCommandCenter for the buttons. The system moves the elapsed time on by itself from the elapsed time and
/// rate we give it, so this is updated only on track changes, play/pause and seeks.
@MainActor
final class NowPlaying {
    private var artwork: (trackID: String, image: MPMediaItemArtwork?)?

    func update(track: Track?, isPlaying: Bool, position: Double, duration: Double, index: Int, count: Int, hasNext: Bool) {
        let center = MPNowPlayingInfoCenter.default()
        guard let track else {
            center.nowPlayingInfo = nil
            return
        }
        let hidden = UIDevice.current.userInterfaceIdiom == .phone && (LiveActivity.hidesDetails || PhonePolicy.offline)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: hidden ? "Privacy Music" : track.displayTitle,
            MPMediaItemPropertyArtist: hidden ? "" : track.displayArtist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: count,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if !hidden, let album = track.album, !album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album }
        if !hidden, let image = artwork(for: track) { info[MPMediaItemPropertyArtwork] = image }
        center.nowPlayingInfo = info

        let commands = MPRemoteCommandCenter.shared()
        commands.nextTrackCommand.isEnabled = hasNext
        commands.previousTrackCommand.isEnabled = true
    }

    private func artwork(for track: Track) -> MPMediaItemArtwork? {
        if let cached = artwork, cached.trackID == track.id, let image = cached.image { return image }
        var image: MPMediaItemArtwork?
        if let url = track.coverURL, let cover = UIImage(contentsOfFile: url.path) {
            image = Self.makeArtwork(cover)
        }
        artwork = (track.id, image)
        return image
    }

    /// Nonisolated on purpose: MediaPlayer calls the request handler on its own queue.
    private nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    /// Connects the system buttons to the player. Handlers hop to the main actor; MediaPlayer may call them on
    /// any queue.
    nonisolated static func registerCommands(for player: PlayerController) {
        let commands = MPRemoteCommandCenter.shared()
        let target = WeakPlayer(player)
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlayerController) -> Void) {
            command.isEnabled = true
            command.addTarget { _ in
                Task { @MainActor in
                    if let player = target.player { action(player) }
                }
                return .success
            }
        }
        on(commands.playCommand) { $0.resume() }
        on(commands.pauseCommand) { $0.pause() }
        on(commands.togglePlayPauseCommand) { $0.togglePlayPause() }
        on(commands.nextTrackCommand) { $0.next() }
        on(commands.previousTrackCommand) { $0.previous() }
        commands.changePlaybackPositionCommand.isEnabled = true
        commands.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = event.positionTime
            Task { @MainActor in target.player?.seek(to: seconds) }
            return .success
        }
        // Not offered: skip ±15 s, seeking by holding, rating, like/dislike, playback speed.
        for command in [commands.skipForwardCommand, commands.skipBackwardCommand, commands.seekForwardCommand,
                        commands.seekBackwardCommand, commands.changePlaybackRateCommand, commands.ratingCommand,
                        commands.likeCommand, commands.dislikeCommand, commands.bookmarkCommand] {
            command.isEnabled = false
        }
    }
}

/// Lets the command handlers reach the player without keeping it alive.
private final class WeakPlayer: @unchecked Sendable {
    weak var player: PlayerController?
    init(_ player: PlayerController) { self.player = player }
}
