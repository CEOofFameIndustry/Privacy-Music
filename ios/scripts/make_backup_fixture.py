#!/usr/bin/env python3
"""Builds the unit-test fixture PrivacyMusicTests/Fixtures/sample.pmbackup and its key sample.key.txt.

It writes exactly what the Android app's Backup.create() writes and what desktop/src/backup.rs open() reads:
  b"PMBACKUP1" | 12-byte nonce | AES-256-GCM(gzip(JSON), aad=b"PMBACKUP1") with the 16-byte tag appended.
The payload mirrors Library.dump()/Settings.dump() from the phone. Key and nonce are fixed so the file is reproducible;
the key bytes (i*37+11) are the same test vector as desktop/src/backup.rs key_roundtrip.

Usage: python3 ios/scripts/make_backup_fixture.py   (needs the `cryptography` package)
"""
import gzip, json, os
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

MAGIC = b"PMBACKUP1"
ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "PrivacyMusicTests", "Fixtures")


def format_key(raw):  # Backup.kt format()
    out, buf, bits = [], 0, 0
    for b in raw:
        buf = (buf << 8) | b
        bits += 8
        while bits >= 5:
            out.append(ALPHABET[(buf >> (bits - 5)) & 31])
            bits -= 5
        buf &= (1 << bits) - 1
    if bits:
        out.append(ALPHABET[(buf << (5 - bits)) & 31])
    s = "".join(out)
    return "-".join(s[i:i + 4] for i in range(0, len(s), 4))


def song(id, title, artist, album=None, duration=200):
    o = {"id": id, "title": title, "artists": [{"n": artist, "i": "UC" + artist.replace(" ", "")}], "duration": duration, "thumb": "null"}
    if album:
        o["album"] = {"n": album, "i": "MPRE" + album.replace(" ", "")}
    return json.dumps(o, ensure_ascii=False)


PAYLOAD = {
    "format": 1,
    "created": 1764633600000,
    "library": {
        "songs": [
            {"id": "aaaaaaaaaa1", "json": song("aaaaaaaaaa1", "Перша пісня", "Гурт Один", "Альбом"), "liked_at": 1764000000000, "disliked": 0},
            {"id": "aaaaaaaaaa2", "json": song("aaaaaaaaaa2", "Second Song", "Band Two"), "disliked": 0},
            {"id": "aaaaaaaaaa3", "json": song("aaaaaaaaaa3", "Third", "Band Two"), "liked_at": 1764000500000, "disliked": 0},
            # A local file on the phone: its audio is not in the backup and must be moved separately.
            {"id": "content://media/external/audio/media/42", "json": song("content://media/external/audio/media/42", "Phone File", "Me"), "liked_at": 1764000600000},
        ],
        "history": [
            {"id": 1, "song_id": "aaaaaaaaaa1", "played_at": 1764001000000},
            {"id": 2, "song_id": "aaaaaaaaaa2", "played_at": 1764002000000},
            {"id": 3, "song_id": "content://media/external/audio/media/42", "played_at": 1764003000000},
        ],
        "playlists": [
            {"id": 7, "name": "Дорога", "description": "", "created_at": 1764000000000, "uid": "0f1e2d3c4b5a69788796a5b4c3d2e1f0", "modified": 1764000000000},
            {"id": 8, "name": "Focus", "description": "work", "created_at": 1764000100000, "uid": "00112233445566778899aabbccddeeff", "modified": 1764000200000},
        ],
        "playlist_songs": [
            {"playlist_id": 7, "position": 0, "song_id": "aaaaaaaaaa1"},
            {"playlist_id": 7, "position": 1, "song_id": "aaaaaaaaaa3"},
            {"playlist_id": 8, "position": 0, "song_id": "aaaaaaaaaa2"},
        ],
        "saved": [
            {"kind": "album", "id": "MPREb_album1", "title": "Альбом", "subtitle": "Гурт Один", "saved_at": 1764000000000},
            {"kind": "artist", "id": "UCBandTwo", "title": "Band Two", "subtitle": "", "saved_at": 1764000000001},
        ],
        "searches": [{"query": "гурт один", "at": 1764000000000}],
        "plays": [
            {"id": 1, "song_id": "aaaaaaaaaa1", "started_at": 1764001000000, "listened_ms": 180000},
            {"id": 2, "song_id": "aaaaaaaaaa1", "started_at": 1764001500000, "listened_ms": 90000},
            {"id": 3, "song_id": "aaaaaaaaaa3", "started_at": 1764002500000, "listened_ms": 30000},
        ],
        "pins": [],
        "artist_images": [],
    },
    "settings": {"ui_lang": "en", "history_enabled": True, "lrclib": False, "hl": "uk", "gl": "UA", "theme_accent": 16733986},
    "covers": {},
}

# What the Swift test expects (RestoreSummary), counted like desktop restore().
EXPECTED = {"songs": 3, "liked": 2, "playlists": 2, "saved": 2, "history": 2, "plays": 3, "searches": 1, "settings": 6, "phoneFiles": 1}


def main():
    raw = bytes((i * 37 + 11) & 0xFF for i in range(32))
    nonce = bytes(range(12))
    plain = gzip.compress(json.dumps(PAYLOAD, ensure_ascii=False).encode(), mtime=0)
    sealed = AESGCM(raw).encrypt(nonce, plain, MAGIC)  # ciphertext || tag, like Java's doFinal
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "sample.pmbackup"), "wb") as f:
        f.write(MAGIC + nonce + sealed)
    with open(os.path.join(OUT, "sample.key.txt"), "w") as f:
        f.write(format_key(raw) + "\n")
    with open(os.path.join(OUT, "sample.expected.json"), "w") as f:
        json.dump(EXPECTED, f, indent=1)
        f.write("\n")
    print("key:", format_key(raw))


if __name__ == "__main__":
    main()
