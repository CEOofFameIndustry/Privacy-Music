#!/usr/bin/env bash
# Privacy Music for macOS — install or update with one command (in Terminal):
#   curl -fsSL https://raw.githubusercontent.com/CEOofFameIndustry/Privacy-Music/main/install-macos.sh | bash
# Puts "Privacy Music.app" (Apple Silicon and Intel; yt-dlp and deno inside) into /Applications, or ~/Applications
# without admin rights. Your library and settings (~/Library/Application Support/privacy-music) are never touched.
set -euo pipefail
REPO="CEOofFameIndustry/Privacy-Music"
# The newest release with macOS files (later ones are for Android and Linux): change it when a new one is published.
VERSION="3.3.1"
BASE="https://github.com/$REPO/releases/download/v$VERSION"
say() { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }
[ "$(uname -s)" = "Darwin" ] || die "this installer is for macOS (on Linux use install.sh)."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 11 ] || die "macOS 11 (Big Sur) or newer is needed (this Mac: $(sw_vers -productVersion))."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

say "Downloading Privacy Music"
curl -fL --progress-bar -o "$tmp/PrivacyMusic-macos.zip" "$BASE/PrivacyMusic-macos.zip"
curl -fsSL -o "$tmp/SHA256SUMS" "$BASE/SHA256SUMS"
want=$(grep " PrivacyMusic-macos.zip$" "$tmp/SHA256SUMS" | cut -d' ' -f1)
[ -n "$want" ] && [ "$(shasum -a 256 "$tmp/PrivacyMusic-macos.zip" | cut -d' ' -f1)" = "$want" ] || die "checksum mismatch: the download is damaged, try again."
ditto -x -k "$tmp/PrivacyMusic-macos.zip" "$tmp/app"

dest=/Applications
[ -w "$dest" ] || { dest="$HOME/Applications"; mkdir -p "$dest"; }
# Close a running copy first so it can be replaced.
osascript -e 'tell application id "io.github.ceooffameindustry.privacymusic" to quit' >/dev/null 2>&1 || true
pkill -x privacy-music 2>/dev/null || true
sleep 1
rm -rf "$dest/Privacy Music.app"
ditto "$tmp/app/Privacy Music.app" "$dest/Privacy Music.app"
# Downloaded with curl, so macOS doesn't quarantine it; clear the flag anyway in case it came from elsewhere.
xattr -dr com.apple.quarantine "$dest/Privacy Music.app" 2>/dev/null || true

say "Done: $dest/Privacy Music.app"
open "$dest/Privacy Music.app"
