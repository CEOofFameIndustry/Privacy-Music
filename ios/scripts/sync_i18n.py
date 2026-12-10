#!/usr/bin/env python3
"""Copies the UI strings iOS uses from the shared and iOS-specific catalogues into the app bundle.

The catalogue is app/src/main/assets/i18n: source.json maps ids to the Ukrainian text written in the code, and
<lang>.json maps the same ids to translations. This script finds every T("…") literal in ios/PrivacyMusic/**/*.swift
and writes PrivacyMusic/Resources/i18n/<lang>.json as {ukrainian source: translation} with only those strings.

It runs as an Xcode pre-build phase and in CI. Add new iOS-only strings to i18n-extra.json with all
supported translations. Existing shared strings keep their shared translations and fallback behavior.
"""
import glob, json, os, re, sys
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
IOS = os.path.dirname(HERE)
CATALOGUE = os.path.join(IOS, "..", "app", "src", "main", "assets", "i18n")
OUT = os.path.join(IOS, "PrivacyMusic", "Resources", "i18n")
EXTRA = os.path.join(IOS, "i18n-extra.json")
LITERAL = re.compile(r'\bT\(\s*"((?:[^"\\\n]|\\.)*)"')
PLACEHOLDER = re.compile(r"\{\d+\}")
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
    with open(EXTRA, encoding="utf-8") as f:
        extra = json.load(f)
    missing = sorted(used - ids.keys() - extra.keys())
    if missing:
        sys.exit("error: strings not in the shared or iOS catalogues:\n  " + "\n  ".join(missing))
    langs = sorted(os.path.splitext(os.path.basename(p))[0] for p in glob.glob(os.path.join(CATALOGUE, "*.json")))
    langs = [l for l in langs if l != "source"]
    ios_strings = sorted(used - ids.keys())
    for text in ios_strings:
        translations = extra[text]
        for lang in langs:
            translation = translations.get(lang) if isinstance(translations, dict) else None
            if not isinstance(translation, str) or not translation.strip():
                sys.exit(f"error: i18n-extra.json: missing {lang} translation for {text!r}")
            if Counter(PLACEHOLDER.findall(translation)) != Counter(PLACEHOLDER.findall(text)):
                sys.exit(f"error: i18n-extra.json: invalid {lang} placeholders for {text!r}")
    os.makedirs(OUT, exist_ok=True)
    for lang in langs:
        with open(os.path.join(CATALOGUE, f"{lang}.json"), encoding="utf-8") as f:
            table = json.load(f)
        out = {s: table[ids[s]] for s in sorted(used) if s in ids and ids[s] in table}
        out.update({s: extra[s][lang] for s in ios_strings})
        gaps = len(used) - len(out)
        with open(os.path.join(OUT, f"{lang}.json"), "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=1, sort_keys=True)
            f.write("\n")
        if gaps:
            print(f"warning: {lang}: {gaps} strings untranslated (English or Ukrainian is shown instead)")
    print(f"i18n: {len(used)} strings x {len(langs)} languages -> {os.path.relpath(OUT, IOS)}")


if __name__ == "__main__":
    main()
