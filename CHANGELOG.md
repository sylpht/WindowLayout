# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.1.3-rc.6] — prepared 2026-12-13

WindowLayout 1.1.3, build 25. Please test the Stage Manager warning when
saving with the keyboard. [Issue #2](https://github.com/sylpht/WindowLayout/issues/2)
still needs verification on a MacBook with two external displays.

### Fixed
- Let the interface process queued updates while the Stage Manager warning
  is open after **⌘⇧⌥S**. This addresses a delay that may explain reports
  of a blank warning. The next shortcut waits until the dialog closes.

## [1.1.3-rc.5] — 2026-12-13

Diagnostic candidate for [issue #2](https://github.com/sylpht/WindowLayout/issues/2),
app 1.1.3, build 23. The local signature matches RC4. Apple notarization is
unavailable. Live testing on two external displays is still needed.

### Added
- Add a “Designed by sylpht” credit in Settings. Select the name to open the GitHub profile.
- Show an illustrated Accessibility guide when the running copy needs access.
  Find the active app in Finder, open System Settings and see when macOS grants
  access. The guide includes steps for an already enabled switch after an update.
- Offer **Restore Access…** from the guide. After a separate confirmation,
  WindowLayout can reset its Accessibility decision and request access again.
  macOS still requires the user’s approval. Manual instructions remain available.
- If the app is missing from Settings, choose **Not listed?** and use
  **Request Access** to ask macOS without resetting access. Manual setup and
  **Copy Path and Open Settings** remain available.
- If another copy prevented recovery, quit it and use **Check Again** in the
  same window. Resetting access still requires a fresh confirmation.
- **Help → Older App Backups…** locates verified older copies in Finder.
  The current rollback copy stays in **Last Update…**.

### Fixed
- Separate window resizing from positioning so an in-progress resize is less
  likely to undo the move. Check the resulting frame again before reporting
  success. Skip a delayed move if a drag or an unexpected frame change intervenes.
- Recheck the frame if the first read after a successful resize fails. A late
  display notification from a completed transition can no longer cancel a
  newer restore.
- Ignore small panels when matching windows. Partial restores skip ambiguous
  matches when the number of similar windows changes. Diagnostics show how many
  were skipped. Identical or hidden titles still depend on window order.
- Keep a delayed Accessibility check from starting a full restore after a
  manual selection. Clear old access warnings once the running app has access.
- Refresh the access guide on language changes. Cancel pending reset prompts
  and prevent recovery actions during an update check.
- Confirm layout deletion and warn before saving via the keyboard shortcut
  when Stage Manager is active.
- Seed a missing iCloud file on startup when sync is enabled, merging concurrent
  writes. Prefer the newest automatic snapshot when no saved layout matches.
- Reject accidental ad-hoc release signing and version downgrades. Check build
  numbers and update keys against the previous app and verify the key before
  signing a manifest.

## [1.1.3-rc.4] — 2026-12-12

Diagnostic candidate for [issue #2](https://github.com/sylpht/WindowLayout/issues/2),
app 1.1.3, build 14. Live verification with two external monitors remains open.

### Added
- Preview a layout and select which windows to restore.
- Inspect save and restore results, copy diagnostics and review a GitHub bug report.
- Check for signed stable updates and manage the backup of the previous installation.

### Changed
- Space out overdue restore retries and discard obsolete attempts after display changes.
- Check Accessibility on return to the app and show the running build in diagnostics.
- Switch from RC3's ad-hoc signature to a local self-signed certificate. macOS may
  require renewed Accessibility access. This build has no Apple notarization.

## [1.1.3-rc.3] — 2026-10-04

Diagnostic candidate `v1.1.3-rc.3` (app 1.1.3, build 7) for
[issue #2](https://github.com/sylpht/WindowLayout/issues/2). The affected
two-external-monitor setup has not been reproduced; the issue remains open.

### Fixed
- Convert AppKit display rectangles into AX coordinates using the primary display;
  new layouts identify target displays by hardware serial or UUID instead of array order.
- When a sole serial-zero model changes its UUID between connections, use an
  explicitly logged unique-model fallback. This is an inference, not proof of physical identity.
- Skip ambiguous or unavailable target displays. Legacy layouts use their original
  frame geometry only when it still maps uniquely; save a fresh layout for changed topology.
- Consume saved windows once across all processes sharing an app bundle ID and
  aggregate their restore diagnostics without repeating saved totals.
- Route the restore hotkey through the same explicit manual policy as the menu;
  manual requests remain available with Stage Manager and supersede automatic retries.
- Warn on unresolved manual placement instead of flashing success for partial restoration.
- Schedule automatic restoration after restart and system wake even when the display
  signature is unchanged; cancel pending work before sleep and on Accessibility revocation.
- Preserve local and cloud profile files when reading, validation or writing fails;
  apply local changes only after an owner-only atomic write succeeds and report errors in the UI.
- Merge the latest cloud replica for every queued write, reject stale sync results,
  and retain deletion history while sync is paused.
- Resolve competing deletions and equal persisted revisions consistently.
- Cancel pending automatic restoration when it is disabled, and reject superseded
  attempts or attempts for a different display configuration. Manual restoration remains available.
- Export the verified signed development bundle and verify the DMG payload. Packaging
  can run without installing or launching the app; offline development signing avoids
  secure-timestamp requests while Developer ID signing retains its timestamp requirement.
- Wait for the old development app to exit before replacing its installed bundle;
  stop installation if termination times out or process inspection fails.

### Validation and limitations
- 146 Swift checks and 46 shell regressions pass; the app builds for Apple Silicon
  and Intel. Shell checks cover release policy and development packaging.
- Live AX restoration, Stage Manager, restart, sleep/wake and two-external-monitor
  reconnect have not been exercised for this candidate.
- Space membership is not restored. Identical serial-zero displays remain ambiguous
  even with different connector UUIDs and after resaving. Immediate AX readback does not prove
  that the final position persisted.
- The diagnostic DMG uses ad-hoc signing and is not notarized. Existing prereleases
  and the stable Homebrew channel remain unchanged.

## [1.1.3-rc.2] — 2026-09-20

Diagnostic candidate `v1.1.3-rc.2` (app 1.1.3, build 6).
The published `v1.1.3-rc.1` tag and assets remain unchanged.

### Fixed
- Release builds now require an explicit `--tag` separate from the numeric bundle
  version and validate that the versions match. Prerelease commands retain the
  full tag and include `--prerelease --latest=false`.
- Stable Homebrew cask updates require `--update-cask`, which is rejected for
  prereleases. `--dry-run` validates the release plan before build side effects.
- Validate the cask SHA field before preserving a same-version checksum, and
  propagate cask write failures instead of reporting a successful update.
- Restore summaries count a missing baseline or post-write AX frame as one
  `immediateReadbackMissing` result, including when both reads are absent.

### Tests
- 49 Swift tests and 23 release-tooling regressions pass; release policy tests
  run locally and in CI without building or publishing a release.

## [1.1.3-rc.1] — 2026-09-19

Diagnostic pre-release for investigating [issue #2](https://github.com/sylpht/WindowLayout/issues/2).
The app bundle reports version 1.1.3, build 5. The issue is not resolved by this release.

### Added
- Capture and restore diagnostics: window counts, skipped windows, unavailable apps,
  AX window enumeration errors, and size/position setter return codes.
- Immediate frame readback with separate movement and target-match observations.
  Window titles and document paths are not included in the new log messages.
- Ordered display identities and frames, plus planned and elapsed retry timing.
- Five tests for interpreting restore outcomes, bringing the suite to 46 tests.
- A controlled reproduction guide in `docs/restore-diagnostics.md`.

### Fixed
- Restore no longer reports movement solely because it attempted an AX write;
  the movement flag requires an observed frame change greater than one point.
- Restore entry points clear the previous movement flag even when they exit early.

### Known limitations
- Immediate movement may be partial or off target, and macOS may rearrange the window later.
- This release does not add startup/wake triggers, Space assignment, stable per-window
  display identities, or coordinate-system corrections. Window matching remains unchanged.

## [1.1.2] — 2026-05-10

### Added
- **Privacy mode** — opt-in toggle "Don't save window titles" in the menu.
  When on, captured layouts store empty titles instead of (truncated) live
  ones. Restore falls back to ordinal matching within an app — slightly less
  precise for multi-window apps, but the saved profile reveals nothing about
  your documents / tabs / emails. Default off (backward-compat).
- `RELEASE.md` — step-by-step release procedure including a 30-second manual
  smoke test that catches the class of bugs unit tests miss (the actual
  capture-and-restore path on real windows).

### Changed
- Swift 6 future-proofing: `nonisolated(unsafe)` on singleton statics
  (`iCloudSync.shared`, `LayoutManager.shared`, `HotKeyManager.shared`,
  `iCloudSync.dateFormatter`). No runtime impact; would be hard errors
  in Swift 6 strict-concurrency mode

### Fixed
- Chinese localisation: replaced 2 western-punctuation slips with proper
  fullwidth characters (`,` → `，`, `:` → `：`); rephrased "无运行中" to
  "暂无运行的应用" (less telegraphic)

### Community
- README now has a prominent "Found a bug? Tell me." block under the hero
  with examples of monitor configurations the maintainer can't test alone
- Friendlier issue templates with optional fields and "partial reports beat
  no reports" wording
- GitHub Discussions enabled; pinned issue #1 invites feedback explicitly

## [1.1.1] — 2026-05-09

### Fixed
- `flashIconSuccess` race — rapid back-to-back flashes (save+restore in <0.7s)
  could leave the menu bar icon stuck on the checkmark; now uses a generation
  counter so only the latest scheduled revert fires
- `revealSyncFolder` silently failed when the iCloud folder didn't exist
  (sync just disabled / folder manually deleted) — now creates on demand so
  Finder always opens
- Menu-click save / restore now flash the icon for visual feedback (was
  inconsistent with the hotkey path which already did)
- `saveCurrentLayout` refuses to save layouts with zero captured windows
  (AX denied or all apps excluded) — surfaces a clear alert instead of
  silently creating a non-restorable profile
- Hotkey ⌘⇧⌥S no longer flashes "success" on empty capture
- AutoRestore now triggers on display **signature** change, not just count
  change — hot-swapping one external monitor for another (count unchanged)
  was previously missed
- iCloud file deleted externally (Finder / another Mac) now triggers a
  re-push of local state instead of leaving other Macs stranded with empty data
- `make_release.sh` no longer corrupts the homebrew cask SHA on dev rebuilds —
  the cask only updates when CFBundleShortVersionString actually bumps
- CI workflow: macos-15 runner + match release signing (Hardened Runtime
  + entitlements + strict verify) so signing regressions surface in CI
- **Long window titles (>64 chars) now restore correctly** — earlier privacy fix
  truncated titles at save time but `apply()` compared against full live titles,
  causing silent restore failures for documents/tabs with long names
- `suggestedNameForNewLayout` is now gap-aware — deleting a middle layout (e.g.
  "Layout 2" out of [1,2,3]) no longer suggests a colliding name on next save
- `apply()` skips silently when Accessibility is denied + new
  `lastApplyMovedWindows` flag — restore paths only flash success when something
  actually moved, was previously misleading on revoked AX
- Onboarding window: `Esc` closes; observer leak fixed (each language switch
  no longer leaves a dead observer in NotificationCenter)
- `applicationWillTerminate` drains the iCloud push queue with a sync barrier —
  save → quit no longer loses the push if the closure hadn't run yet
- `captureAutoSnapshot` skips when Stage Manager is active (would have captured
  off-screen sidebar positions); manual Save warns + asks confirmation

## [1.1.0] — 2026-04-25

### Added
- **Stage Manager awareness** — auto-restore is skipped when Stage Manager is active
  (the OS would just rearrange windows on top of our restore). Menu bar shows a warning
  row when Stage Manager is on. Manual restore still works
- **More-stable display fingerprinting** — signature now includes vendor + model + serial
  per display (was just serial + model + position). Position no longer included →
  rotating monitors in System Settings doesn't orphan your layouts. Built-in displays
  (which often report all-zero IDs) get a stable `builtin:WxH` marker
- **Backward-compat profile lookup** — v1.0 layouts saved under the old signature
  format are still found via `DisplayConfiguration.matchingSignatures` (canonical + legacy)
- **iCloud sync** — your saved layouts now follow you between Macs via
  `~/Library/Mobile Documents/com~apple~CloudDocs/WindowLayout/`. No
  Apple Developer Program or entitlements required; macOS handles the
  upload. Toggle in the menu bar
- Tombstone-based delete propagation — deleting a layout on one Mac removes
  it from the other within seconds. Tombstones garbage-collected after 30 days
- Conflict resolution: same-id profiles merge by `capturedAt`; tombstones win
- Auto-snapshot before display disconnect — saves the current layout to a hidden
  backup so reconnecting restores it even if you never pressed Save
- Retry auto-restore at 2.5 s / 6 s / 14 s to catch apps that are still launching
- Global hotkeys: ⌘⇧⌥S save, ⌘⇧⌥R restore (via Carbon `RegisterEventHotKey`)
- Status bar icon flashes a checkmark after save/restore as visual confirmation
- Per-app exclusions — "Excluded Apps" submenu with toggle per running app
- File log at `~/Library/Logs/WindowLayout/WindowLayout.log` for troubleshooting
- Accessibility permission polling — menu reflects grant/revoke without restart
- Universal binary (arm64 + x86_64) — runs on both Apple Silicon and Intel
- `make_dmg.sh` — one-command `.dmg` builder with drag-to-Applications UX

### Changed
- `LayoutProfile.isAutoSnapshot` added (optional, backwards-compatible)
- `LayoutProfile.deletedAt` added for sync tombstones (optional, backwards-compatible)
- `profilesForCurrentSetup()` now hides auto-snapshots and tombstones from the UI;
  `autoRestore()` still falls back to auto-snapshots
- `deleteProfile` writes a tombstone when iCloud sync is on; hard-deletes when off

### Fixed
- Compile warning in `Log.swift` (unused `try?` result)
- `kickPush()` was pushing local state BEFORE merging remote — a fresh Mac with empty
  layouts could overwrite an iCloud file already populated by another Mac. Now pulls
  and merges first, then pushes the merged result
- Renames now propagate via iCloud — added `LayoutProfile.modifiedAt`, used as merge
  tie-break alongside `capturedAt`. Previously a rename on one Mac was lost when the
  other Mac's identical-time copy won the merge
- Tombstones (deletion markers for sync) are purged when iCloud sync is turned off,
  so they don't accumulate forever in local storage
- Race on `iCloudSync.lastSyncedAt` (written from file-coordinator queue, read from
  main thread for menu) — now guarded by `NSLock`
- Corrupt iCloud `profiles.json` now logs an explicit error instead of silently failing
- App version now sourced from `Info.plist` instead of being hardcoded to "1.0" in logs
- Window-matching collision: two windows with identical titles (e.g. two "New Tab")
  no longer both restored to the same position — each snapshot consumed at most once
- Removed random index fallback in `apply()` — windows with no title match are now
  left in place instead of being moved to a pseudo-random snapshot
- Window-to-screen assignment uses the window's center point, not the first intersecting
  screen — fixes straddling-window snapshots being assigned non-deterministically
- `Geometry.clamp` pulls off-screen / oversized restored windows back into visible bounds
- `setFrame` now sets size BEFORE position — avoids macOS clamping the position to keep
  the old (larger) size on-screen
- iCloud JSON now compact (not pretty-printed) — smaller diffs, faster sync
- `accommodatePresentedItemDeletion` implemented — external deletion of the iCloud
  file triggers a re-merge instead of being silently ignored
- `NSFileCoordinator.removeFilePresenter` called on app termination and when sync is
  disabled — no more dangling registrations in the process-wide presenter registry
- `autoRestore()` now filters out tombstones — a deleted profile would otherwise out-rank
  a real one (newer `capturedAt`) and silently make autoRestore a no-op
- Date encoding now includes fractional seconds — two renames within the same second
  no longer tie at merge time (the `>=` tie-break used to leave a permanent divergence
  between Macs). Decoder accepts both new fractional and legacy plain-second formats
- `saveToDisk()` push to iCloud now runs on a background queue — large or slow iCloud
  writes no longer freeze the menu bar UI when saving a layout
- `RegisterEventHotKey` failures (e.g. another app holds ⌘⇧⌥S) are now logged instead
  of silently dropped
- Onboarding window footer reads version from `Info.plist` (was hardcoded "v1.0")

### Fixed (runtime smoke audit)
- **Privacy: window titles truncated to 64 chars before persisting.** Window titles
  often contain confidential data (email subjects, document paths, browser tab titles,
  Slack channel names). 64 chars is enough to disambiguate sibling windows but too short
  to leak full subject lines
- **Privacy: `profiles.json` now written with mode 600** (was default 644 = world-readable).
  Other local user-level processes can no longer enumerate your window history. Applied
  in iCloud `mergeAndPush`, iCloud `push`, local `saveToDisk`, local `saveLocalOnly`
- **Log rotation** at 1 MB — keeps one `.log.1` backup, then overwrites. Previously the
  log grew unbounded
- **DoS guard**: refuses to parse iCloud files larger than 5 MB. A normal user has at
  most a few KB; a 100k-profile pathological file would consume ~16 MB RAM and ~0.5s CPU
- Verified at runtime: writing arbitrary JSON to the iCloud file triggers
  `presentedItemDidChange` → `mergeRemoteIntoLocal` → push-back when local contributed
  (the R5 fix actually fires on a real file change, not just in tests)

### Fixed (post-audit round 5)
- **Lost-update bug under concurrent two-Mac saves.** `saveToDisk()` was doing a blind
  push (write without read-merge), so if Mac A and Mac B saved different new profiles
  in the same window, whoever's push landed second in iCloud overwrote the other's
  contribution. Mac A's data survived locally on Mac A but was missing from iCloud
  (and from Mac B) until the next user-initiated save. Fix: new `iCloudSync.mergeAndPush`
  does the read-merge-write atomically inside a single `NSFileCoordinator.coordinate(writingItemAt:)`
  block — the file system serialises writes across all coordinator clients (this process,
  finderd, other Macs), guaranteeing no other writer can race against us mid-merge.
- `mergeRemoteIntoLocal()` now pushes back when local contributed items the remote
  didn't have (catches the symmetric race triggered by an external file change).
- New stress test: A and B both add a profile from a shared base concurrently — both
  profiles survive in iCloud after the dust settles (would have failed on previous build).

### Fixed (post-audit round 4)
- **Concurrent push race**: `saveToDisk()` was dispatching pushes onto the global
  `.utility` queue (concurrent), so two rapid saves could be reordered — an older
  snapshot could overwrite a newer one in iCloud. Now uses `iCloudSync.syncDispatchQueue`
  (serial), guaranteeing FIFO push order. New stress test: 20 rapid saves all land
- `kickPush()` was running NSFileCoordinator coordinated writes synchronously on the
  main thread when sync was first toggled on — could freeze the menu bar on slow iCloud.
  Now pushes async on the serial queue after the merge
- Test storage dirs (`/tmp/WindowLayoutTest-*`) are now tracked and cleaned up alongside
  the sync sandboxes — previously `tempStorageURL()` leaked one dir per test invocation

### Fixed (post-audit round 3)
- Auto-snapshot dedup: a v1.0↔v1.1 downgrade/upgrade round-trip could leave both a
  legacy- and canonical-signature auto-snapshot for the same display setup. The newer
  one now removes its sibling
- Stage Manager detection switched from `UserDefaults(suiteName:)` to
  `CFPreferencesCopyAppValue` — the suite-name approach silently returned nil on some
  macOS versions for the `com.apple.WindowManager` system pref domain
- Auto-restore menu toggle is now disabled (greyed) and shown OFF when Stage Manager
  is active — previously the toggle showed ON while a warning row beneath it said
  auto-restore was being skipped
- `matchingSignatures` now deduplicates when canonical and legacy formats are equal
- Two-Mac integration tests no longer use blind `Thread.sleep` after async pushes —
  `waitForFile` and `waitForFileMtime` poll the iCloud file with a 2s deadline,
  eliminating CI flakiness on slow runners
- Test temp folders (`WindowLayoutSync-*`) are now cleaned up at the end of the
  test run instead of accumulating in `/tmp`

### Tests
- 31 unit + integration tests (was 10 in v1.0) including:
  - Two-Mac sync simulation: push → pull, A renames → B sees, A deletes → B's tombstone, simultaneous-rename race
  - Display signature backward compat (v1.0 legacy match)
  - iCloud date encoder/decoder fractional-second round-trip + legacy parse
  - Geometry clamp for off-screen and oversized restored frames
  - Tombstone garbage collection at 30-day cutoff

## [1.0.0] — 2026-04-19

First release.

### Added
- Save and restore window layouts per display configuration
- Multiple named profiles per monitor setup
- Auto-restore when the same monitors reconnect
- Launch at Login toggle (`SMAppService`)
- Localization: English, Русский, 中文
- Live language switcher in the Welcome window and status bar menu
- Welcome window with real-time Accessibility permission status
- Custom app icon
- Stable code signing with Apple Development identity (permission persists across rebuilds)
- 10 unit tests covering plurals, Codable round-trip, geometry, persistence

### Fixed
- Skip fullscreen and minimized windows in capture/restore
- Built-in vs external display detection using `CGDisplayIsBuiltin` instead of `NSScreen` identity
- Menu refreshes when opened (relative timestamps always accurate)
