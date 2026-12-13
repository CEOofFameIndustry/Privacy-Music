import XCTest
import UIKit
import AVFoundation
@testable import PrivacyMusic

final class ArtworkEnergyTests: XCTestCase {
    func testSquareArtworkControlCenterAndThumbnail() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1920, height: 1080), format: format).image {
            UIColor.black.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
            UIColor.red.setFill()
            $0.fill(CGRect(x: 420, y: 0, width: 1080, height: 1080))
        }
        let pixels = try XCTUnwrap(image.cgImage)
        let crop = try XCTUnwrap(CoverMemory.square(pixels))
        XCTAssertEqual(crop.width, 1080)
        XCTAssertEqual(crop.height, 1080)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try XCTUnwrap(image.pngData()).write(to: file)
        let key = "art:" + file.path
        async let panel = CoverMemory.picture(key, local: file, side: 1080)
        async let controls = CoverMemory.picture(key, local: file, side: 1080)
        let (a, b) = await (panel, controls)
        let fullSize = try XCTUnwrap(a)
        XCTAssertTrue(fullSize === b)
        XCTAssertEqual(fullSize.size, CGSize(width: 1080, height: 1080))
        let thumbnail = try XCTUnwrap(CoverMemory.decode(file, side: 120))
        XCTAssertEqual(thumbnail.size.width, thumbnail.size.height)
        XCTAssertLessThanOrEqual(thumbnail.size.width, 120)
        XCTAssertGreaterThan(thumbnail.size.width, 100)
    }

    func testLetterboxRequiresVisibleContentAndTwoBlackBars() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        for bars in [true, false] {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 360), format: format).image {
                UIColor.black.setFill()
                $0.fill(CGRect(x: 0, y: 0, width: 480, height: 360))
                UIColor.white.setFill()
                $0.fill(CGRect(x: 0, y: 45, width: 480, height: bars ? 270 : 315))
            }
            let crop = try XCTUnwrap(CoverMemory.square(try XCTUnwrap(image.cgImage)))
            XCTAssertEqual(crop.width, bars ? 270 : 360)
            XCTAssertEqual(crop.width, crop.height)
        }
    }

    @MainActor
    func testFlatEQSkipsAudioProcessor() throws {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "eq")
        defer { defaults.set(original, forKey: "eq") }
        let item = AVPlayerItem(url: try XCTUnwrap(Track.testTone.fileURL))
        for enabled in [false, true] {
            var flat = Equalizer.State()
            flat.on = enabled
            defaults.set(try JSONEncoder().encode(flat), forKey: "eq")
            let equalizer = Equalizer()
            item.audioMix = AVMutableAudioMix()
            equalizer.bind(item)
            XCTAssertNil(item.audioMix)
        }
    }

    func testHeatShedsWorkBeforeSeriousPressure() {
        XCTAssertFalse(PhonePolicy.limited(state: .nominal, forced: false, low: false))
        for state in [ProcessInfo.ThermalState.fair, .serious, .critical] {
            XCTAssertTrue(PhonePolicy.limited(state: state, forced: false, low: false))
        }
        XCTAssertTrue(PhonePolicy.limited(state: .nominal, forced: true, low: false))
        XCTAssertTrue(PhonePolicy.limited(state: .nominal, forced: false, low: true))
    }
}
