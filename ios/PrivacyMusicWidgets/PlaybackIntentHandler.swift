/// The extension's copy of the handler does nothing: LiveActivityIntents that the app also contains are performed
/// in the app's process (see ios/PrivacyMusic/Player/LiveActivity.swift), never here.
enum PlaybackIntentHandler {
    @MainActor
    static func handle(_ command: PlaybackCommand) async {}
}
