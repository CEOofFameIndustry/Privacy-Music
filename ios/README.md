# Privacy Music for iPhone and iPad (0.7.0)

## iPhone update 0.6.0

- Native playback uses AVPlayer with local files or the existing guest stream resolver. Guest availability, startup time and account checks depend on YouTube. Settings → Sound also offers a visible [YouTube IFrame Player](https://developers.google.com/youtube/iframe_api_reference) for online songs. This mode needs the player window open. The WebKit view uses a nonpersistent data store and makes its own requests to YouTube outside the native network client. If YouTube requires verification, open the original video there.
- Low Power Mode, the manual energy setting and elevated thermal state suspend automatic preloading, transition analysis and decorative effects. Clock updates stay local to playback controls. The equalizer attaches an audio tap only for an active non-flat curve. System artwork is center-cropped to a square up to 1080 pixels per side. The mini player uses a smaller copy.
- Smart transitions are optional and limited to compatible local audio with a quiet ending. They respect album order, AirPlay and energy limits. The analysis uses rhythmic peaks and amplitude, with no vocal separation or time stretching.
- Home, queue, Favorites, album and artist pages adapt to text size. Personalize the theme, glass, region and profile. Lyrics can use imported LRC timestamps. Listening cards include the last day and three days. Musical age is a game based on available release years.
- Private mode limits playback to on-device media and suspends new searches, listening records and queue saves. Existing files, downloads and explicit library edits remain. Optional trip audio lives in evictable storage. Collection backups cover likes and playlists. Keep copies of the music files and photos separately.

For device QA, compare the same playlist, network, screen brightness and playback route on both builds. Record time to first audible sound, thermal state, battery use and scrolling hitches during playback and with the screen locked. Check the artwork in Control Center, the lock screen and AirPlay. Simulator results alone cannot establish physical energy consumption or frame rate.

New on iPhone in 0.5.0

- Three tabs, two layouts, configurable translucent surfaces, first-run artist selection, local mixes and an expanded player.
- Profiles support manual, additive exchange of likes and playlists. Downloads and imported files are shared. Search and listening history are stored with AES-GCM and a device-only Keychain key. Neither is included in collection exports or sync.
- Choose encrypted PMBACKUP1 or plain JSON on export. Keep the key separate. Local statistics cannot be recovered from a collection export.
- Quick start prepares likely streams and the next item, which uses data. Guest playback still depends on network and catalog availability.

New on iPhone in 0.4.0

- Customizable theme, hue, player backdrop and mini player. Home mixes recent, frequent, liked and local tracks.
- iPhone uses system Now Playing alone. The app dismisses old Live Activities on launch. The extension stays embedded for iPad.
- Only the active AVPlayerItem can advance the queue. No clock drift during buffering. Stalled streams retry once after 15 seconds without progress. Address resolution has a separate 75-second timeout.
- PlaybackRegressionTests exercises four successive items on the simulator. PhoneLayoutTests attaches screen captures to the test result bundle.

New in 0.3.0 (stage 2):

- **Home, Search, Library, Settings** tabs. Home shows YouTube Music's shelves; Search has suggestions and recent
  searches (kept on the device); albums, artists and playlists open as pages with Play and Shuffle.
- **Streaming:** tap a song to play it, followed by its radio (what YouTube Music plays after it). Albums and
  playlists play in full. Likes (👍) are kept on the device (Library → Liked).
- **How the audio address is found:** the same open method yt-dlp uses. YouTube's TV player answer carries two small
  puzzles from YouTube's player script; they are solved on the phone by yt-dlp's public-domain solver
  ([yt-dlp/ejs](https://github.com/yt-dlp/ejs), in `Resources/ejs`, with its MIT/ISC notices) running in Apple's
  JavaScriptCore. YouTube opens the address only after the length of the ad it would have shown (about 6 seconds),
  so **the first song takes a few seconds to start**; the next song is prepared while the current one plays.
- Songs play as AAC (128 kbps), the format the iPhone plays natively.
- **Library:** liked songs, your own playlists (add from any song's menu, reorder, rename), history, downloads for
  listening offline, listening statistics as year-in-review cards, lyrics from YouTube Music.
- **Equalizer:** the same 10 bands and presets as the phone and the computer, presets of your own, and a setting for
  a single song (applied by an audio tap on every song).
- **Share and import playlists:** a link (opens as a playlist in Privacy Music and in YouTube), a `.pmplaylist.json`
  file or text; import from a link or a file (Library → Playlists → +).
- **Devices nearby:** the same end-to-end encrypted protocol as the Android app. Pair with your computer by its
  address (shown on the computer next to the volume, devices button) and compare the 6-digit code; then likes,
  playlists, statistics and equalizer presets sync in the direction you choose, and the music can move between the
  iPhone and the computer. iOS asks once for local-network access (only for this; it's off by default).

New in 0.2.1:

- **Repeat** in the player: off → the whole queue → this track (remembered between launches).

New in 0.2.0:

- **Lock screen, Control Center, AirPods, CarPlay:** title, artist, album, cover, duration and position, with
  play/pause, next/previous and dragging the position. Updated on every track change, pause and seek.
- **Live Activity** (widget extension `PrivacyMusicWidgets.appex`): the playing song in the **Dynamic Island**
  (compact: cover and a progress ring; minimal: the cover; long press: cover, title, artist, progress bar and
  previous / play-pause / next) and as a **banner on the lock screen** (same content). The progress moves by itself;
  the app updates the activity only on track changes, pause/resume and seeks, with no push notifications.
  Tapping it opens the player. It starts when you press Play and ends when the queue finishes.
- **Settings → Dynamic Island and lock screen banner:** switch the banner off, or **hide title and cover** (it
  then shows only "Privacy Music"). The regular lock-screen controls above still show the song.

Stage 1 (0.1.0):

- **First run works in airplane mode.** The library starts empty and explains how to add music.
- **Add music from the Files app.** The files are copied into the app's own storage (not the cache). Title,
  artist, album and cover come from the file's tags.
- **Player:** play/pause, seek, next/previous, a queue you can reorder. Keeps playing with the screen locked.
  Pauses when headphones are unplugged. After a call or Siri it stays paused until you press Play. After a
  relaunch the queue and position come back, paused. A broken or unsupported file shows an error with a
  **Skip** button. A spinner shows while the player waits for data.
- **Restore an Android backup** (Settings → Backups → Restore from file): pick the `.pmbackup` file, type the
  52-symbol recovery key, and the app lists what was restored. The key is kept in the iPhone Keychain (this
  device only). **Audio files are never in a backup**: move them separately with the Files app and add them with
  **Add music**.
- **Languages:** Ukrainian by default, plus English, Spanish, French, German, Portuguese, Italian, Polish,
  Turkish, Chinese and Japanese (Settings → Interface language).

Not yet: finding the computer automatically (iOS allows receiving network broadcasts only with a special Apple
entitlement, so pairing uses the computer's address), synced (time-coded) lyrics.

## Getting the IPA

**Latest release (may be older than `main`):** download [PrivacyMusic-iOS.ipa](https://github.com/CEOofFameIndustry/Privacy-Music/releases/latest/download/PrivacyMusic-iOS.ipa)
from the latest release; its SHA-256 is in the release's `SHA256SUMS`. A step-by-step guide in Ukrainian:
[INSTALL.uk.md](INSTALL.uk.md).

**Developers:** each push to `main` that touches `ios/` runs the **iOS** workflow (Actions tab). Open the run and
download the artifact `PrivacyMusic-ios-<number>`:

- `PrivacyMusic-<version>-<build>-unsigned.ipa`: the app (unsigned; Sideloadly signs it with your Apple ID)
- `….ipa.sha256`: its checksum
- `build-info.txt`: version, build number, commit and Xcode version

The `PrivacyMusic-ios-logs-<number>` artifact has the build and test logs.

## Installing from Windows with Sideloadly

You need a Windows PC (Sideloadly also runs on a Mac), a USB cable, and a free Apple ID. A free Apple ID gives a 7-day signature: after
7 days the app stops opening until you sideload it again (your data stays).

1. Install **iTunes** and **iCloud** for Windows from apple.com (not the Microsoft Store versions). Sideloadly
   needs their drivers.
2. Install **Sideloadly** from sideloadly.io and start it.
3. Connect the iPhone/iPad with the cable, unlock it and tap **Trust** on the device.
4. Check the checksum of the IPA (optional but recommended). In PowerShell:
   `Get-FileHash .\PrivacyMusic-…-unsigned.ipa -Algorithm SHA256` and compare it with the `.sha256` file.
5. Drag the `.ipa` onto Sideloadly. Pick your device and type your Apple ID.
6. Open **Advanced options** and make sure the bundle ID is **not** randomised or changed (turn any bundle-ID
   randomisation/change option off; it must stay `io.github.ceooffameindustry.privacymusic`). If it is on, every update installs as a new app and your library, queue and
   saved key are not carried over. Use the same Apple ID for every update for the same reason.
7. Press **Start**. Enter the Apple ID password / two-factor code when Sideloadly asks for it (they go to Apple,
   not to us).
8. On the device: Settings → General → VPN & Device Management → your Apple ID → **Trust**.
9. On iOS 16 and later, turn on Settings → Privacy & Security → **Developer Mode** and restart when asked.
10. Open Privacy Music.

**The Live Activity extension.** The IPA contains a widget extension (`PlugIns/PrivacyMusicWidgets.appex`,
bundle ID `io.github.ceooffameindustry.privacymusic.widgets`). Sideloadly signs it together with the app; keep
the app's bundle ID unchanged as above so the extension's ID stays under it. It needs no App Group and no push
entitlement. With a free Apple ID the extension takes one more App ID (free accounts may register 10 App IDs per
7 days), so installing 0.2.0 uses two. If Sideloadly reports an App ID limit, wait a few days or remove other
sideloaded apps.

To update, sideload the new IPA the same way, over the installed app (do not delete it first, or the library
is lost).

## What to test

1. **Airplane mode first run:** skip artist selection, open Library and verify that no sample audio is present.
   Import a local track to test playback offline.
2. **Import:** Add music → pick a few MP3/M4A files from the Files app. Check titles, artists and covers. Try one
   broken file (e.g. a renamed `.txt`): you should get a clear error.
3. **Playback:** play/pause, drag the position slider, next/previous, reorder and delete queue items.
4. **Background:** lock the screen while playing: music keeps playing.
5. **Headphones:** unplug wired headphones or switch off Bluetooth headphones while playing: playback pauses and
   does not continue on the speaker.
6. **Interruptions:** receive a call (or start Siri) while playing: playback pauses and stays paused afterwards.
7. **Relaunch:** play something, pause halfway, swipe the app away, open it again: the same queue and position
   are there, paused, and nothing plays until you press Play.
8. **Broken file:** add a damaged file (e.g. an MP3 cut in half, or a `.txt` renamed to `.mp3`) next to good ones.
   Either the import refuses it with a clear message, or playing it shows the error with **Skip**, and Skip moves
   on to the next track.
9. **Backup:** on Android make a backup (Settings → Backups), move the `.pmbackup` to the iPhone (Files app),
   then Settings → Restore from file. Check the counts and the list of playlists. A wrong key must give a clear
   error. Open the screen again: "Use the saved key" is offered.
10. **Language:** switch the interface language in Settings; the whole app changes.
11. **No permission prompts:** the app must never ask for local network, contacts, location or tracking.
12. **Lock screen and Control Center (0.2.0):** play a song with a cover, lock the screen. Title, artist, cover and
    the moving position are shown. Play/pause, next/previous and dragging the position work from there and from
    Control Center. With AirPods: double/triple press skips, taking one out pauses.
13. **Dynamic Island** on a supported iPhone. Confirm exactly one system media presentation after upgrade and after relaunch.
14. **Pause, next and end of queue.** Check that the clock stops during buffering. Skip several times, then listen through at least four streamed tracks with the phone locked.
15. **Privacy.** Turn on Hide title and cover. Verify that system controls show Privacy Music without track artwork.

## What to send back with a report

For every problem, write down:

- **Device model** (e.g. iPhone 13 mini, iPad Air 5th gen)
- **iOS/iPadOS version** (Settings → General → About)
- **Sideloadly version** (Sideloadly → About) and Windows version
- **App version and build** (Settings in the app → About, e.g. `0.1.0 (12)`), or the IPA file name
- **The step that failed** (number from the list above), what you expected, and what happened
- A screenshot or screen recording if you can, and the exact error text

If Sideloadly itself fails, copy its log text (the lines at the bottom of its window).

## Building

The project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`; the
`.xcodeproj` is not in git. On a Mac with Xcode 16:

```sh
cd ios
brew install xcodegen
python3 scripts/sync_i18n.py   # also runs as a pre-build phase
xcodegen generate
open PrivacyMusic.xcodeproj
```

To run on your own device from Xcode, set your team in Signing & Capabilities (the project builds unsigned by
default).

Layout:

| Path | What |
| --- | --- |
| `PrivacyMusic/Player/PlayerController.swift` | The one playback controller (AVPlayer + queue, audio session, route changes, interruptions, saved queue) |
| `PrivacyMusic/Player/NowPlaying.swift` | Lock screen / Control Center info (`MPNowPlayingInfoCenter`) and remote commands |
| `PrivacyMusic/Player/LiveActivity.swift` | Starts, updates and ends the Live Activity; the app side of its buttons |
| `Shared/` | Live Activity attributes and its App Intents, compiled into the app and the extension |
| `PrivacyMusicWidgets/` | The widget extension: Dynamic Island and lock-screen banner layouts |
| `PrivacyMusic/Library/` | Import from Files, tags/covers via AVAsset, `library.json` |
| `PrivacyMusic/Backup/` | PMBACKUP1 reader (CryptoKit AES-GCM, gzip), Keychain key, restore summary |
| `PrivacyMusic/I18n/I18n.swift` | `T("…")`: Ukrainian source text → translation |
| `PrivacyMusicTests/` | Unit tests; `Fixtures/sample.pmbackup` is made by `scripts/make_backup_fixture.py` |
| `scripts/sync_i18n.py` | Copies the strings used in Swift from `app/src/main/assets/i18n` into the bundle |

**Translations** come from the shared catalogue in `app/src/main/assets/i18n` (`source.json` maps ids to the
Ukrainian text; each language file maps ids to translations). Write UI text in Ukrainian inside `T("…")`, with
`{0}`, `{1}` for values. If a string is not in the catalogue yet, the build stops and lists it: add it to
`source.json` and to all ten language files (Android's `I18nTest` checks the same).

**Backup format** (shared with `app/…/data/Backup.kt` and `desktop/src/backup.rs`): `PMBACKUP1` (9 bytes),
a 12-byte nonce, then AES-256-GCM ciphertext with the 16-byte tag, AAD = `PMBACKUP1`; inside is gzip-compressed
JSON. The 256-bit key is written as 52 symbols of `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` in groups of 4.
