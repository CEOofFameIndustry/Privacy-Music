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
        let dsp = EqDSP()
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

    func testUnsupportedIntegerFormatLeavesDataUntouched() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8))
        buffer.frameLength = 8
        let samples = try XCTUnwrap(buffer.int16ChannelData)[0]
        samples[0] = 1024
        let dsp = EqDSP()
        dsp.set(Array(repeating: 3, count: 10))
        dsp.prepare(format.streamDescription.pointee)
        dsp.process(UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList), frames: 4)
        XCTAssertEqual(samples[0], 1024)
    }
}
