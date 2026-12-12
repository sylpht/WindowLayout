# Isolated live updater test

`prepare_overlay.py` edits only a supplied copied project. Run it from this
directory's source copy and point `--project` at a separate snapshot. It refuses
the original source and Git checkouts. All anchors are validated before it writes.

```sh
python3 Tests/live_updater/prepare_overlay.py \
  --project "$WL_TEST_COPY" --build 101 \
  --feed-url "$WL_LOCAL_SIGNED_FEED" --public-key "$WL_TEST_PUBLIC_KEY" \
  --state-dir "$WL_TEST_STATE" --show-window
```

Use `--check-only` to inspect the planned files without writing. The public key
is the base64 representation of the 32-byte Ed25519 public key. Use the local HTTP server on
127.0.0.1 with an explicit port. The overlay sets the channel to `test` so the real
updater's compiled test configuration can permit loopback HTTP. This script does
not alter the build script. The copied
builder must pass `-D WL_UPDATE_TEST` to both architecture compiles when
`WL_UPDATE_TEST=1` is selected. Build and signing remain separate operator steps.
The overlaid main entry point refuses to run a test-configured app when the
compile-time flag is missing, before creating the normal app delegate.

The overlay retains the real status-bar controller with a test-only menu. Both
its update item and the optional visible window use the production
`UpdateMenuController.shared.checkForUpdates()` entry point. The optional window
exists to make the same action accessible to UI automation when the menu-bar
icon is difficult to target.

Both test builds use `com.windowlayout.updater-test` and the display name
`WindowLayout AX Test`. Grant access separately to that test app. Normal
startup, login registration, hotkeys, display callbacks, lifecycle restore and
onboarding are skipped. Termination also skips production lifecycle and iCloud
singletons. Shared profiles and logs use only the configured state directory.
The trial's separate preferences domain forces automatic restore and iCloud off,
title storage on privacy mode, and an empty exclusion list. No Accessibility
prompt or reset is triggered by the harness.

One real `LayoutManager.saveCurrentLayout` runs 0.8 seconds after each launch.
It writes only the isolated profiles file. Results are recorded as
`launch-<build>-<pid>.json` and `result-<build>.json` in the state directory.
Results include AX trust, external-window capture count, a separate Finder AX
read, app path and PID. Window titles are omitted from profiles and results.
No window restore is invoked.

## Live proof

1. Preserve the working `/Applications/WindowLayout.app` and its TCC entry.
   Record its signature and running PID before the test.
2. Build A and B from separate snapshots, using the overlay with the same trial
   ID, feed key, state directory and current trial self-signed certificate.
   Use different build numbers and confirm reciprocal DR compatibility.
3. Before replacement, confirm A's installed path is exactly
   `/Applications/WindowLayout AX Test.app` and its existing trial grant works.
   A must record `axTrusted=true`, `externalCapturedWindows>0`, a successful
   save and `titlesPersisted=false`. A successful read of its own window alone
   is insufficient.
4. Publish only to the local signed feed. The candidate archive must carry the
   expected `WindowLayout.app` bundle name if required by the real installer.
   Do not rename signed bundle contents or rewrite its plist after signing.
5. Invoke the actual update action through the status menu or test window.
   Review the update alert, then confirm Update and Restart. Do not use a
   separate installer script as a substitute for the production entry point.
6. Read B's new result. Confirm build B, a new PID, the identical installed
   trial path, `axTrusted=true`, `externalCapturedWindows>0` and a successful
   isolated save, without changing the trial grant between A and B.
7. Confirm the working WindowLayout PID, bundle and profiles remain intact.
   Report code verification, UI handoff, actual replacement, relaunch and AX
   result separately. If any stage fails, retain its logs and stop there.

The real updater must stage and verify before replacement, wait for the exact
old process to exit and keep recovery data for an interrupted swap. A second
trial copy must not be launched concurrently. No evidence from this test proves
physical multi-monitor restoration, Spaces membership or public Gatekeeper
acceptance.
