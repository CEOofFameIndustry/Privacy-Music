import SwiftUI
import XCTest
@testable import PrivacyMusic

final class PhoneLayoutTests: XCTestCase {
    @MainActor
    func testPhoneScreens() async throws {
        let library = LibraryStore()
        let player = try XCTUnwrap(PlayerController.shared)
        let defaults = UserDefaults.standard
        let keys = ["phone.theme", "phone.dense", "phone.tasteComplete"]
        let original = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) } }
        defaults.set(true, forKey: "phone.tasteComplete")
        let song = Song(id: "dQw4w9WgXcQ", title: "Never Gonna Give You Up",
                        artists: [NameRef(name: "Rick Astley", id: nil)], duration: 213,
                        thumbnail: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")
        if let url = song.thumbnail { _ = await ImageCache.shared.load(url) }
        player.play([song.track], startAt: 0)
        player.pause()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let music = MusicLibrary(directory: directory)
        music.setLiked(song, true)
        _ = music.createPlaylist("Weekend", songs: [song])
        for _ in 0..<7 {
            let token = try XCTUnwrap(music.startPlay(song))
            music.updatePlay(token, ms: 200000, final: false)
        }
        for (label, screen, width, height) in [
            ("Home", AnyView(RootView()), 393, 852),
            ("Player", AnyView(NowPlayingView()), 393, 790),
            ("Compact", AnyView(NowPlayingView()), 375, 610),
            ("Library", AnyView(NavigationStack { LibraryView().phoneSurface() }), 393, 852),
            ("Dense", AnyView(NavigationStack { LibraryView().phoneSurface() }), 375, 740),
            ("Stats", AnyView(NavigationStack { StatsView() }), 393, 852),
            ("Taste", AnyView(PhoneTastePicker()), 393, 852),
            ("Appearance", AnyView(NavigationStack { PhoneSettings() }), 393, 852),
            ("Backup", AnyView(NavigationStack { PhoneBackupView() }), 393, 852),
            ("Profiles", AnyView(NavigationStack { ProfilesView() }), 393, 852),
            ("Sound", AnyView(NavigationStack { PlaybackOptions() }), 393, 852),
            ("Privacy", AnyView(NavigationStack { PrivacyOptions() }), 393, 852),
            ("Cache", AnyView(NavigationStack { CacheOptions() }), 393, 852),
            ("LargeType", AnyView(RootView().dynamicTypeSize(.accessibility2)), 375, 740),
            ("LargePlayer", AnyView(NowPlayingView().dynamicTypeSize(.accessibility2)), 375, 690),
            ("Settings", AnyView(NavigationStack { SettingsView() }), 393, 852)
        ] {
            let dark = !["Compact", "Settings"].contains(label)
            defaults.set(dark ? 2 : 1, forKey: "phone.theme")
            defaults.set(label == "Dense" || label == "Compact", forKey: "phone.dense")
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            let root = UIHostingController(rootView: screen.environmentObject(player)
                .environmentObject(library).environmentObject(music).environmentObject(Downloads.shared)
                .environmentObject(Link.shared).tint(.pink))
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.rootViewController = root
            window.isHidden = false
            defer { window.isHidden = true }
            try await Task.sleep(nanoseconds: ["Home", "Taste"].contains(label) ? 3_000_000_000 : 550_000_000)
            root.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: root.view.bounds).image { _ in
                root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
            }
            XCTAssertGreaterThan(image.pngData()?.count ?? 0, 10000)
            let attachment = XCTAttachment(image: image)
            attachment.name = "iPhone-" + label
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
