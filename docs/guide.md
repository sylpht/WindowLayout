# WindowLayout guide

[English](../README.md) · [Русский](../README.ru.md) · [简体中文](../README.zh-CN.md)

## Which version do I have?

**1.1.2** is the stable download. **1.1.3 RC4 (build 14)** is a public test release. **1.1.3 (build 18)** is an unreleased development preview. The screenshots in the README show its design. In RC4 and later, check **Help → Diagnostics…** for the build number.

## Install a test release

Download `WindowLayout.dmg` and `SHA256SUMS` from the [same RC4 release](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.3-rc.4).
In the download folder, run `shasum -a 256 -c SHA256SUMS` and check that the disk image passes.
Back up `~/Library/Application Support/WindowLayout/profiles.json` if it exists.
RC4 uses a local self-signed certificate. The stable DMG and RC4 lack Apple notarization.
[Review Apple's guidance](https://support.apple.com/en-us/102445) before opening the app.
Install the app in Applications, then grant [Accessibility](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac) only to a copy you trust.

## In-app updates

The update workflow is available starting with 1.1.3 RC4. The stable 1.1.2 build uses manual updates or Homebrew. The **Update…** menu
checks the latest stable GitHub release only. Until that release includes
signed update information, download candidates from [Releases](https://github.com/sylpht/WindowLayout/releases).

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

## Access after an update

In **1.1.2 and RC4**, use **Enable Accessibility Access →** in the menu bar
when access is missing. In System Settings, grant access to the installed copy
you trust. Reopen the menu to check for **Save New Layout…**. In RC4, you can
also check **Help → Diagnostics…** for the running copy’s access status.

### Preview of the recovery guide in build 18

These controls are still in development. In build 18, choose **Set Up Accessibility…** from
the menu bar. The same guide appears after an update if the running app
lacks access. **Show in Finder** appears in the manual steps and after opening
Settings to help locate that copy. If it is running from a
disk image, copy it to Applications, quit the temporary copy and open the
installed one before continuing.

1. Choose **Open Settings** and enable WindowLayout. If it is missing,
   use **+** to add the app shown in Finder where this option is available.
2. If the switch is already on and access is still missing, choose
   **Already enabled?**, then **Restore Access…** to review the
   confirmation or **Manual Steps** to follow the illustrated guide.
3. **Reset and Request Again** asks macOS to forget the Accessibility decision
   for **all copies with the ID `com.windowlayout.app` in your account**.
   Only confirm if you are ready to grant access again. Other permissions and
   saved layouts are unchanged. The automatic option requires a single running
   copy named `WindowLayout.app` directly in `/Applications` or `$HOME/Applications`.
4. Approve the new request in macOS. If no prompt appears, choose **Open
   Settings**. If WindowLayout is missing after the reset, choose **Not listed?**
   in the guide. Opening Settings from the waiting screen also reveals this help.
5. On systems with a **+** button, choose **Copy Path and Open Settings**.
   This replaces the clipboard with the full path to the running copy. Click **+**,
   press **⇧⌘G**, paste with **⌘V**, press **Return**, then choose **Open**
   and allow access. You can also locate the app in **Finder** without copying.
   If there is no **+**, approve the WindowLayout request in macOS.

The guide checks the running app’s actual access when you return. If needed,
quit and reopen the installed app, then check **Help → Diagnostics…**.

The app uses a [scoped macOS reset](https://developer.apple.com/documentation/xcode/resetting-access-to-protected-resources-in-macos)
only after confirmation. The command can fail or the system prompt may be
suppressed. There is no automatic retry or wider reset. For manual recovery
on systems with **−** and **+** controls, select only WindowLayout in the
Accessibility list, remove its entry and add the installed copy again.

## Menu and shortcuts

Use **⌘⇧⌥S** to save the current arrangement with an automatic name. Use **⌘⇧⌥R** to request the most recent layout for the connected displays. To restore a specific layout, choose its name from the menu.

In **RC4**, open **Preview and Select Windows…**, choose a saved layout
from the submenu, check the windows you want to move and click **Restore Selected**.

Hold a modifier while the menu is open to change the action on a saved layout.
- Hold **⌥** to delete a layout.
- Hold **⌘** to rename a layout.

In the **build 18 preview**, hold **⇧** to preview a specific layout. Click
a window in the diagram or press Space on a selected row to toggle it.
Only **Restore** applies the selection. **Settings…** groups language, launch
at login, iCloud sync, title privacy, app exclusions and global keyboard shortcuts.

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
  ├ StatusBarController   Menu bar actions
  ├ PreviewWindowController   Display diagram and selective restoration
  ├ OnboardingWindowController  First-run welcome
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
build may require renewed permission. [RELEASE.md](../RELEASE.md) describes how
to compare signing requirements and verify live access after an update.
