import AppIntents

// Buttons in the Live Activity. A LiveActivityIntent that is compiled into the app as well as the extension runs in
// the app's process, so `PlaybackIntentHandler` (one version in the app, a no-op stub in the extension) drives the
// same PlayerController as the app's own buttons. Not shown in Shortcuts or Siri.

struct TogglePlaybackIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Play or pause"
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        await PlaybackIntentHandler.handle(.toggle)
        return .result()
    }
}

struct NextTrackIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Next track"
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        await PlaybackIntentHandler.handle(.next)
        return .result()
    }
}

struct PreviousTrackIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Previous track"
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        await PlaybackIntentHandler.handle(.previous)
        return .result()
    }
}
