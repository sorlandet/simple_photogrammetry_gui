# 01: Update check compares versions

**What to build:** The app offers an update only when the latest release is newer than the installed version, comparing them as version numbers rather than as text. A leading `v`/`V` and pre-release suffixes are handled, so an older or differently spelled tag never triggers the prompt. On macOS the prompt must not send people to a release without a macOS build: check the fork's releases instead, or skip the check (decide while implementing).

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Installed `v1.1.6`, latest `V1.1.5`: no prompt
- [x] Installed `v1.1.6`, latest `v1.2.0`: prompt
- [x] Tags that differ only in `v`/`V` count as equal
- [x] macOS never offers a release that has no macOS download
- [x] The request times out after a few seconds and never delays the start
- [x] Unit tests cover the comparison

**Source:** NinjaKristo/simpogramm `a0348f1` (`isNewerRelease`, 5-second timeout, with a test). Our check compares the tag strings with `!=`, and upstream's tags already mix `V1.1.5` and `v1.1.6`.

**Size:** about an hour.

## Comments

**2026-12-02, done.** Versions are compared as numbers (`isNewerRelease`), and an update is offered only when the release has a download for this system, judged by its file names (`hasDownloadFor`). So macOS stays silent until a release ships a `.dmg` or a "macos" file; no separate fork check was needed. The request times out after 5 seconds. Six unit tests use the asset names of upstream's v1.1.6 release.
