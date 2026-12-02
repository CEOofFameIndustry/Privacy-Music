import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

/// The widget extension holds only the Live Activity: Dynamic Island (compact, minimal, expanded) and the
/// lock-screen banner. It reads nothing from disk and makes no network requests; everything comes in the activity.
@main
struct PrivacyMusicWidgets: WidgetBundle {
    var body: some Widget {
        PlayerLiveActivity()
    }
}

struct PlayerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlayerActivityAttributes.self) { context in
            LockScreenBanner(attributes: context.attributes, state: context.state)
                .padding(14)
                .widgetURL(PlayerActivityAttributes.openURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivityCover(data: context.state.artwork, size: 52, radius: 10)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    SongTitles(state: context.state)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ProgressRing(state: context.state)
                        .frame(width: 26, height: 26)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        ProgressLine(state: context.state)
                        Controls(attributes: context.attributes, state: context.state, size: 22)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                ActivityCover(data: context.state.artwork, size: 22, radius: 5)
            } compactTrailing: {
                ProgressRing(state: context.state)
                    .frame(width: 18, height: 18)
            } minimal: {
                ActivityCover(data: context.state.artwork, size: 22, radius: 11)
            }
            .widgetURL(PlayerActivityAttributes.openURL)
            .keylineTint(.accentColor)
        }
    }
}

private struct LockScreenBanner: View {
    let attributes: PlayerActivityAttributes
    let state: PlayerActivityAttributes.ContentState

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ActivityCover(data: state.artwork, size: 52, radius: 10)
                SongTitles(state: state)
                Spacer(minLength: 0)
            }
            ProgressLine(state: state)
            Controls(attributes: attributes, state: state, size: 24)
        }
    }
}

private struct SongTitles: View {
    let state: PlayerActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.title).font(.headline).lineLimit(1)
            Text(state.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// The cover thumbnail sent by the app, or a note symbol.
private struct ActivityCover: View {
    let data: Data?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.gray.opacity(0.35)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// While playing, the timer-driven views move by themselves between the app's updates.
private struct ProgressRing: View {
    let state: PlayerActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.isPlaying && state.duration > 0 {
                ProgressView(timerInterval: state.startDate...state.endDate, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            } else {
                ProgressView(value: state.fraction) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            }
        }
        .progressViewStyle(.circular)
        .tint(.accentColor)
    }
}

private struct ProgressLine: View {
    let state: PlayerActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            if state.isPlaying && state.duration > 0 {
                Text(timerInterval: state.startDate...state.endDate, countsDown: false)
                    .monospacedDigit()
                    .frame(width: 44, alignment: .leading)
                ProgressView(timerInterval: state.startDate...state.endDate, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            } else {
                Text(clock(state.elapsed))
                    .monospacedDigit()
                    .frame(width: 44, alignment: .leading)
                ProgressView(value: state.fraction)
            }
            Text(clock(state.duration))
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .tint(.accentColor)
    }

    private func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Previous, play/pause and next. The intents run in the app, on the same player as its own buttons.
private struct Controls: View {
    let attributes: PlayerActivityAttributes
    let state: PlayerActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        HStack {
            Spacer()
            Button(intent: PreviousTrackIntent()) {
                Image(systemName: "backward.fill").font(.system(size: size))
            }
            .accessibilityLabel(attributes.previousLabel)
            Spacer()
            Button(intent: TogglePlaybackIntent()) {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill").font(.system(size: size + 6))
            }
            .accessibilityLabel(state.isPlaying ? attributes.pauseLabel : attributes.playLabel)
            Spacer()
            Button(intent: NextTrackIntent()) {
                Image(systemName: "forward.fill").font(.system(size: size))
            }
            .disabled(!state.hasNext)
            .accessibilityLabel(attributes.nextLabel)
            Spacer()
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }
}
