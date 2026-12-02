#!/usr/bin/env python3
"""Copies the UI strings the iOS app uses from the shared catalogue into the app bundle.

The catalogue is app/src/main/assets/i18n: source.json maps ids to the Ukrainian text written in the code, and
<lang>.json maps the same ids to translations. This script finds every T("…") literal in ios/PrivacyMusic/**/*.swift
and writes PrivacyMusic/Resources/i18n/<lang>.json as {ukrainian source: translation} with only those strings.

It runs as an Xcode pre-build phase and in CI. A string missing from the catalogue fails the build: add it to
source.json and translate it in every language file (the Android I18nTest checks the same thing).
"""
import glob, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
IOS = os.path.dirname(HERE)
CATALOGUE = os.path.join(IOS, "..", "app", "src", "main", "assets", "i18n")
OUT = os.path.join(IOS, "PrivacyMusic", "Resources", "i18n")
LITERAL = re.compile(r'\bT\(\s*"((?:[^"\\\n]|\\.)*)"')
ESCAPES = {"n": "\n", "t": "\t", '"': '"', "\\": "\\", "'": "'", "0": "\0"}


def unescape(s):
    return re.sub(r"\\(.)", lambda m: ESCAPES.get(m.group(1), m.group(0)), s)


def main():
    used = set()
    for path in glob.glob(os.path.join(IOS, "PrivacyMusic", "**", "*.swift"), recursive=True):
        with open(path, encoding="utf-8") as f:
            for m in LITERAL.finditer(f.read()):
                if "\\(" in m.group(1):
                    sys.exit(f"error: {path}: use {{0}} placeholders instead of \\( ) inside T(\"…\"): {m.group(1)}")
                used.add(unescape(m.group(1)))
    with open(os.path.join(CATALOGUE, "source.json"), encoding="utf-8") as f:
        source = json.load(f)
    ids = {text: key for key, text in source.items()}
    missing = sorted(s for s in used if s not in ids)
    if missing:
        sys.exit("error: strings not in the shared catalogue (app/src/main/assets/i18n/source.json):\n  " + "\n  ".join(missing))
    os.makedirs(OUT, exist_ok=True)
    langs = sorted(os.path.splitext(os.path.basename(p))[0] for p in glob.glob(os.path.join(CATALOGUE, "*.json")))
    langs = [l for l in langs if l != "source"]
    for lang in langs:
        with open(os.path.join(CATALOGUE, f"{lang}.json"), encoding="utf-8") as f:
            table = json.load(f)
        out = {s: table[ids[s]] for s in sorted(used) if ids[s] in table}
        gaps = len(used) - len(out)
        with open(os.path.join(OUT, f"{lang}.json"), "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=1, sort_keys=True)
            f.write("\n")
        if gaps:
            print(f"warning: {lang}: {gaps} strings untranslated (English or Ukrainian is shown instead)")
    print(f"i18n: {len(used)} strings x {len(langs)} languages -> {os.path.relpath(OUT, IOS)}")


if __name__ == "__main__":
    main()
