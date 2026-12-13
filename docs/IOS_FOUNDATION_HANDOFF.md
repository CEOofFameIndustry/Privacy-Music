# iOS foundation handoff (Privacy Music)

Status: **Block A: Partial** (code + tests written and committed; **not compiled, tests not run**: no macOS here).
Block B and C: **not started** (waiting for the owner's go-ahead).

## A. Repository state

- Baseline commit: `904200491e67df141664528d45c79f695b7779a9` (main, "IDE settings").
- Working branch: `ios/foundation-block-a` (not merged into main, no release). Commits on top of the baseline:
  1. `docs: start iOS foundation handoff…`
  2. `iOS: typed resolver failures and identity-safe single-flight` (`Music/StreamResolver.swift`)
  3. `iOS: one playback intent, load generations and seek generations in PlayerController` (`Player/PlayerController.swift`)
  4. `iOS tests: Block A playback regressions…` (`PrivacyMusicTests/PlayerControllerTests.swift`, new)
  5. this handoff update.
- The branch could not be pushed from the working environment (no GitHub write access there); it was handed over
  as a git bundle / patch series (see the project chat).
- Uncommitted changes: none. Android (`app/`) and desktop (`desktop/`) untouched.
- Toolchain where the work was done: Linux x86_64, no Swift, no Xcode, no simulator.
  Verified there: `python3 ios/scripts/sync_i18n.py` passes (every `T("…")` used exists in the shared catalogue;
  no new UI strings were added), `git diff --check` clean. **Nothing was compiled.**

## B. Architecture invariants (as the code now stands)

- **Playback ownership**: `PlayerController` (MainActor) owns the queue, the single `AVPlayer` and every
  playback operation. No AVQueuePlayer.
- **User intent**: `isPlaying` = the user wants sound (Play … Pause), also while preparing. Only `play/resume/next/
  previous/jump/finishedCurrent/skipFailed` set it true. `pause()`, failures, external transport pause clear it.
- **Preparation**: `phase` ∈ idle, resolving, preparing, seeking, ready, failed. `isBuffering` =
  `isPlaying && (phase ∈ resolving/preparing/seeking || AVPlayer waiting for data)`.
- **Actual transport**: `player.timeControlStatus`/`rate`, re-read on the main actor in `transportChanged()`
  (KVO values are not trusted after the hop). An external pause in `.ready` clears the intent.
- **Operation identity**: `loadGeneration` bumped by every `loadCurrent` / `skipFailed` stop (`invalidateLoad()`).
  Resolver results check `!Task.isCancelled && generation == loadGeneration` in the same main-actor step as the
  side effect. Item callbacks (status, end, failure) check `isCurrent(ObjectIdentifier(item), generation)`.
- **Queue identity**: index is valid or the queue is empty. `nextIndex` is the single advancement rule
  (Repeat All wraps to 0). Editing non-current rows never touches the load. Radio answers carry `radioGeneration`.
- **Seek semantics**: `seekGeneration` bumped by every seek and load; only the latest completion clears
  `pendingSeek`. With a start position, sound starts only after the initial seek completes (`phase = .seeking`).
  Seek before ready replaces the start position. Tolerance ±0.25 s (not zero). Start position ≥ item duration →
  start from 0. Initial seek with `finished == false` (not superseded) → paused at the real position, no sound.
- **Restore**: queue, index, position, paused intent only. No resolver, prefetch, audio session, EQ or item until
  Play. Same for `enqueue` into an empty queue.
- **Task ownership**: `loadTask` holds the resolver wait of the current load and is cancelled on replacement. The
  shared resolver work itself is NOT cancelled (see backlog P1-2).
- **Shared cancellation**: `SingleFlight` (in `StreamResolver.swift`): one operation per key; a cancelled waiter
  still receives the result (unstructured `Task.value` ignores cancellation) and does not cancel others; entry
  removed only by its creator (id check).
- **Errors**: `StreamResolver.ErrorKind` (cancelled, offline, authenticationRequired, verificationRequired,
  ageRestricted, rateLimited, unavailable, invalidResponse, transport, policyBlocked, unknown). Cancelled → no alert.
  No automatic retry anywhere (Net, resolver, player). `ErrorKind.mayRetry` documents the only retryable kinds.
- **Not yet established** (do not assume): DSP ownership per tap, network redirect checks, storage invariants,
  Keychain for Link keys. See backlog.

## C. Confirmed findings (Block A)

| # | Problem | Where | Evidence (baseline code) | Fix | Test | Status |
|---|---|---|---|---|---|---|
| 1 | Restore started online resolution, prefetch and EQ attach on app launch | `PlayerController.restoreState → loadCurrent(autoplay:false)` | remote branch always called `StreamResolver.url` | `prepare: false` path | `testRestoreDoesNotResolveAndPlayStartsAtSavedPosition` | Fixed, unverified |
| 2 | Restored position played from 0 first | `attach` called `player.play()` immediately; seek only on `.readyToPlay` | code order | sound gated on initial seek completion | same | Fixed, unverified |
| 3 | Old seek completion cleared newer `pendingSeek` | `itemStatusChanged` completion set `pendingSeek = nil` unconditionally | code | `seekGeneration` | `testOldSeekCompletionDoesNotClearNewerSeek` | Fixed, unverified |
| 4 | `current == nil` left the old load alive | `loadCurrent` nil branch did not clear `loadToken` | code: resolved song could attach after queue cleared | `invalidateLoad()` | `testClearingQueueDuringResolveDropsResult` | Fixed, unverified |
| 5 | Stale end/failure/status callbacks acted on the new item | observers removed, but already-queued `Task { finishedCurrent() }` ran; status checked only `track.id` (A→A) | code | item identity + generation | `testStaleEndOfItemDoesNotAdvance`, `testRepeatedLoadOfSameSongIgnoresOlderResult` | Fixed, unverified |
| 6 | `skipFailed()` ran past the end with Repeat All | `index += 1` when `hasNext` was true via wrap | code: index == count → current nil | uses `nextIndex` | `testRepeatAllWrapsWithinQueue` | Fixed, unverified |
| 7 | LOGIN_REQUIRED always shown as age limit | `StreamResolver.resolve` | code | `classify(_:)` | `testLoginRequiredIsNotAssumedToBeAgeRestriction` | Fixed, unverified |
| 8 | `isPlaying` mixed intent, preparation and transport | `observePlayer` | code | intent + phase + re-read transport | pause/restore tests | Fixed, unverified |
| 9 | Cancelled/URLError.cancelled shown as an error alert | `loadCurrent` catch | code | `kind == .cancelled` → silent | `testCancellationIsNotShownAsError` | Fixed, unverified |
| 10 | Late radio answer could extend a newer queue for the same song | `playRadio` | checked only `videoId` and count | `radioGeneration` | none (needs YTMusic seam) | Fixed, unverified |

Behaviour change to review: pausing during resolving no longer throws the lookup away; the song is attached paused
so the next Play is fast. Enqueue into an empty queue no longer prepares the song until Play.

## D. Remaining backlog

- **P0-candidate-1 — EQ tap memory safety** (`Player/Equalizer.swift`: `EqDSP.process`, tap `prepare`).
  Interleaved path writes `frames * mNumberChannels` floats without checking `mDataByteSize`; Float32 is assumed
  (`assumingMemoryBound(to: Float.self)`) without checking the ASBD format flags. Not proven to crash; needs
  verification. Fix: in `prepare`, accept only Float32 (packed, native-endian) and record it; in `process`, bound
  every loop by `mDataByteSize / (4 * channels)`; unsupported format → bypass and report EQ unavailable.
  Avoid: lock-free rewrites, coefficient changes. Test: unit test of `process` with short/odd buffers. Device: yes.
- **P1-1 — Shared mutable DSP** (`EqDSP.shared`, `@unchecked Sendable`, `NSLock` in the render callback).
  Filter history is shared by every tap, so preparing the next item resets the current one's state. Fix: per-tap
  `EqDSP` instance stored in the tap `storage` (create in `init`, release in `finalize`); shared settings read via
  a snapshot. Until then do not prepare taps for a second item in parallel. Device: yes.
- **P1-2 — EQ attaches after sound starts** (`attach` → `Task.detached { Equalizer.attach }`). The first
  fraction of a second may play without the user's EQ. Fix: attach the audio mix before `replaceCurrentItem`, or
  gate `becomeReady` on it; measure first. Device: yes.
- **P1-3 — Resolver work is not cancellable** (`StreamResolver.resolve`, `Task.sleep` ad wait inside the shared
  task). Cancelled loads keep the lookup running to the end (correctness is safe via generations). Fix only with
  subscriber counting in `SingleFlight` (cancel the task when the last waiter leaves); avoid ad-hoc continuations.
- **P1-4 — `forget(_:)` during a running lookup**: the running result is cached afterwards. Fix: generation per
  key in the cache. Small.
- **P1-5 — Network redirects unchecked** (`Net.session` has no delegate; `Downloads` uses `Net.session.data`
  directly). Fix: one `URLSessionTaskDelegate` on `Net.session` that rejects redirects failing `Net.allowed`
  (scheme/host) and strips headers cross-origin; route Downloads through `Net`. Tests: allowed host, look-alike
  host, https→http redirect, cross-origin header strip.
- **P1-6 — 429 Retry-After ignored**: there is no retry at all, so it is not violated today; if retry is added,
  parse `Retry-After` in `Net.data` into `HTTPError`.
- **P2-1 — Link private key storage, Link reconnect cancellation, storage overwrite on failed reads**: not audited
  in Block A (Block B).
- **P2-2 — Toolchain**: CI pins Xcode 16.4 (`.github/workflows/ios.yml`). Move separately, after Block A is green.

## E. Next sequence for Codex

1. **Compile and run tests** on macOS (commands in F). Fix compile errors only in the touched files; do not weaken
   tests. Most likely spots: Swift concurrency diagnostics in `Dependencies` closures and the test helpers.
2. Device checks (F, device list). 3. Block B: P0-candidate-1, then P1-1/P1-2, P1-5.
4. Measure the critical path (Play → resolver → ad wait → item ready → seek → first advancing time) with signposts
   before touching buffering. 5–12 as planned (gapless research, SwiftUI, toolchain bump, Liquid Glass, energy, IPA).

## F. Reproducibility

```sh
cd ios
python3 scripts/sync_i18n.py          # verified on Linux
xcodegen generate --spec project.yml  # not run here
xcodebuild test -project PrivacyMusic.xcodeproj -scheme PrivacyMusic \
  -destination "platform=iOS Simulator,name=<an installed iPhone>" CODE_SIGNING_ALLOWED=NO \
  -only-testing:PrivacyMusicTests/PlayerControllerTests -only-testing:PrivacyMusicTests/SingleFlightTests
```
CI (`ios.yml`) runs the full unit tests on pull requests that touch `ios/**`; opening a PR from this branch runs it.
`YouTubeMusicLiveTests` uses the live network; it is not part of Block A.

Device-only checks: restored song starts at the saved second with no blip from 0; Pause during "buffering" never
starts sound later; lock screen shows nothing after the queue is emptied; headphones unplug still pauses.

## G. Known risks

- Confirmed internal defects still open: backlog P1-1…P1-5; P0-candidate-1 unverified.
- External source limits: guest-only access; ad-length wait before the address opens (kept, not bypassed);
  bot verification and age gates cannot be fixed by the app.
- Unverified: compilation, all new tests, AVFoundation timing assumptions (`rate` set synchronously by `play()`).
- Deferred experiments: AVQueuePlayer, crossfade, prefetch beyond next song, buffering policy, Liquid Glass.
- Risky migrations: Keychain for Link key (non-destructive migration only, device test required).
