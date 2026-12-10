import Foundation

/// RBJ peaking filters with the same bands and headroom as the Android and desktop apps.
final class EqualizerFilter {
    static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let flat = [Float](repeating: 0, count: frequencies.count)
    static let maxChannels = 8

    fileprivate struct Band {
        let b0, b1, b2, a1, a2: Double

        static let identity = Band(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)
    }

    /// Prepared on the control side once per gain or sample-rate change.
    struct Coefficients {
        fileprivate let bands: [Band]
        fileprivate let headroom: Double

        init?(gains: [Float]?, rate: Double) {
            guard let gains, gains.count == EqualizerFilter.frequencies.count, gains.allSatisfy(\.isFinite),
                  gains.contains(where: { abs($0) > 0.05 }), rate.isFinite, rate > 0 else { return nil }
            let normalized = gains.map { min(12, max(-12, Double($0))) }
            bands = zip(EqualizerFilter.frequencies, normalized).map { frequency, gain in
                let a = pow(10.0, gain / 40)
                let w0 = 2 * Double.pi * min(Double(frequency) / rate, 0.49)
                let alpha = sin(w0) / (2 * 1.1)
                let b1 = -2 * cos(w0)
                let a0 = 1 + alpha / a
                return Band(b0: (1 + alpha * a) / a0, b1: b1 / a0, b2: (1 - alpha * a) / a0,
                            a1: b1 / a0, a2: (1 - alpha / a) / a0)
            }
            headroom = pow(10.0, -max(0, normalized.max() ?? 0) / 20)
        }
    }

    // Only this tap owns these arrays. Copy coefficients without sharing their backing storage.
    private var bands = [Band](repeating: .identity, count: frequencies.count)
    private var delay = [Double](repeating: 0, count: frequencies.count * maxChannels * 2)
    private var headroom = 1.0
    private var enabled = false

    func configure(_ coefficients: Coefficients?) {
        guard let coefficients else {
            if enabled { reset() }
            enabled = false
            return
        }
        for index in bands.indices { bands[index] = coefficients.bands[index] }
        headroom = coefficients.headroom
        enabled = true
    }

    func reset() {
        for index in delay.indices { delay[index] = 0 }
    }

    func processInterleaved(_ samples: UnsafeMutableBufferPointer<Float>, frames: Int, channels: Int) {
        guard enabled, frames > 0, (1...Self.maxChannels).contains(channels) else { return }
        for frame in 0..<min(frames, samples.count / channels) {
            for channel in 0..<channels {
                let index = frame * channels + channel
                samples[index] = process(samples[index], channel: channel)
            }
        }
    }

    func processPlanar(_ samples: UnsafeMutableBufferPointer<Float>, frames: Int, channel: Int) {
        guard enabled, frames > 0, (0..<Self.maxChannels).contains(channel) else { return }
        for index in 0..<min(frames, samples.count) {
            samples[index] = process(samples[index], channel: channel)
        }
    }

    @inline(__always) private func process(_ input: Float, channel: Int) -> Float {
        var sample = Double(input) * headroom
        for index in bands.indices {
            let band = bands[index]
            let state = (channel * bands.count + index) * 2
            let output = band.b0 * sample + delay[state]
            delay[state] = band.b1 * sample - band.a1 * output + delay[state + 1]
            delay[state + 1] = band.b2 * sample - band.a2 * output
            sample = output
        }
        return Float(sample)
    }
}
