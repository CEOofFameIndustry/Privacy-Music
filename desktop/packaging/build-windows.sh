#!/bin/bash
# Builds the Windows version and packs a ready-to-run zip: privacy-music.exe + the official yt-dlp and deno.exe (checksums verified).
# On Windows itself (Git Bash; GitHub Actions does it so, .github/workflows/windows.yml) with Microsoft's tools: that is the one
# people get. On Linux it is cross-compiled with MinGW, for a quick look; needs: rustup target x86_64-pc-windows-gnu,
# mingw-w64-gcc, cmake, curl, python3.
set -euo pipefail
cd "$(dirname "$0")/.."
ver=$(grep -m1 '^version' Cargo.toml | cut -d'"' -f2)
py=python3; "$py" -c '' 2>/dev/null || py=python
case "$(uname -s)" in
    # (crt-static: no runtime library has to be on the user's computer.)
    MINGW* | MSYS*) target=x86_64-pc-windows-msvc; export RUSTFLAGS="${RUSTFLAGS:-} -C target-feature=+crt-static" ;;
    *) target=x86_64-pc-windows-gnu ;;
esac
# Old bundled libopus needs these with CMake 4; build it statically into the exe.
CMAKE_POLICY_VERSION_MINIMUM=3.5 OPUS_STATIC=1 OPUS_NO_PKG=1 cargo build --release --locked --target $target
exe=target/$target/release/privacy-music.exe
# GNU ld adds "corrections" to the offsets of thread-local variables when a new Rust uses the system's own (2025 on). Wine does not
# mind, a real Windows loads the program at another address each time and it crashes at once. A sound 64-bit program has none of them.
"$py" - "$exe" <<'PY'
import struct, sys
d = open(sys.argv[1], 'rb').read(); pe = struct.unpack_from('<I', d, 60)[0]; n, size = struct.unpack_from('<H', d, pe + 6)[0], struct.unpack_from('<H', d, pe + 20)[0]
rva, length = struct.unpack_from('<II', d, pe + 24 + 112 + 5 * 8); at = None
for i in range(n):
    v, vs, raw = (struct.unpack_from('<I', d, pe + 24 + size + 40 * i + o)[0] for o in (12, 8, 20))
    if v <= rva < v + max(vs, 1): at = raw + rva - v
bad, end = 0, (at or 0) + length
while at and at < end:
    page, block = struct.unpack_from('<II', d, at)
    if block < 8: break
    bad += sum(x >> 12 == 3 for x in struct.unpack_from('<%dH' % ((block - 8) // 2), d, at + 8)); at += block
if bad: sys.exit('%d wrong corrections of addresses: this program would crash on a real Windows (see build-windows.sh)' % bad)
PY
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
dl=$work/dl; out="$work/Privacy Music"; mkdir -p "$dl" "$out"
# The unpacked ("onedir") build: starts ~1-2 s faster per song than the single yt-dlp.exe, which unpacks itself into %TEMP% every run.
curl -sSLf -o "$dl/yt-dlp_win.zip" https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_win.zip
curl -sSLf -o "$dl/SUMS" https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS
(cd "$dl" && grep " yt-dlp_win.zip$" SUMS | sha256sum -c -)
mkdir -p "$out/yt-dlp"
"$py" -c "import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$dl/yt-dlp_win.zip" "$out/yt-dlp"
[ -f "$out/yt-dlp/yt-dlp.exe" ] || { echo "yt-dlp_win.zip layout changed"; ls "$out/yt-dlp"; exit 1; }
curl -sSLf -o "$dl/deno.zip" https://github.com/denoland/deno/releases/latest/download/deno-x86_64-pc-windows-msvc.zip
want=$(curl -sSLf https://github.com/denoland/deno/releases/latest/download/deno-x86_64-pc-windows-msvc.zip.sha256sum | grep -oiE '[0-9a-f]{64}' | head -1 | tr A-F a-f)
[ "$(sha256sum "$dl/deno.zip" | cut -d' ' -f1)" = "$want" ] || { echo "deno checksum mismatch"; exit 1; }
"$py" -c "import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extract('deno.exe', sys.argv[2])" "$dl/deno.zip" "$out"
cp "$exe" "$out/"
# With Microsoft's tools the web view's loader is part of the exe; with MinGW it is a file next to it (where cargo leaves it depends on its version).
if [ $target = x86_64-pc-windows-gnu ]; then
    loader=target/$target/release/WebView2Loader.dll
    [ -f "$loader" ] || loader=$(find target/$target/release -path '*/x64/WebView2Loader.dll' | head -1)
    cp "$loader" "$out/"
fi
cp packaging/windows-README.txt "$out/README.txt"
zip=packaging/privacy-music-$ver-windows-x64.zip; rm -f "$zip"
"$py" - "$work" "$zip" <<'PY'
import os, sys, zipfile
with zipfile.ZipFile(sys.argv[2], 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for root, _, files in os.walk(os.path.join(sys.argv[1], 'Privacy Music')):
        for f in files: p = os.path.join(root, f); z.write(p, os.path.relpath(p, sys.argv[1]))
PY
ls -la "$zip"
