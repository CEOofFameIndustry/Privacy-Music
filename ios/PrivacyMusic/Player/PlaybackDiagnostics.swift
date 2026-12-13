import Foundation
import Combine
import os

struct ResolverStages: Sendable {
    let setup: Double
    let catalog: Double
    let processing: Double
    let wait: Double
}

struct StartupSample {
    enum Source: String, CaseIterable {
        case device = "На пристрої", online = "Онлайн", joined = "Під час підготовки"
        case cache = "Збережена адреса", prepared = "Готовий буфер"
    }
    let source: Source
    let stages: ResolverStages?
    let attach: Double
    let ready: Double
    let playing: Double
    let progress: Double

    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty, (0...1).contains(p) else { return nil }
        let index = max(0, Int((Double(values.count) * p).rounded(.up)) - 1)
        return values.sorted()[index]
    }
}

/// In-memory, opt-in counters. No track names, account details, URLs or timestamps are saved.
@MainActor
final class PlaybackDiagnostics: ObservableObject {
    static let shared = PlaybackDiagnostics()
    private let log = OSLog(subsystem: "PrivacyMusic", category: "Playback")
    @Published private(set) var samples: [StartupSample] = []
    @Published var enabled = false { didSet { if !enabled { reset() } } }
    private var start: Double?
    private var readyAt: Double?
    private var playingAt: Double?
    private var attached: Double?
    private var source: StartupSample.Source = .device
    private var stages: ResolverStages?

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func begin() {
        cancel()
        guard enabled, !PhonePolicy.offline else { return }
        start = now
        source = .device
        readyAt = nil
        playingAt = nil
        attached = nil
        stages = nil
        os_signpost(.begin, log: log, name: "Playback startup")
    }

    func resolved(_ result: StreamResolver.Resolved) {
        guard start != nil else { return }
        source = result.joined ? .joined : result.stages == nil ? .cache : .online
        if !result.joined { stages = result.stages }
        os_signpost(.event, log: log, name: "Source available")
    }

    func attaching(prepared: Bool) {
        guard let start else { return }
        if prepared { source = .prepared }
        attached = now - start
        os_signpost(.event, log: log, name: "Attach")
    }

    func event(_ name: StaticString) {
        guard start != nil else { return }
        os_signpost(.event, log: log, name: name)
    }

    func ready() {
        guard let start, readyAt == nil else { return }
        readyAt = now - start
        os_signpost(.event, log: log, name: "Ready to play")
    }

    func playing() {
        guard let start, attached != nil, playingAt == nil else { return }
        playingAt = now - start
        os_signpost(.event, log: log, name: "Playing")
    }

    func progress() {
        guard let start, let attached, let readyAt else { return }
        playing()
        guard let playingAt else { return }
        let sample = StartupSample(source: source, stages: stages, attach: attached, ready: readyAt,
                                   playing: playingAt, progress: now - start)
        os_signpost(.end, log: log, name: "Playback startup", "First media progress")
        self.start = nil
        if samples.count >= 64 { samples.removeFirst() }
        samples.append(sample)
    }

    func cancel() {
        guard start != nil else { return }
        start = nil
        os_signpost(.end, log: log, name: "Playback startup", "Cancelled")
    }

    func reset() {
        cancel()
        samples.removeAll()
    }
}
