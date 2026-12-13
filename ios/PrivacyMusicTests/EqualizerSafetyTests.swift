import AVFoundation
import XCTest
@testable import PrivacyMusic

final class EqualizerSafetyTests: XCTestCase {
    func testStereoRejectsTruncationAndUnpreparedBuffers() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8))
        buffer.frameLength = 8
        let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let samples = try XCTUnwrap(list[0].mData).assumingMemoryBound(to: Float.self)
        for i in 0..<16 { samples[i] = i == 0 ? 0.5 : 0 }
        let dsp = EqualizerAudioTap()
        dsp.set([6] + Array(repeating: 0, count: 9))
        dsp.prepare(format.streamDescription.pointee)
        let size = list[0].mDataByteSize
        list[0].mDataByteSize = size - 1
        dsp.process(list, frames: 8)
        XCTAssertEqual(samples[0], 0.5)
        list[0].mDataByteSize = size
        dsp.process(list, frames: Int.max)
        XCTAssertEqual(samples[0], 0.5)
        dsp.process(list, frames: 8)
        XCTAssertNotEqual(samples[0], 0.5)
        XCTAssertEqual(samples[1], 0)
        dsp.unprepare()
        let before = samples[0]
        dsp.process(list, frames: 8)
        XCTAssertEqual(samples[0], before)
    }

    func testPlanarAllOrNothingAndIndependentFilterHistory() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32))
        buffer.frameLength = 32
        let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for channel in 0..<2 {
            for frame in 0..<32 { channels[channel][frame] = 0 }
        }
        channels[0][0] = 0.25
        let first = EqualizerAudioTap(), second = EqualizerAudioTap()
        for dsp in [first, second] {
            dsp.prepare(format.streamDescription.pointee)
            dsp.set(Array(repeating: 2, count: 10))
        }
        let saved = list[1].mData
        list[1].mData = nil
        first.process(list, frames: 32)
        list[1].mData = saved
        XCTAssertEqual(channels[0][0], 0.25)
        first.process(list, frames: 32)
        XCTAssertNotEqual(channels[0][0], 0.25)
        for frame in 0..<32 {
            XCTAssertTrue(channels[0][frame].isFinite)
            XCTAssertEqual(channels[1][frame], 0)
            channels[0][frame] = 0
        }
        second.process(list, frames: 32)
        XCTAssertEqual(channels[0][0], 0)
        first.prepare(format.streamDescription.pointee)
        first.process(list, frames: 32)
        XCTAssertEqual(channels[0][0], 0)
    }

    @MainActor
    func testRealTapAttachesToBundledAsset() async throws {
        let url = try XCTUnwrap(Track.testTone.fileURL)
        let item = AVPlayerItem(url: url)
        await Equalizer.attach(to: item, processor: EqualizerAudioTap())
        XCTAssertNotNil(item.audioMix?.inputParameters.first?.audioTapProcessor)
        item.audioMix = nil
    }

    func testUnsupportedIntegerFormatLeavesDataUntouched() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8))
        buffer.frameLength = 8
        let samples = try XCTUnwrap(buffer.int16ChannelData)[0]
        samples[0] = 1024
        let dsp = EqualizerAudioTap()
        dsp.set(Array(repeating: 3, count: 10))
        dsp.prepare(format.streamDescription.pointee)
        dsp.process(UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList), frames: 4)
        XCTAssertEqual(samples[0], 1024)
    }
}
