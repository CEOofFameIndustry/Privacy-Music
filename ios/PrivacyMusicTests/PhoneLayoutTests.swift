import SwiftUI
import XCTest
@testable import PrivacyMusic

final class PhoneLayoutTests: XCTestCase {
    @MainActor
    func testPhoneScreens() async throws {
        let library = LibraryStore()
        let player = try XCTUnwrap(PlayerController.shared)
        player.play([.testTone, .testTone], startAt: 0)
        player.pause()
        let music = MusicLibrary.shared
        let home = NavigationStack {
            HomeView(openSearch: {}, openLibrary: {})
        }.safeAreaInset(edge: .bottom) { MiniPlayer(open: {}) }
        for (label, screen, width, height) in [
            ("Home", AnyView(home), 393, 852),
            ("Player", AnyView(NowPlayingView()), 393, 790),
            ("Compact", AnyView(NowPlayingView()), 375, 610),
            ("Library", AnyView(NavigationStack { LibraryView() }), 393, 852),
            ("Settings", AnyView(NavigationStack { SettingsView() }), 393, 852)
        ] {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            let root = UIHostingController(rootView: screen.environmentObject(player)
                .environmentObject(library).environmentObject(music).environmentObject(Downloads.shared))
            window.overrideUserInterfaceStyle = label == "Compact" || label == "Library" ? .dark : .light
            window.rootViewController = root
            window.isHidden = false
            defer { window.isHidden = true }
            try await Task.sleep(nanoseconds: label == "Home" ? 3_000_000_000 : 550_000_000)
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
