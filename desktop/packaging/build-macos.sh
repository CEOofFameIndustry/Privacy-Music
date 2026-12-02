#!/bin/bash
# Builds "Privacy Music.app" on a Mac (or a GitHub macOS runner): one universal binary (Apple Silicon + Intel),
# the official yt-dlp (unpacked build) and deno inside Contents/Resources (checksums verified), ad-hoc signed.
# Output: packaging/PrivacyMusic-macos.zip (for install-macos.sh) and packaging/PrivacyMusic-macos.dmg.
# Usage: packaging/build-macos.sh
set -euo pipefail
cd "$(dirname "$0")/.."
ver=$(grep -m1 '^version' Cargo.toml | cut -d'"' -f2)
export MACOSX_DEPLOYMENT_TARGET=11.0
# The bundled libopus is built statically (its old CMake files need this with CMake 4).
export CMAKE_POLICY_VERSION_MINIMUM=3.5 OPUS_STATIC=1 OPUS_NO_PKG=1
for t in aarch64-apple-darwin x86_64-apple-darwin; do
  rustup target add "$t" >/dev/null
  cargo build --release --locked --target "$t"
done

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
dl=$work/dl; mkdir -p "$dl"
app="$work/Privacy Music.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create -output "$app/Contents/MacOS/privacy-music" \
  target/aarch64-apple-darwin/release/privacy-music target/x86_64-apple-darwin/release/privacy-music

# ---- yt-dlp: the unpacked macOS build (universal; starts faster than the single-file one) ----
curl -sSLf -o "$dl/yt-dlp_macos.zip" https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos.zip
curl -sSLf -o "$dl/SUMS" https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS
(cd "$dl" && grep " yt-dlp_macos.zip$" SUMS | shasum -a 256 -c -)
mkdir -p "$app/Contents/Resources/yt-dlp"
ditto -x -k "$dl/yt-dlp_macos.zip" "$app/Contents/Resources/yt-dlp"
ytdir="$app/Contents/Resources/yt-dlp"
# The zip may hold the build directly or inside one folder; the app looks for Resources/yt-dlp/yt-dlp.
if [ ! -f "$ytdir/yt-dlp_macos" ]; then inner=$(find "$ytdir" -maxdepth 2 -name yt-dlp_macos -type f | head -1); [ -n "$inner" ] || { echo "yt-dlp_macos.zip layout changed"; find "$ytdir" -maxdepth 2; exit 1; }; d=$(dirname "$inner"); mv "$d"/* "$ytdir"/; fi
mv "$ytdir/yt-dlp_macos" "$ytdir/yt-dlp"
chmod +x "$ytdir/yt-dlp"
"$ytdir/yt-dlp" --version

# ---- deno (JavaScript runtime yt-dlp needs for YouTube): both architectures joined into one binary ----
for a in aarch64 x86_64; do
  f=deno-$a-apple-darwin.zip
  curl -sSLf -o "$dl/$f" "https://github.com/denoland/deno/releases/latest/download/$f"
  want=$(curl -sSLf "https://github.com/denoland/deno/releases/latest/download/$f.sha256sum" | grep -oiE '[0-9a-f]{64}' | head -1 | tr A-F a-f)
  [ "$(shasum -a 256 "$dl/$f" | cut -d' ' -f1)" = "$want" ] || { echo "deno checksum mismatch ($a)"; exit 1; }
  mkdir -p "$dl/$a" && ditto -x -k "$dl/$f" "$dl/$a"
done
lipo -create -output "$app/Contents/Resources/deno" "$dl/aarch64/deno" "$dl/x86_64/deno"
chmod +x "$app/Contents/Resources/deno"
"$app/Contents/Resources/deno" --version | head -1

# ---- icon ----
set_dir="$work/icon.iconset"; mkdir -p "$set_dir"
src=packaging/privacy-music.png
for s in 16 32 128 256 512; do
  sips -z $s $s "$src" --out "$set_dir/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$src" --out "$set_dir/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set_dir" -o "$app/Contents/Resources/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Privacy Music</string>
  <key>CFBundleDisplayName</key><string>Privacy Music</string>
  <key>CFBundleIdentifier</key><string>io.github.ceooffameindustry.privacymusic</string>
  <key>CFBundleVersion</key><string>$ver</string>
  <key>CFBundleShortVersionString</key><string>$ver</string>
  <key>CFBundleExecutable</key><string>privacy-music</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Privacy Music finds and talks to your own phone on this network (Devices nearby), end-to-end encrypted. Nothing leaves your network.</string>
  <key>NSHumanReadableCopyright</key><string>Privacy Music</string>
</dict>
</plist>
EOF

# Ad-hoc signature: Apple Silicon refuses to run unsigned code at all. (Not notarized: see the install notes.)
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"

out=packaging
rm -f "$out/PrivacyMusic-macos.zip" "$out/PrivacyMusic-macos.dmg"
ditto -c -k --keepParent "$app" "$out/PrivacyMusic-macos.zip"
mkdir -p "$work/dmg" && cp -R "$app" "$work/dmg/" && ln -s /Applications "$work/dmg/Applications"
hdiutil create -volname "Privacy Music" -srcfolder "$work/dmg" -ov -format UDZO "$out/PrivacyMusic-macos.dmg" >/dev/null
ls -la "$out/PrivacyMusic-macos.zip" "$out/PrivacyMusic-macos.dmg"
