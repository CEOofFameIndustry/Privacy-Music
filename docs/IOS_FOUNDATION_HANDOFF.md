# iOS foundation handoff (Privacy Music)

Status: **Block A in progress** (initial checkpoint recorded).

## A. Repository state (initial checkpoint)

- Baseline commit: `904200491e67df141664528d45c79f695b7779a9` (main, "IDE settings", 2026-12-11).
- Working branch: `ios/foundation-block-a` (not merged, not released).
- Uncommitted user work at start: none (clean clone).
- Repo instructions: no CLAUDE.md / AGENTS.md. iOS build rules live in `ios/project.yml` and `.github/workflows/ios.yml`.
- Toolchain here: Linux x86_64, **no Swift, no Xcode, no simulator**. Only `python3 ios/scripts/sync_i18n.py` can run.
  Compilation and XCTest are therefore **unverified** until run on macOS (CI `ios.yml` or a Mac).
- CI: `ios.yml` pins Xcode 16.4 on `macos-15`; runs on push to main and on pull requests touching `ios/**`.
- Existing iOS tests: `BackupTests`, `LinkAndShareTests`, `LiveActivityTests`, `YouTubeMusicLiveTests` (live network).
  No player / resolver tests existed.
