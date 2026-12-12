# WindowLayout

> Save and restore macOS window arrangements when you (dis)connect external displays.

[![CI](https://github.com/sylpht/WindowLayout/actions/workflows/ci.yml/badge.svg)](https://github.com/sylpht/WindowLayout/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black.svg)](#)

macOS has never remembered where your windows were when you reconnect your monitor.
WindowLayout fixes this in the menu bar — pure AppKit, universal binary, no Electron.

![Welcome window](docs/welcome.png)

> ## 🐛 Found a bug? Tell me.
>
> WindowLayout is solo-maintained and the most useful feedback I can get is
> **a real user hitting a real problem**. If something doesn't work the way
> you expect — even small things — please [open an issue](../../issues/new/choose).
> Partial reports beat no reports. No judgement on the quality of the writeup.
>
> Especially valuable: monitor configurations I can't test myself
> (Sidecar, AirPlay, mirrored displays, ultrawides, vertical orientation,
> 3+ external monitors, etc.).

## In-app updates

The features below describe the current source and RC4. The **Update…** menu
checks the latest stable GitHub release only. Until that release includes
signed update information, download candidates from [Releases](../../releases).

On builds with the release update key, choose **Update…** from the menu. Confirm
the version to download, then WindowLayout verifies the signed release and
restarts into it. Install the first copy in Applications. Builds without the
release update key can still be replaced manually.

When a newer copy starts from outside Applications and finds an older
`/Applications/WindowLayout.app`, choose **Replace and Open** to update that
installation. WindowLayout keeps your layouts and a copy of the old app.
If macOS opens the already-running copy instead, quit it and open the new
one again. You can also drag the new app into Applications and confirm
**Replace** in Finder. macOS may ask for Accessibility access again.

After **Replace and Open** or an in-app update that creates a backup, the
**Last Update…** panel shows Accessibility status for the running copy.
Its **More…** menu can restore the previous build or move its backup to the
Trash. Both actions ask for confirmation.

## Features

- **Save and restore** window positions with one click
- **Preview saved layouts** on a monitor diagram and choose which windows to restore
- **Auto-restore** after restart, system wake or monitor reconnection (when enabled)
- **Multiple named layouts** per display setup — "Work", "Focus", "Weekend"
- **Launch at Login** — runs silently in the menu bar
- **Localized** — English, Русский, 中文 (with live switcher)
- **Native** — AppKit, no frameworks bundled, universal arm64+x86_64
- **iCloud sync** — saved layouts follow you across all your Macs (no Developer Program needed)
- **Stage Manager aware** — auto-restore pauses gracefully when Stage Manager is on
- **Smart** — skips fullscreen/minimized windows, handles display reshuffling

## Install

For the stable version, use [GitHub Releases](../../releases/latest) or Homebrew.

```bash
brew install --cask sylpht/tap/windowlayout
```

For an experimental build, choose the specific [prerelease](../../releases).
Download `WindowLayout.dmg` and `SHA256SUMS` from the same release. Run
`shasum -a 256 -c SHA256SUMS` in the download folder. Back up existing layouts
before testing. Open the disk image and copy WindowLayout to Applications.

RC4 uses a local self-signed certificate and has no Apple notarization.
macOS may block the first launch. Check the source and follow
[Apple’s guidance](https://support.apple.com/en-us/102445) only if you trust the app.
Grant [Accessibility access](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac)
to the installed copy. A change from an older signature may require renewed
permission. Check **Help → Diagnostics…** for the build and access status.

## Usage

1. Arrange your windows however you like them
2. Menu bar icon → **Save New Layout…**, give it a name
3. Move the windows and select the saved layout to test manual restore.
4. Enable **Automatic window restore** to try restoring on reconnect with Stage Manager off.

WindowLayout works with existing windows. It does not reopen apps or save or
change Space membership. For a reproducible test on physical displays, see
[Restore diagnostics](docs/restore-diagnostics.md).

Keyboard hints inside the menu:
- Hold **⌥** → each layout row becomes a delete action
- Hold **⌘** → each layout row becomes a rename action

## Why?

Windows has had this natively since Windows 11. macOS still cannot remember window
positions across monitor disconnects (verified through Ventura, Sonoma, Sequoia).
840+ "me too" clicks on [one Apple Community thread](https://discussions.apple.com/thread/253718328)
agree. This is the fix.

## Development

### Build
```bash
./build.sh --no-install   # build and sign locally without replacing the installed app
```

### Tests
```bash
./run_tests.sh
bash Tests/onboarding_permission.sh
```

### Project structure
```
WindowLayout/             Source files
  ├ main.swift            Entry point
  ├ AppDelegate.swift     Lifecycle + monitor observer
  ├ StatusBarController   Menu bar menu
  ├ OnboardingWindowCtrl  First-run welcome
  ├ LayoutManager         Save / restore / persist
  ├ DisplayProfile        Monitor fingerprinting
  ├ WindowSnapshot        Data models
  ├ Geometry              Pure math (testable)
  └ Localization          EN / RU / ZH strings
Tests/                    Unit tests
build.sh                  Build + sign + install
run_tests.sh              Compile + run tests
```

### Code signing

For local development, select an existing Apple Development identity explicitly.
Run `security find-identity -v -p codesigning` to find its name or SHA-1 fingerprint,
then build without installing or launching the app.

```bash
WL_SIGN_IDENTITY="Apple Development: Your Name (CERTIFICATE_ID)" ./build.sh --no-install
```

You can also set `WL_SIGN_IDENTITY` in the gitignored `.signing.local` file. An
explicit environment value takes precedence. Reusing a certificate and compatible
designated requirement lets macOS recognize rebuilt code as the same app. Live
Accessibility access after an update still needs verification.

Without a configured identity, `build.sh` uses ad-hoc signing. A replacement
build may require renewed permission. [RELEASE.md](RELEASE.md) describes how
to compare signing requirements and verify live access after an update.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Small PRs welcome — bug fixes, new
translations, reliability improvements.

## License

MIT — see [LICENSE](LICENSE).
