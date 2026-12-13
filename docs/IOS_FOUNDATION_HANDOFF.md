# Privacy Music iOS foundation • 2026-12-13

Branch `codex/ios-foundation-v6` starts at `904200491e67df141664528d45c79f695b7779a9`. The five mail patches end at `8f429c2`. Removed session trailers before publishing and compared the resulting tree with the original series. No production merge or release. The original checkpoint is available with `git show 8f429c2:docs/IOS_FOUNDATION_HANDOFF.md`.

**Scope limitation.** This is main's 0.3.0 line. The separate iPhone branch at `02413d9` is 0.6.0. A local 0.7.0 checkout also exists. Those changes were left untouched. Same bundle identifier does not make a downgrade safe. Use a clean test installation or a backed-up device with a known earlier 0.3-compatible store and matching signing identity. Do not replace a working 0.6/0.7 installation with this build.

## Evidence by step

Run IDs link to https://github.com/CEOofFameIndustry/Privacy-Music/actions/runs/ followed by the number. Tests below refer to files in ios/PrivacyMusicTests. Sources are relative to ios/PrivacyMusic unless otherwise indicated.

| Step | Status | Commit | Evidence, correction and remaining risk |
|---|---|---|---|
| 1 | Partial | 9042004, 8f429c2 | macOS 15, Xcode 16.4, XcodeGen 2.49.0. Base run 49132456918 passed 19 tests. Block A run 49132373577 compiled, 33 tests ran, one failed with three assertions in testRestoreDoesNotResolveAndPlayStartsAtSavedPosition (timeout, no rate, 0 instead of 2 s). No evidence that all physical restores failed. |
| 1 | Partial | 7bdb3cb, 5ac7b4a | PlayerControllerTests explicitly wait for A, B, C and two ordered A requests. Per-test temp files, monotonic deadlines, teardown, no normal library reads. App/PrivacyMusicApp suppresses live services in hosted tests. ios.yml separates four external tests via manual live input. |
| 2 | Partial | 3999682, 609633a | Player/PlayerController.startIfReady replaces three Play sites. Waits for readiness, requested seek and required EQ. Pausing a lookup invalidates it. A prepared item stays paused. Completion checks occurrence, phase and intent. KVO reports transport without clearing end intent. Lock screen rate uses advancing transport. Earlier periodic callbacks re-read current time. Tests cover duplicate completions, repeat, restore, failed load, pause and queue edits. Real interruptions and route changes remain device checks. |
| 3 | Partial | 7bdb3cb, 12feccb | Music/StreamResolver.SingleFlight removes one waiter per cancellation and cancels last work. UUID prevents stale cleanup. Shared bootstrap, bounded 64-address memory cache, language and region keys and generation check on forget. No automatic retries. DNS/timeouts classified as transport. Unknown provider text stays out of alerts. SingleFlightTests and TransportPolicyTests cover joins, cancellation and cooldown. Synchronous JavaScript cannot be interrupted mid-call. |
| 4 | Partial | 3999682, 5bc7467, 25b088c | Player/Equalizer.makeTap gives each tap its own retained EqDSP. Old interleaved processing ignored byte size. Validate all planes, float PCM, channels, alignment and capacity before writes. On contention bypass one block. Xcode 26.6 run 49133520206 rejected Unmanaged tap output. Use managed output on the new compiler. EqualizerSafetyTests cover actual mix creation and synthetic PCM. Listen for bypass transients and test teardown under load before approving parallel taps. |
| 5 | Partial | 8f46f06, 42e25c2, 8f5f53a | Library/Storage.read treats only missing files as empty. LibraryStore.delete writes metadata first. MusicLibrary and queue refuse to overwrite failed reads. Music/Downloads checks bounds, total, MIME, range continuity and strong ETag when available. One active download and user cancellation. Test unreadable queue and invalid ranges. File move and metadata write are separate operations, crash recovery incomplete. |
| 5 | Partial | ffa9043, 710570a | Music/Link.disconnect cancels attempts and reconnects. Check cancellation after suspension and before processing messages. LinkKey verifies readback and rejects conflicts. LinkAndShareTests exercise the migration with injected storage. Removal of the old key is blocked on device verification. |
| 6 | Partial | 6a0bab9, 3999682 | Player/PlaybackTrace and StreamResolver.resolve emit monotonic local signposts for resolver, player response, explicit wait, preparation, EQ, seek, session, Play, playback state and first observed time advance. Separate resolver and load IDs. Do not sum overlapping spans. No change to audio bitrate or AVPlayer buffering defaults. |
| 7 | Partial | 7bdb3cb, 609633a | PlayerController.prepareNext owns at most one next URL consumer. Paused edits do not request audio. Reevaluate on move, insert, delete, repeat, radio and policy changes. Skip downloaded items and Repeat One. Tests cover changed next entry. No prepared audio, second decoder, automatic queue, crossfade or gapless guarantee. |
| 8 | Partial | 8264d87, 31bd338, 5ac7b4a, 609633a | PlayerViews.PlaybackSlider owns progress observation. CoverView and MusicViews use ImageCache.image with ImageIO downsampling, cancellation and NSCache. LiveActivity and NowPlaying retry missing artwork. Delta-based listening records use song and timestamp. EQ writes coalesced with scene flush. Low Power, constrained path and serious/critical thermal states suppress optional prefetch. No measured energy claim. |
| 9 | Partial | 44f2bcd, 8264d87 | Xcode 26.6, Swift 6.3.3 compiler in Swift 5 language mode, SDK 26.5, target 17. RootView.navigation uses tabViewBottomAccessory on 26, conditional overload on 26.1+, safeAreaInset on older systems. PlayerViews keeps Pause visible and scrolls on small screens. Runtime layout and accessibility need visual inspection. |
| 10 | Blocked | 6a0bab9 | No physical iPhone or matched cold/warm sample series. See measurements below. |
| 11 | Partial | 25b088c | See build ledger. Upgrade, real signing, physical playback and backups require a device. |

## Measurements

| Metric | Baseline | Candidate | Difference | Sample count | Method |
|---|---|---|---|---|---|
| Resolver elapsed | 6.105 s on main | 6.070 s | −0.035 s, inconclusive | 1 per build | Live test on one known song, wall clock. Block A separately recorded 6.359 s once. These are different runner sessions. |
| Tap to first progressing time, stalls, inter-track silence, energy | unavailable | unavailable | unavailable | 0 | Instruments and physical output capture required |

The source wait in Music/StreamResolver.resolve is computed after the player response. If positive, it sleeps the remaining provider interval plus 0.6 s. It occurs before AVPlayerItem creation. Its contribution to the particular five-second complaint has not been measured. No waiting policy or source access controls were removed. Capture cache hit, joined work and cold resolution separately. Measure actual output with known continuous adjacent audio, excluding silence encoded into the source.

## Privacy and data boundaries

| Boundary | Guarantee | Test | Remaining limitation |
|---|---|---|---|
| URLSession | Net.response scopes HTTPS hosts by purpose, restricts ports and credentials, uses ephemeral configuration, no credential store, cookie jar or disk URL cache. Redirects rebuild GET with Range only. POST redirects rejected. | TransportPolicyTests | Size checked after receipt. Redirect policy tests are pure function tests. Provider sees IP, searches and requests. |
| AVFoundation | Only initial resolved media address is checked by Net. | Static call-site review | Internal redirects, nested resources, cookies and caching are outside this delegate. |
| Link | Direct user-selected peer. Keychain add and readback, device-only after first unlock, no key rotation on read failure. | Injected LinkKey.verify tests | Legacy link.json still holds a key. Check real access groups, locked state, re-sign, restart and identity continuity before considering removal. No automatic migration rollback or deletion of old backups. |
| Storage | Music and Downloads directories excluded from backup by existing prepare. Caches hold artwork and player scripts. JSON writes use atomic replacement and protection until first authentication. | Storage.read tests and static review | No new exclusion for library metadata, playlists, likes, searches, stats, queue or legacy pairing file. Verify actual flags after replacement and on restore. Stats recording and sync directions are separate controls. Live Activity privacy does not hide system Now Playing. |
| Diagnostics | Signposts carry static names and elapsed milliseconds only. | Source review | No analytics or upload code added. No assurance about external OS diagnostics. |

## Remaining work

| Priority | Defect | Location | Dependency | Minimal solution | Acceptance test |
|---|---|---|---|---|---|
| P0 before upgrade | Divergent newer iPhone line | project.yml and stores | disposable device and prior builds | port fixes forward without replacing newer schemas | compare library, files, playlists, likes, queue, EQ, searches, settings, history and peer identity before/after |
| P1 | Legacy key still present | LinkKey, Link | same signing identity and verified Keychain | confirm readback across lock, relaunch and update before retiring old copy | pair once, reconnect after each event, deny access and verify no replacement |
| P1 | Possible orphan after move | Downloads.fetch | interruption fixture | reconcile metadata and finalized files | interrupt after final move, relaunch, ensure no partial entry |
| P1 | Render continuity under contention | EqDSP.process | Instruments and device | measure bypass artifacts and seek/format reset | impulses, stereo, AirPods and repeated slider changes, no clicks or history bleed |
| P1 | No measured gap or startup distribution | PlaybackTrace, PlayerController | controlled media and device | stratified cold, warm, local and downloaded runs | report p50/p95, stalls, waveforms and energy with sample counts |
| P2 | Transport body already allocated before size check | Net.response | bounded streaming transport | enforce limits while receiving | oversized chunked and truncated responses rejected without excess memory |
| P2 | Full queue serialization and system artwork decoding | saveState, NowPlaying, LiveActivity | profile large queues | change only measured hot paths | compare CPU, writes and scrolling hitches |
| P2 | Native layout and system control coverage | RootView, PlayerViews | iOS 17 and 26 phone/iPad | inspect inline, expanded, keyboard, Dynamic Type, VoiceOver and Reduce Motion | single accessory, visible Pause, no clipping |

## Build ledger

**Final CI passed.** Run 49134580061 on iPhone 17 Pro Max simulator, Xcode 26.6, Swift 6.3.3, XcodeGen 2.49.0. 42 offline tests and 4 separate live provider tests passed without skips. Includes real tap attachment to TestTone, restore, seek, pause, prefetch replacement, Link key readback via mocks, redirect policy, Retry-After and HTTP range checks. Live tests exercised search, home, album/radio and two media ranges. A successful guest lookup from this runner does not establish universal access or solve verification challenges. No physical device results. Linux verified 205 localized keys in ten languages and git diff --check.


- [49133747151](https://github.com/CEOofFameIndustry/Privacy-Music/actions/runs/49133747151) • intermediate 5bc7467, 37/37 offline tests passed, including the original failing restore case. Unsigned 0.3.0 build 31, Xcode 26.6 (17F113), SDK 26.5, XcodeGen 2.49.0. Verified archive integrity, app and widget Info.plist and executable intent symbols, 10 language files, EJS, WAV and SHA-256. Later commits add serial downloads, Keychain staging, policy changes and tests.
- [49133437896](https://github.com/CEOofFameIndustry/Privacy-Music/actions/runs/49133437896) • earlier playback checkpoint 3999682 on Xcode 16.4. All 37 offline tests passed and the Release build succeeded. The new UI requires Xcode 26. This earlier run does not verify final UI fallback on iOS 17.
- [49134580061](https://github.com/CEOofFameIndustry/Privacy-Music/actions/runs/49134580061) • unsigned Release candidate `PrivacyMusic-0.3.0-32-unsigned.ipa`, code `25b088cae5357e904d676230ca7f488c85fdb5f2`. SHA-256 `c4b2ec1147d9cdf1bbf6756411e724d3ec3221303b61492ea91c39b872c0bf92` matched both the manifest and checksum file. Local verification of 32 ZIP entries passed CRC, path and basic secret-pattern checks. No provisioning profile or signing folder. App `io.github.ceooffameindustry.privacymusic` and extension suffix `.widgets` both target 17.0. SDK 26.5, Xcode 26.6 (17F113). Background audio, local network explanation, Live Activities, WidgetKit extension, intent names in both executables, ten translations, test tone and EJS present. No tracking prompt, Bonjour services or arbitrary-load exception. Static checks do not prove runtime behavior or absence of every secret.

### Device acceptance order

1. Verify matching signing identity, exported data and a safe prior version. Compare before and after, including peer identity. Git checkout, downgrade and data recovery are independent operations.
2. Restore a nonzero paused queue offline. Test Play, Pause during resolution, immediate Next, repeat, scrubbing and interruption during initial seek. Unplug headphones and check for unintended speaker output.
3. Compare EQ on/off and per-song settings with local, downloaded and online sources. Record transitions and first audible sound separately from signposts.
4. Check lock screen, widget buttons, Live Activity privacy, keyboard, iPad and small phone layouts. Disable Link during pairing and reconnect. Confirm no later transfer.
5. Use matched volume, route, network, battery mode and ambient conditions. Profile stalls, launch, transitions, constrained network, scrolling, memory and energy. No physical checks were performed here.
