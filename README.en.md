# AI Quota (TokenTool)

A lightweight macOS menu bar app that shows your remaining AI quotas at a glance for **Qoder**, **WorkBuddy**, **Codex**, **Claude Code**, and **Trae**.

- No Dock icon, no background window; click the menu bar item or press `⌥⇧T` to toggle the panel.
- Three densities (Full / Simple / Minimal), three menu bar styles (Numbers / Compact / Bars), drag-to-reorder cards.
- Low-balance, exhaust-before-reset, usage-spike alerts plus daily claim / reset reminders; all data stays on this Mac.
- Built-in updater: downloads the DMG matching your chip, verifies `SHA256SUMS` against an **Ed25519** signature (`SHA256SUMS.sig`) using the public key embedded in the app, then installs and relaunches.
- Desktop widget (WidgetKit) and Shortcuts / CLI entry points:
  - `TokenTool --status` prints the cached quota snapshot as JSON.
  - `open "tokentool://show"` / `open "tokentool://refresh"`.
  - Settings live in a dedicated window (`⌘,`).
- **Chinese / English UI**: pick Follow System / Simplified Chinese / English under Settings → Interface → Language. The app restarts to apply every string (408 embedded translations, untranslated keys fall back to Chinese); history and cache are preserved.

## Build & test

```sh
./build.sh      # universal + arm64 + x86_64 .app bundles (includes the widget extension)
./test.sh       # Swift + Python regression suite (no Xcode required)
swift build     # SwiftPM package build (add --disable-sandbox inside restricted sandboxes)
swift test      # XCTest via SwiftPM (requires Xcode toolchain)
```

Release packaging: `./package.sh` produces six installers, `SHA256SUMS` and `SHA256SUMS.sig`.

## Docs

Full Chinese documentation: [README.md](README.md). Changelog: [CHANGELOG.md](CHANGELOG.md).
License: MIT.
