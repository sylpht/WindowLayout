## WindowLayout 1.1.3 RC4 · build 14

This prerelease is for testing. [Issue #2](https://github.com/sylpht/WindowLayout/issues/2)
remains open. We still need results from a MacBook with two external monitors.

### What changed

- Preview a saved layout and choose which windows to restore.
- See save and restore results, check Accessibility for the running copy and copy diagnostics from Help. You can review a bug report before sending it. Automatic reporting has no receiver configured in this build.
- Overdue restore attempts are spaced out after delays. A new display configuration cancels obsolete retries.
- The updater checks signed stable release information and keeps a backup when replacing an installation. The stable feed needs a signed manifest. Download this candidate manually.

### Before testing

Back up `~/Library/Application Support/WindowLayout/profiles.json` if present.
Download **WindowLayout.dmg** and **SHA256SUMS** from this release and run
`shasum -a 256 -c SHA256SUMS` in the download folder.

RC4 uses a self-signed **WindowLayout Local Release** certificate, without Apple notarization.
macOS may block first launch. Review [Apple’s guidance](https://support.apple.com/en-us/102445)
and proceed only if you trust the download. Moving from RC3's ad-hoc signature may
require granting Accessibility again. Open the installed copy in Applications.

### How to help with issue #2

1. Check **Help → Diagnostics…** for build 14 and Accessibility. If access is denied, restart the installed copy and report the status before trying to save.
2. With Stage Manager off, place one ordinary window from a different app on each physical display, on the active desktops. Save a new test layout. Move the windows, then restore manually.
3. If that works, enable automatic restore. Test app restart, sleep/wake and reconnection separately. Move the windows before each test and allow 20 seconds after the last display change.
4. Share the result and redacted diagnostics in [issue #2](https://github.com/sylpht/WindowLayout/issues/2). See the [test guide](https://github.com/sylpht/WindowLayout/blob/v1.1.3-rc.4/docs/restore-diagnostics.md) before sharing any logs.

Automated tests simulate the reported display geometry and event timing. Live window movement,
physical reconnects, Stage Manager behavior, first launch on a clean Mac, Accessibility
retention after a real upgrade, macOS 13 and Intel execution still need verification on this build.
WindowLayout does not restore Space membership or reopen closed windows.
