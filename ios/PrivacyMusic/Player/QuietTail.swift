import AVFoundation

/// Only local media can be sampled without fetching extra audio. Keep natural fades,
/// albums and silent interludes intact. Do not infer a cut from duration in the catalogue.
enum QuietTail {
    static func end(of url: URL, duration: Double) -> Double? {
        guard url.isFileURL, duration.isFinite, duration > 5,
              let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard (8000...192000).contains(rate), (1...2).contains(format.channelCount),
              !format.isInterleaved, abs(Double(file.length) / rate - duration) < 0.2 else { return nil }
        let frames = AVAudioFrameCount(min(file.length, Int64(rate * 12)))
        guard let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        let start = file.length - Int64(frames)
        file.framePosition = start
        do { try file.read(into: samples, frameCount: frames) } catch { return nil }
        guard samples.frameLength == frames, let data = samples.floatChannelData else { return nil }
        for i in (0..<Int(frames)).reversed() {
            if i % 4096 == 0 && Task.isCancelled { return nil }
            for channel in 0..<Int(format.channelCount) {
                let sample = data[channel][i]
                guard sample.isFinite else { return nil }
                if abs(sample) > 0.0001 {
                    let last = Double(start + Int64(i + 1)) / rate
                    return cut(duration: duration, lastSound: last)
                }
            }
        }
        return nil
    }

    static func cut(duration: Double, lastSound: Double) -> Double? {
        guard lastSound >= 2, duration - lastSound >= 1.5 else { return nil }
        return lastSound + 0.4
    }
}
