# Privacy Music

A private music player for **Android**, **Windows**, **macOS** and **Linux** (and an early **iPhone / iPad** preview), with the YouTube Music catalogue.
No account, no ads, no tracking: your library, likes, playlists and history live only on your device.

---

## Install

### 📱 Android

**[⬇ Download PrivacyMusic.apk](https://github.com/CEOofFameIndustry/Privacy-Music/releases/latest/download/PrivacyMusic.apk)** — open the link on your phone, tap the downloaded file and allow the installation.

Android 8.0 or newer. Installing it over an older Privacy Music keeps your library.
Later updates: **Settings → About → Check for updates** in the app.

### 🪟 Windows 10 / 11

Open **PowerShell** (Start → type “PowerShell”) and paste:

```powershell
irm https://raw.githubusercontent.com/CEOofFameIndustry/Privacy-Music/main/install.ps1 | iex
```

No administrator rights needed. If Privacy Music is already installed (or running from a folder you unpacked earlier),
that copy is updated in place; otherwise it goes to `%LOCALAPPDATA%\Programs\Privacy Music` with a Start menu shortcut.
Run the same command to update. The newest Windows version is 3.4.0. Manual download: [PrivacyMusic-windows-x64.zip](https://github.com/CEOofFameIndustry/Privacy-Music/releases/download/v3.4.0/PrivacyMusic-windows-x64.zip) — unpack it and start `privacy-music.exe`.

### 🍏 macOS 11 or newer (Apple Silicon and Intel)

Open **Terminal** (Launchpad → type “Terminal”) and paste:

```bash
curl -fsSL https://raw.githubusercontent.com/CEOofFameIndustry/Privacy-Music/main/install-macos.sh | bash
```

It puts **Privacy Music** into Applications (yt-dlp and deno are inside the app) and opens it. Run the same command to update.

The newest macOS version is 3.3.1. Manual download: [PrivacyMusic-macos.dmg](https://github.com/CEOofFameIndustry/Privacy-Music/releases/download/v3.3.1/PrivacyMusic-macos.dmg) — drag the app to Applications.
The app isn't notarized by Apple (that needs a paid developer account), so the first time macOS says it “can't be opened”:
open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Privacy Music
(on macOS 14 and older you can also right-click the app → **Open**). Only once; the Terminal command above avoids this step.

### 🐧 Linux (x86_64)

```bash
curl -fsSL https://raw.githubusercontent.com/CEOofFameIndustry/Privacy-Music/main/install.sh | bash
```

* **Arch, Manjaro, EndeavourOS** — installs (or upgrades) the pacman package; yt-dlp and deno come from the repositories.
* **Ubuntu 22.04+, Debian 12+, Mint 21+, Fedora 36+, openSUSE** — the libraries come from your package manager; the app,
  yt-dlp and deno (official builds, checksums verified) go to `~/.local/lib/privacy-music`.

Run the same command to update. Uninstall: `rm -rf ~/.local/lib/privacy-music ~/.local/bin/privacy-music ~/.local/share/applications/privacy-music.desktop`
(on Arch: `sudo pacman -R privacy-music`).

Your data stays where it is on every install and update: `~/.local/share/privacy-music` (Linux), `%APPDATA%\privacy-music` (Windows), `~/Library/Application Support/privacy-music` (macOS).

### 🍎 iPhone / iPad (preview)

**[⬇ Get the 0.7.0 test build](https://github.com/CEOofFameIndustry/Privacy-Music/actions/workflows/ios.yml?query=branch%3Amain)** — iOS / iPadOS 17 or newer. Sign in to GitHub,
open the latest successful run on `main` and download `PrivacyMusic-ios-<number>` under **Artifacts** (a ZIP with the
IPA inside, kept for 30 days). This build has not been tested on a physical device yet.

The [IPA in release 3.3.1](https://github.com/CEOofFameIndustry/Privacy-Music/releases/download/v3.3.1/PrivacyMusic-iOS.ipa) is an older version.

Not in the App Store: install it from a Windows PC or a Mac with the free tool [Sideloadly](https://sideloadly.io) and
your own Apple ID (a free Apple ID re-signs every 7 days; your data stays).
Step-by-step guide: **[in Ukrainian](ios/INSTALL.uk.md)** · [in English](ios/README.md#installing-from-windows-with-sideloadly).

It has the YouTube Music catalogue, your own music files, offline downloads, lock-screen controls, AirPlay, sync with
your computer and restoring a backup from the Android app.

---

## Features

* Search, albums, artists, playlists, radio and charts from YouTube Music.
* A library on your device: likes, playlists (sorting, search inside a playlist, custom covers), offline downloads.
* Listening stats as year-in-review cards (minutes, your #1 song and artist, top 5, your kind of listener, discoveries), also as a full-screen story.
* Home recommendations computed on your device, with “Pick again” for fresh picks.
* Share a playlist as a link (a page that lists the songs and opens them in Privacy Music, or each one in YouTube Music) or as a playlist file.
* “About” for a song: views, likes, date, description and comments.
* Lyrics from several sources at once, the best one shown and the others a tap away: time-synced lines from YouTube Music itself and LRCLIB (opt-in), and word-by-word karaoke timing from [Better Lyrics](https://better-lyrics.boidu.dev/) and NetEase (opt-in).
* Crossfade (on the phone too), gapless albums, a 10-band equalizer (on the phone too) with your own presets and per-song settings, choice of audio output.
* Backups of the whole library to one file (plain by default, encrypted with a recovery key if you choose), opened by the phone and the computer.
* Import from Telegram (covers are found automatically), Spotify links, CSV/Excel and YouTube Music.
* Devices nearby: phone ↔ computer over your local network with end-to-end encryption — remote control, hand-off, and sync of likes, playlists, saved albums, statistics and equalizer presets, each in the direction you choose (phone → computer, both ways, computer → phone, or off).
* Interface in 11 languages.

## Privacy

* No Google SDKs, no Play Services, no analytics, no cookies, no advertising IDs.
* All traffic goes through a built-in firewall with an allowlist of hosts; YouTube's playback reports are blocked.
* YouTube only sees your IP address and what you search for and play. Use a VPN or Tor to hide your IP.
* The update check (GitHub) can be turned off in Settings.

## Building from source

* Android: `./gradlew :app:assembleRelease` (JDK 21, Kotlin 2.4).
* iPhone / iPad: built on GitHub Actions (`.github/workflows/ios.yml`, Xcode on macOS) from `ios/` — see [ios/README.md](ios/README.md).
* Desktop (Rust + Dioxus): `cd desktop && cargo build --release` — needs webkit2gtk-4.1, gtk3, opus, alsa, libayatana-appindicator;
  yt-dlp and deno at runtime. Packaging scripts: `desktop/packaging/` (`PKGBUILD`, `build-linux.sh`, `build-windows.sh`, `build-macos.sh`;
  macOS is built on GitHub Actions, `.github/workflows/macos.yml`; Windows is built there too and then tried on a real Windows —
  the window, every main page, a phone that pairs with it —, `.github/workflows/windows.yml`).

## Support the author

Crypto only (the app shows these with QR codes under Settings → Support):

| Coin | Network | Address |
|---|---|---|
| **Monero (XMR)** — recommended | Monero | `89DRpjfQeyjSxpsKYsd2dwJwjCjqLRjsrEf3kWcjKYyM5BRykkY2qiqEoJmPZrCpLR3J7jqLFUrgdEbYzF7ELLk28oYcQvS` |
| Bitcoin (BTC) | Bitcoin | `bc1qknsaqeupv2z9v24m7mvh0zxutewq32lqr7l2cv` |
| Tether (USDT) | **Arbitrum One only** | `0x2E6568ec773f220e7ED672Bd54AaF8Bd20f24c81` |

Bugs and ideas: [Issues](https://github.com/CEOofFameIndustry/Privacy-Music/issues).

License: GPL-3.0-or-later (see LICENSE). Privacy Music is not affiliated with YouTube or Google.
