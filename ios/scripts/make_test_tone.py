#!/usr/bin/env python3
"""Generates the bundled test track: a 4-second C-major chord (pure sine waves, made here, no samples or recordings).

Usage: python3 ios/scripts/make_test_tone.py [output.wav]
Default output: ios/PrivacyMusic/Resources/TestTone.wav. The output is deterministic, so re-running it gives the same file.
"""
import math, os, struct, sys, wave

RATE = 22050
SECONDS = 4.0
NOTES = [261.63, 329.63, 392.00, 523.25]  # C4 E4 G4 C5


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "PrivacyMusic", "Resources", "TestTone.wav")
    n = int(RATE * SECONDS)
    frames = bytearray()
    for i in range(n):
        t = i / RATE
        # Soft attack and a long release so it does not click.
        env = min(1.0, t / 0.05) * min(1.0, (SECONDS - t) / 1.5)
        s = sum(math.sin(2 * math.pi * f * t) * (0.6 if k else 1.0) for k, f in enumerate(NOTES)) / len(NOTES)
        frames += struct.pack("<h", int(max(-1.0, min(1.0, s * env * 0.5)) * 32767))
    with wave.open(out, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(bytes(frames))
    print(f"wrote {os.path.normpath(out)} ({SECONDS:.0f} s, {RATE} Hz mono)")


if __name__ == "__main__":
    main()
