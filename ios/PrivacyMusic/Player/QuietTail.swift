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

extension QuietTail {
    static func envelope(_ url: URL, tail: Bool) -> [Double]? {
        guard url.isFileURL, let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        guard (8000...96000).contains(format.sampleRate), !format.isInterleaved,
              (1...2).contains(format.channelCount) else { return nil }
        let step = Int(format.sampleRate / 100)
        let frames = step * 800
        guard file.length > Int64(frames * 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        if tail { file.framePosition = file.length - Int64(frames) }
        do { try file.read(into: buffer) } catch { return nil }
        guard Int(buffer.frameLength) == frames, let data = buffer.floatChannelData else { return nil }
        var values = [Double]()
        for i in 0..<800 {
            guard !Task.isCancelled else { return nil }
            var sum = 0.0
            for j in (i * step)..<((i + 1) * step) {
                let sample = max(abs(data[0][j]), abs(data[Int(format.channelCount)-1][j]))
                sum += Double(sample * sample)
            }
            values.append(sqrt(sum / Double(step)))
        }
        return values
    }
}
