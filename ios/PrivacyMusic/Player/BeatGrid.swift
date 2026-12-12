import Foundation

/// A frame is 10 ms of RMS energy. Require a repeating onset, not just loud audio.
enum BeatGrid {
    private static func onsets(_ energy: [Double]) -> [Double] {
        var result = energy
        for i in energy.indices.dropFirst() { result[i] = max(0, energy[i] - energy[i - 1]) }
        return result
    }

    static func period(_ energy: [Double]) -> Int? {
        guard energy.count >= 500 else { return nil }
        let pulse = onsets(energy)
        let power = pulse.reduce(0) { $0 + $1 * $1 }
        guard power > 0.0001 else { return nil }
        var score = 0.32
        var best: Int?
        for lag in 32...90 {
            var dot = 0.0
            for i in lag..<pulse.count { dot += pulse[i] * pulse[i - lag] }
            if dot / power > score { score = dot / power; best = lag }
        }
        return best
    }

    static func overlap(tail: [Double], head: [Double], maximum: Double) -> Double? {
        guard maximum.isFinite, maximum >= 0.5, let a = period(tail), let b = period(head),
              abs(a - b) <= 1, let peak = tail.max(), peak > 0.012 else { return nil }
        // Only overlap a quiet decaying tail. Never duck a foreground hook to force a match.
        let quiet = tail.reversed().prefix { $0 < min(0.02, peak * 0.08) }.count
        let limit = min(quiet, Int(min(5, maximum) * 100))
        guard limit >= max(a, 50) else { return nil }
        func phase(_ samples: [Double], _ period: Int) -> Int {
            let impulses = onsets(samples)
            var weights = [Double](repeating: 0, count: period)
            for i in impulses.indices { weights[i % period] += impulses[i] }
            return weights.indices.max { weights[$0] < weights[$1] } ?? 0
        }
        let offset = (tail.count - phase(tail, a) + phase(head, b)) % a
        let frames = limit - (limit - offset) % a
        return frames >= 50 ? Double(frames) / 100 : nil
    }
}
