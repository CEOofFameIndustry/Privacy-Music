import AVFoundation
import XCTest
@testable import PrivacyMusic

/// A resolver whose answers the test releases one at a time, so races are reproduced in a fixed order.
actor ControlledResolver {
    private var closed = false
    private var waiting: [(id: String, continuation: CheckedContinuation<URL, Error>)] = []
    private(set) var calls: [String] = []

    func resolve(_ id: String) async throws -> URL {
        guard !closed else { throw CancellationError() }
        calls.append(id)
        return try await withCheckedThrowingContinuation { waiting.append((id, $0)) }
    }

    func pending(_ id: String) -> Int { waiting.filter { $0.id == id }.count }

    /// Waits until `count` requests for `id` are waiting (the controller starts them in its own task).
    func waitForRequests(_ id: String, count: Int = 1) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while pending(id) < count {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Answers the oldest waiting request for `id`.
    func complete(_ id: String, with result: Result<URL, Error>) {
        guard let i = waiting.firstIndex(where: { $0.id == id }) else { return XCTFail("no request for \(id)") }
        waiting.remove(at: i).continuation.resume(with: result)
    }

    /// Releases whatever is left so no continuation leaks past a test.
    func failAll() {
        closed = true
        for entry in waiting { entry.continuation.resume(throwing: CancellationError()) }
        waiting = []
    }
}

/// Records prefetch requests (called synchronously by the controller).
final class PrefetchLog: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: [String] = []
    func add(_ id: String) { lock.lock(); ids.append(id); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return ids }
}

@MainActor
final class PlayerControllerTests: XCTestCase {
    private let toneDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let resolver = ControlledResolver()
    private let prefetches = PrefetchLog()

    // MARK: helpers

    private func makePlayer(stateFile: URL? = nil, downloaded: [String: URL] = [:]) -> PlayerController {
        let resolver = resolver, prefetches = prefetches
        let deps = PlayerController.Dependencies(
            resolve: { try await resolver.resolve($0) },
            prefetch: { prefetches.add($0) },
            downloadedFile: { downloaded[$0] },
            stateFile: stateFile,
            systemIntegration: false)
        let player = PlayerController(library: LibraryStore(loadFromDisk: false), dependencies: deps)
        let dir = toneDirectory
        addTeardownBlock {
            await player.shutdown()
            await resolver.failAll()
            try? FileManager.default.removeItem(at: dir)
        }
        return player
    }

    private func song(_ id: String) -> Track {
        Track(id: "yt:" + id, title: id, artist: nil, album: nil, duration: 4, fileName: "", hasCover: false,
              addedAt: Date(timeIntervalSince1970: 0), videoId: id)
    }

    /// A real copy of the bundled 4-second test tone with its own address, so items can be told apart.
    private func tone(_ name: String) throws -> URL {
        let source = try XCTUnwrap(Track.testTone.fileURL, "TestTone.wav missing from the app bundle")
        let dir = toneDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let copy = dir.appendingPathComponent(name + ".wav")
        if !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: source, to: copy) }
        return copy
    }

    /// Polls a condition (AVFoundation prepares items on its own threads); `check` runs on every poll.
    private func eventually(_ what: String, timeout: TimeInterval = 15, check: () -> Void = {}, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            check()
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out waiting for: \(what)")
        throw URLError(.timedOut)
    }

    private func setRepeat(_ mode: PlayerController.RepeatMode, on player: PlayerController) {
        while player.repeatMode != mode { player.cycleRepeat() }
    }

    // MARK: 1–4: latest request wins, pause and clearing

    /// A → B → C: only C may become the item, whatever order the answers arrive in.
    func testOnlyLatestOfThreeLoadsBecomesCurrent() async throws {
        let player = makePlayer()
        player.play([song("A"), song("B"), song("C")], startAt: 0)
        try await resolver.waitForRequests("A")
        player.jump(to: 1)
        try await resolver.waitForRequests("B")
        player.jump(to: 2)
        try await resolver.waitForRequests("C")

        await resolver.complete("C", with: .success(try tone("C")))
        try await eventually("resolve delivered") { player.phase != .resolving }
        await resolver.complete("A", with: .success(try tone("A")))
        await resolver.complete("B", with: .success(try tone("B")))
        try await eventually("stale A and B dropped") { player.staleResultsIgnored == 2 }

        XCTAssertEqual(player.current?.videoId, "C")
        XCTAssertEqual(player.loadedItemURL, try tone("C"))
    }

    /// A → A: the older load of the same song must not land in the newer one.
    func testRepeatedLoadOfSameSongIgnoresOlderResult() async throws {
        let player = makePlayer()
        player.play([song("A")], startAt: 0)
        try await resolver.waitForRequests("A")
        player.play([song("A")], startAt: 0)
        try await resolver.waitForRequests("A", count: 2)

        await resolver.complete("A", with: .success(try tone("A-old")))
        try await eventually("old A dropped") { player.staleResultsIgnored == 1 }
        XCTAssertNil(player.loadedItemURL)
        XCTAssertEqual(player.phase, .resolving)

        await resolver.complete("A", with: .success(try tone("A-new")))
        try await eventually("resolve delivered") { player.phase != .resolving }
        XCTAssertEqual(player.loadedItemURL, try tone("A-new"))
    }

    /// Pause before the address arrives: the old result cannot attach or start an item.
    func testPauseDuringResolveNeverAutoplays() async throws {
        let player = makePlayer()
        player.play([song("A")], startAt: 0)
        try await resolver.waitForRequests("A")
        player.pause()
        XCTAssertFalse(player.isPlaying)

        await resolver.complete("A", with: .success(try tone("A")))
        try await eventually("late reply discarded") { player.staleResultsIgnored == 1 }
        XCTAssertFalse(player.transportIsRunning)
        XCTAssertNil(player.loadedItemURL)
        XCTAssertEqual(player.phase, .idle)
        XCTAssertTrue(prefetches.all.isEmpty)

        player.resume()
        try await resolver.waitForRequests("A")
        await resolver.complete("A", with: .success(try tone("A-new")))
        try await eventually("resumed") { player.phase == .ready && player.transportIsRunning }
        XCTAssertEqual(player.loadedItemURL, try tone("A-new"))
    }

    /// Clearing the queue while an address is being looked up: the old song does not come back.
    func testClearingQueueDuringResolveDropsResult() async throws {
        let player = makePlayer()
        let a = song("A")
        player.play([a], startAt: 0)
        try await resolver.waitForRequests("A")
        player.forget(a)
        XCTAssertNil(player.current)

        await resolver.complete("A", with: .success(try tone("A")))
        try await eventually("stale A dropped") { player.staleResultsIgnored == 1 }
        XCTAssertNil(player.loadedItemURL)
        XCTAssertNil(player.current)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.phase, .idle)
    }

    // MARK: 5–6: restore and seeks

    func testUnreadableQueueSurvivesSave() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let original = Data("{incomplete".utf8)
        try original.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let player = makePlayer(stateFile: file)
        player.enqueue(song("A"))
        player.saveState()
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    private struct SavedStateFixture: Codable {
        var trackIDs: [String]
        var index: Int
        var position: Double
        var remote: [Track]?
    }

    /// Restoring a non-zero position does nothing online; Play then starts at that position, not at 0.
    func testRestoreDoesNotResolveAndPlayStartsAtSavedPosition() async throws {
        let a = song("A"), b = song("B")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("player-\(UUID().uuidString).json")
        try JSONEncoder().encode(SavedStateFixture(trackIDs: [a.id, b.id], index: 0, position: 2, remote: [a, b])).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }

        let player = makePlayer(stateFile: file)
        XCTAssertEqual(player.current?.videoId, "A")
        XCTAssertEqual(player.position, 2)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.phase, .idle)
        XCTAssertNil(player.loadedItemURL)
        let calls = await resolver.calls
        XCTAssertEqual(calls, [], "restore must not look anything up")
        XCTAssertEqual(prefetches.all, [], "restore must not prefetch")

        player.resume()
        try await resolver.waitForRequests("A")
        await resolver.complete("A", with: .success(try tone("A")))
        try await eventually("resolve delivered") { player.phase != .resolving }
        try await eventually("ready at the saved position",
                         check: { if player.phase != .ready { XCTAssertFalse(player.transportIsRunning, "sound before the start seek") } }) {
            player.phase == .ready
        }
        XCTAssertTrue(player.isPlaying)
        XCTAssertTrue(player.transportIsRunning)
        XCTAssertEqual(player.transportTime, 2, accuracy: 0.3)
    }

    /// Two seeks: the first seek's completion must not clear the second seek's target.
    func testOldSeekCompletionDoesNotClearNewerSeek() async throws {
        let player = makePlayer(downloaded: ["A": try tone("A")])
        player.play([song("A")], startAt: 0)
        player.pause()
        try await eventually("item ready") { player.phase == .ready }

        player.seek(to: 1)
        let first = player.seekGeneration
        player.seek(to: 2)
        player.seekFinished(true, seek: first, generation: player.loadGeneration)
        XCTAssertEqual(player.pendingSeekTarget, 2, "an old completion cleared the newest seek")
        XCTAssertEqual(player.position, 2)

        try await eventually("latest seek applied") { player.pendingSeekTarget == nil }
        XCTAssertEqual(player.transportTime, 2, accuracy: 0.3)
        XCTAssertFalse(player.transportIsRunning, "a seek while paused must not start sound")
    }

    // MARK: 7–8: queue advancement

    /// A late end-of-item for an item that was already replaced must not advance the queue again.
    func testStaleEndOfItemDoesNotAdvance() async throws {
        let files = ["A": try tone("A"), "B": try tone("B"), "C": try tone("C")]
        let player = makePlayer(downloaded: files)
        setRepeat(.off, on: player)
        player.play([song("A"), song("B"), song("C")], startAt: 0)
        player.pause()
        try await eventually("A ready") { player.phase == .ready }
        let oldItem = try XCTUnwrap(player.loadedItemID)
        let oldGeneration = player.loadGeneration

        player.finishedCurrent(oldItem, generation: oldGeneration)
        XCTAssertEqual(player.index, 0, "Pause must win over a queued end")
        player.next()
        XCTAssertNil(player.loadedItemID)
        player.resume()
        try await eventually("B ready") { player.phase == .ready }
        XCTAssertEqual(player.index, 1)
        player.finishedCurrent(oldItem, generation: oldGeneration)
        XCTAssertEqual(player.index, 1, "stale end-of-item moved the queue")

        player.finishedCurrent(try XCTUnwrap(player.loadedItemID), generation: player.loadGeneration)
        XCTAssertEqual(player.index, 2, "the current item's end moves on once")
    }

    /// Repeat All: the end of the last song and Skip on the last song both wrap to the first, never past the end.
    func testRepeatAllWrapsWithinQueue() async throws {
        let files = ["A": try tone("A"), "B": try tone("B")]
        let player = makePlayer(downloaded: files)
        setRepeat(.all, on: player)
        player.play([song("A"), song("B")], startAt: 1)
        try await eventually("B ready") { player.phase == .ready }
        player.finishedCurrent(try XCTUnwrap(player.loadedItemID), generation: player.loadGeneration)
        XCTAssertEqual(player.index, 0)
        XCTAssertNotNil(player.current)

        player.jump(to: 1)
        player.skipFailed()
        XCTAssertEqual(player.index, 0, "Skip on the last song with Repeat All goes to the first")
        XCTAssertNotNil(player.current)
    }

    func testQueueMutationRefreshesOnlyNextRemoteAddress() async throws {
        let player = makePlayer(downloaded: ["A": try tone("A"), "D": try tone("D")])
        player.play([song("A"), song("B")], startAt: 0)
        try await eventually("B prefetched") { self.prefetches.all == ["B"] }
        let generation = player.loadGeneration
        player.playNext(song("C"))
        try await eventually("C prefetched") { self.prefetches.all == ["B", "C"] }
        player.playNext(song("D"))
        player.pause()
        player.playNext(song("E"))
        XCTAssertEqual(player.loadGeneration, generation)
        XCTAssertEqual(prefetches.all, ["B", "C"])
        player.next()
        XCTAssertEqual(player.current?.videoId, "E")
        XCTAssertEqual(player.phase, .idle)
        XCTAssertNil(player.loadedItemURL)
    }

    func testRepeatOneAndDuplicateCompletion() async throws {
        let player = makePlayer(downloaded: ["A": try tone("A")])
        setRepeat(.one, on: player)
        player.play([song("A"), song("A")], startAt: 0)
        try await eventually("A ready") { player.phase == .ready }
        let old = try XCTUnwrap(player.loadedItemID)
        let generation = player.loadGeneration
        player.finishedCurrent(old, generation: generation)
        let restarted = player.loadGeneration
        XCTAssertNotEqual(restarted, generation, "A repeat must create a new occurrence")
        player.finishedCurrent(old, generation: generation)
        XCTAssertEqual(restarted, player.loadGeneration)
        XCTAssertEqual(player.index, 0)
    }

    func testResumeAfterQueueEndCreatesNewOccurrence() async throws {
        let player = makePlayer(downloaded: ["A": try tone("A")])
        player.play([song("A")], startAt: 0)
        try await eventually("ready") { player.phase == .ready }
        player.finishedCurrent(try XCTUnwrap(player.loadedItemID), generation: player.loadGeneration)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.position, 0)
        player.resume()
        try await eventually("restarted") { player.transportIsRunning }
    }

    // MARK: 9–12: errors, shared work, local playback

    func testLoginRequiredIsNotAssumedToBeAgeRestriction() {
        let plain = StreamResolver.classify(["status": "LOGIN_REQUIRED", "reason": "Увійдіть"])
        XCTAssertEqual(plain.kind, .authenticationRequired)
        XCTAssertNotEqual(plain.message, "Увійдіть")
        XCTAssertEqual(StreamResolver.kind(of: URLError(.timedOut)), .transport)
        XCTAssertEqual(StreamResolver.classify(["status": "CONTENT_CHECK_REQUIRED"]).kind, .unknown)

        let bot = StreamResolver.classify(["status": "LOGIN_REQUIRED", "reason": "Sign in to confirm you’re not a bot"])
        XCTAssertEqual(bot.kind, .verificationRequired)

        let age = StreamResolver.classify(["status": "LOGIN_REQUIRED", "reason": "Sign in to confirm your age"])
        XCTAssertEqual(age.kind, .ageRestricted)
        XCTAssertEqual(StreamResolver.classify(["status": "AGE_VERIFICATION_REQUIRED"]).kind, .ageRestricted)
        XCTAssertEqual(StreamResolver.classify(["status": "UNPLAYABLE", "reason": "x"]).kind, .unavailable)
    }

    func testErrorKindsOfTransportErrors() {
        XCTAssertEqual(StreamResolver.kind(of: CancellationError()), .cancelled)
        XCTAssertEqual(StreamResolver.kind(of: URLError(.cancelled)), .cancelled)
        XCTAssertEqual(StreamResolver.kind(of: URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(StreamResolver.kind(of: Net.HTTPError(code: 429)), .rateLimited)
        XCTAssertEqual(StreamResolver.kind(of: Net.HTTPError(code: 403)), .unknown, "403 is not assumed to mean an expired address")
        XCTAssertEqual(StreamResolver.kind(of: Net.Blocked(host: "example.com")), .policyBlocked)
    }

    /// Verification required: shown once, never retried automatically.
    func testVerificationRequiredIsNotRetried() async throws {
        let player = makePlayer()
        player.play([song("A")], startAt: 0)
        try await resolver.waitForRequests("A")
        let failure = StreamResolver.classify(["status": "LOGIN_REQUIRED", "reason": "Sign in to confirm you’re not a bot"])
        XCTAssertFalse(failure.kind.mayRetry)
        await resolver.complete("A", with: .failure(failure))
        try await eventually("resolve delivered") { player.phase != .resolving }

        XCTAssertNotNil(player.failure)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.phase, .failed)
        let calls = await resolver.calls
        XCTAssertEqual(calls, ["A"], "no automatic retry")
    }

    /// A cancelled load is not shown to the user as an error.
    func testCancellationIsNotShownAsError() async throws {
        let player = makePlayer()
        player.play([song("A")], startAt: 0)
        try await resolver.waitForRequests("A")
        await resolver.complete("A", with: .failure(URLError(.cancelled)))
        try await eventually("resolve delivered") { player.phase != .resolving }
        XCTAssertNil(player.failure)
        XCTAssertFalse(player.isPlaying)
    }

    /// A song file on the phone plays even when the online song before it failed.
    func testLocalFilePlaysAfterOnlineFailure() async throws {
        let local = try XCTUnwrap(Track.testTone.fileURL)
        let player = makePlayer()
        player.play([song("A"), Track.testTone], startAt: 0)
        try await resolver.waitForRequests("A")
        await resolver.complete("A", with: .failure(URLError(.notConnectedToInternet)))
        try await eventually("resolve delivered") { player.phase != .resolving }
        XCTAssertNotNil(player.failure)

        player.skipFailed()
        XCTAssertEqual(player.current?.id, Track.testToneID)
        XCTAssertEqual(player.loadedItemURL, local)
        try await eventually("local tone playing") { player.phase == .ready && player.transportIsRunning }
        let calls = await resolver.calls
        XCTAssertEqual(calls, ["A"], "the local file needs no resolver")
        player.pause()
    }
}

/// The resolver's single-flight: one lookup per key, shared by every waiting caller.
final class SingleFlightTests: XCTestCase {
    private func waitUntil(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !(await condition()) {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    actor Gate {
        private var opened: Int?
        private var continuation: CheckedContinuation<Int, Never>?
        private(set) var started = 0
        func wait() async -> Int {
            if let opened { return opened }
            started += 1
            return await withCheckedContinuation { continuation = $0 }
        }
        func open(_ value: Int) { opened = value; continuation?.resume(returning: value); continuation = nil }
    }

    func testLastCancellationReleasesKeyBeforeOldWorkReturns() async throws {
        let gate = Gate()
        addTeardownBlock { await gate.open(-1) }
        let flight = SingleFlight<Int>()
        let old = Task { try await flight.run("k") { await gate.wait() } }
        try await waitUntil { await gate.started == 1 }
        old.cancel()
        try await waitUntil { await flight.count == 0 }
        let fresh = try await flight.run("k") { 17 }
        XCTAssertEqual(fresh, 17)
        await gate.open(0)
    }

    func testCancelledWaiterDoesNotBreakOtherWaiterOrNextOperation() async throws {
        let flight = SingleFlight<Int>()
        let gate = Gate()
        addTeardownBlock { await gate.open(-1) }
        let first = Task { try await flight.run("k") { await gate.wait() } }
        try await waitUntil { await gate.started == 1 }
        let second = Task { try await flight.run("k") { XCTFail("joined callers must not start new work"); return -1 } }
        try await waitUntil { await flight.joins == 1 }
        let joins = await flight.joins
        XCTAssertEqual(joins, 1)

        first.cancel()
        let cancelled = expectation(description: "waiter leaves before shared work finishes")
        Task {
            do { _ = try await first.value; XCTFail("cancelled consumer received value") }
            catch { XCTAssertTrue(error is CancellationError) }
            cancelled.fulfill()
        }
        await fulfillment(of: [cancelled], timeout: 3)
        await gate.open(42)
        let secondValue = try await second.value
        XCTAssertEqual(secondValue, 42, "the other caller still gets the shared result")
        _ = try? await first.value
        let running = await flight.count
        XCTAssertEqual(running, 0)

        let next = try await flight.run("k") { 7 }
        XCTAssertEqual(next, 7, "a finished operation does not answer a new one")
        let started = await gate.started
        XCTAssertEqual(started, 1)
    }
}
