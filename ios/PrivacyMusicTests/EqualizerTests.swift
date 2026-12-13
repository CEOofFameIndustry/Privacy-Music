import Foundation
import XCTest
@testable import PrivacyMusic

final class EqualizerTests: XCTestCase {
    private let rate = 44_100.0

    func testFlatEqualizerLeavesSamplesUnchanged() {
        let original = sine(1_000)
        var output = original
        let filter = EqualizerFilter()
        filter.configure(.init(gains: EqualizerFilter.flat, rate: rate))
        output.withUnsafeMutableBufferPointer {
            filter.processInterleaved($0, frames: $0.count, channels: 1)
        }
        XCTAssertEqual(output, original)
    }

    func testBoostHasHeadroomAndCutAttenuatesTheSelectedFrequency() {
        XCTAssertEqual(response(frequency: 1_000, gain: 6), 1, accuracy: 0.01)
        XCTAssertEqual(response(frequency: 32, gain: 6), pow(10.0, -6.0 / 20), accuracy: 0.01)
        XCTAssertEqual(response(frequency: 1_000, gain: -6), pow(10.0, -6.0 / 20), accuracy: 0.01)
    }

    func testInterleavedAndPlanarMatchAcrossUnevenBlocks() {
        let left = sine(1_000)
        let right = [Float](repeating: 0, count: left.count)
        var stereo = zip(left, right).flatMap { [$0.0, $0.1] }
        var planar = left
        let settings = EqualizerFilter.Coefficients(gains: bandGain(6), rate: rate)
        let interleavedFilter = EqualizerFilter()
        let planarFilter = EqualizerFilter()
        interleavedFilter.configure(settings)
        planarFilter.configure(settings)

        stereo.withUnsafeMutableBufferPointer { samples in
            let first = 503
            interleavedFilter.processInterleaved(
                .init(rebasing: samples[..<(first * 2)]), frames: first, channels: 2)
            interleavedFilter.processInterleaved(
                .init(rebasing: samples[(first * 2)...]), frames: left.count - first, channels: 2)
        }
        planar.withUnsafeMutableBufferPointer {
            planarFilter.processPlanar($0, frames: $0.count, channel: 0)
        }

        for index in planar.indices {
            XCTAssertEqual(stereo[index * 2], planar[index])
            XCTAssertEqual(stereo[index * 2 + 1], 0)
        }
    }

    func testShortBufferDoesNotReadBeyondItsCompleteFrames() {
        let filter = EqualizerFilter()
        filter.configure(.init(gains: bandGain(6), rate: rate))
        var samples: [Float] = [0.1, 0.2, 0.3]
        samples.withUnsafeMutableBufferPointer {
            filter.processInterleaved($0, frames: 100, channels: 2)
        }
        XCTAssertNotEqual(samples[0], 0.1)
        XCTAssertNotEqual(samples[1], 0.2)
        XCTAssertEqual(samples[2], 0.3)
    }

    private func response(frequency: Double, gain: Float) -> Double {
        let input = sine(frequency)
        var output = input
        let filter = EqualizerFilter()
        filter.configure(.init(gains: bandGain(gain), rate: rate))
        output.withUnsafeMutableBufferPointer {
            filter.processPlanar($0, frames: $0.count, channel: 0)
        }
        return rms(output) / rms(input)
    }

    private func bandGain(_ gain: Float) -> [Float] {
        var gains = EqualizerFilter.flat
        gains[5] = gain
        return gains
    }

    private func sine(_ frequency: Double) -> [Float] {
        (0..<Int(rate)).map { (index: Int) -> Float in
            let phase: Double = 2 * Double.pi * frequency * Double(index) / rate
            return 0.1 * Float(sin(phase))
        }
    }

    private func rms(_ samples: [Float]) -> Double {
        let steady = samples.dropFirst(4_096)
        return sqrt(steady.reduce(0) { $0 + Double($1) * Double($1) } / Double(steady.count))
    }
}
