import UIKit
import XCTest
@testable import PrivacyMusic

/// The Live Activity payload must stay under ActivityKit's 4 KB limit, cover thumbnail included.
final class LiveActivityTests: XCTestCase {
    private func busyCover() -> UIImage {
        // 16×16 blocks of different colours on a 600 px square: harder for JPEG than a real album cover.
        UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { ctx in
            for x in 0..<16 {
                for y in 0..<16 {
                    UIColor(hue: CGFloat((x * 7 + y * 13) % 16) / 16, saturation: 0.8,
                            brightness: CGFloat(4 + (x + y) % 6) / 10, alpha: 1).setFill()
                    ctx.fill(CGRect(x: x * 38, y: y * 38, width: 38, height: 38))
                }
            }
        }
    }

    func testStateWithCoverFitsActivityKitLimit() throws {
        let thumbnail = try XCTUnwrap(LiveActivity.thumbnailData(busyCover()))
        XCTAssertLessThanOrEqual(thumbnail.count, 1800)
        let state = PlayerActivityAttributes.ContentState(
            title: String(repeating: "Дуже довга назва пісні ", count: 8),
            subtitle: String(repeating: "Виконавець ", count: 8),
            artwork: thumbnail, isPlaying: true, elapsed: 30, duration: 200, since: Date(), hasNext: true)
        XCTAssertLessThan(try JSONEncoder().encode(state).count, PlayerActivityAttributes.maxStateBytes)
    }

    func testTimerRangeFollowsPosition() {
        let since = Date(timeIntervalSince1970: 1_000_000)
        let state = PlayerActivityAttributes.ContentState(
            title: "a", subtitle: "b", artwork: nil, isPlaying: true, elapsed: 30, duration: 200, since: since, hasNext: false)
        XCTAssertEqual(state.startDate, since.addingTimeInterval(-30))
        XCTAssertEqual(state.endDate, since.addingTimeInterval(170))
        XCTAssertEqual(state.fraction, 0.15, accuracy: 0.0001)
    }
}
