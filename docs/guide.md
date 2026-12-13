# WindowLayout guide

[English](../README.md) · [Русский](../README.ru.md) · [简体中文](../README.zh-CN.md)

## Which version do I have?

**1.1.2** is the stable download. [1.1.3 RC5 (build 23)](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.3-rc.5) is a public test release. The following test instructions target **1.1.3 RC6 (build 25)**. The screenshots show build 18. In RC4 and later, check **Help → Diagnostics…** for the build number.

## Install a test release

When RC6 appears in [Releases](https://github.com/sylpht/WindowLayout/releases), download `WindowLayout.dmg` and `SHA256SUMS` from the same RC6 entry.
In the download folder, run `shasum -a 256 -c SHA256SUMS` and check that the disk image passes.
Back up `~/Library/Application Support/WindowLayout/profiles.json` if it exists.
RC4, RC5 and RC6 use the same local self-signed certificate. These candidates and the stable DMG lack Apple notarization.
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
Its **More…** menu (**…** in RC5 and RC6) can restore the previous build or move
its backup to the Trash. Both actions ask for confirmation.

In RC5 and RC6, **Help → Older App Backups…** can show verified older copies
in Finder. This leaves your current rollback copy in place. The app never
launches or deletes a copy from this list.

## Access after an update

In **1.1.2 and RC4**, use **Enable Accessibility Access →** in the menu bar
when access is missing. In System Settings, grant access to the installed copy
you trust. Reopen the menu to check for **Save New Layout…**. In RC4, you can
also check **Help → Diagnostics…** for the running copy’s access status.

### Accessibility recovery in RC5 and RC6

Choose **Set Up Accessibility…** from
the menu bar. The same guide appears after an update if the running app
lacks access. **Show in Finder** appears in the manual steps and after opening
Settings to help locate that copy. If it is running from a
disk image, copy it to Applications, quit the temporary copy and open the
installed one before continuing.

1. Choose **Open Settings** and enable WindowLayout. If the installed copy
   is missing, return to the guide and choose **Not listed?**. Choose
   **Request Access** to ask macOS for permission without resetting its
   existing decision. Approve the request if macOS shows it. You can also
   add the running app manually using step 5.
2. If the switch is already on and access is still missing, choose
   **Already enabled?**, then **Restore Access…** to review the
   confirmation or **Manual Steps** to follow the illustrated guide.
3. **Reset and Request Again** asks macOS to forget the Accessibility decision
   for **all copies with the ID `com.windowlayout.app` in your account**.
   Only confirm if you are ready to grant access again. Other permissions and
   saved layouts are unchanged. The automatic option requires a single running
   copy named `WindowLayout.app` directly in `/Applications` or `$HOME/Applications`.
   If another copy is running, quit it and click **Check Again**. This only
   checks eligibility. A reset still requires a new confirmation.
4. Approve the new request in macOS. If no prompt appears, choose **Open
   Settings**. If WindowLayout is missing after the reset, choose **Not listed?**
   in the guide. Opening Settings from the waiting screen also reveals this help.
5. On systems with a **+** button, choose **Copy Path and Open Settings**.
   This replaces the clipboard with the full path to the running copy. Click **+**,
   press **⇧⌘G**, paste with **⌘V**, press **Return**, then choose **Open**
   and allow access. You can also locate the app in **Finder** without copying.
   If there is no **+**, use **Request Access** during initial setup.
   After a reset, WindowLayout has already requested access. Check for a
   macOS prompt before trying anything else.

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

### RC5 and RC6 controls

Open **Settings…** for language, launch at login,
iCloud sync, title privacy, app exclusions and a list of global keyboard shortcuts.
**Preview and Select Windows…** opens your only saved layout directly or lets you
pick one. Click a window in the diagram or press Space on a selected row to toggle
it. Only **Restore** applies the selection.

If both size and position need to change, WindowLayout allows time for the
resize before moving the window. It checks positions and sizes again before
reporting the result. A drag during this interval can skip pending moves.
Open the result in the menu to see which checks were inconclusive.

Windows with identical or hidden titles are matched in order. If the number
of similar windows changes, a partial restore can skip ambiguous matches.
Open the last result in the menu for details. If the order alone changes,
WindowLayout cannot reliably tell those windows apart. Windows with a width
or height of 50 points or less are skipped during both capture and restore.
WindowLayout does not save or restore Spaces membership.

With Stage Manager active, automatic restoration pauses. Both the menu and
the save shortcut ask for confirmation before saving.

To check the RC6 warning, press **⌘⇧⌥S** with Stage Manager on. The text and
buttons should appear immediately. Choose **Cancel** to leave your layouts
unchanged. If the dialog looks blank, note the time and which app was in
front. Taking a screenshot can change what you see. A description is enough.

Hold a modifier while the menu is open to change the action on a saved layout.
- Hold **⇧** → preview a specific layout
- Hold **⌥** → click a layout to review and confirm deletion, which can sync to your other Macs
- Hold **⌘** → each layout row becomes a rename action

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
  ├ SettingsWindowController  Settings and keyboard shortcuts
  ├ PreviewWindowController   Display diagram and selective restoration
  ├ OnboardingWindowController  First-run welcome
  ├ AccessGuide           Accessibility setup and recovery after updates
  ├ AccessRecovery        Confirmed, app-specific permission reset and prompt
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
