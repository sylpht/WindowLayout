## WindowLayout 1.1.3 RC5 · build 23

Please try RC5 if a window returns to the wrong size or stops just above its saved position. We especially need results from a MacBook with two external displays for [issue #2](https://github.com/sylpht/WindowLayout/issues/2).

### What changed since RC4

- WindowLayout gives windows time to resize before moving them. It rechecks the frame if the first read after a resize fails. A late notification from a previous display change no longer interrupts a new restore.
- Select individual windows in the redesigned preview. Small utility panels no longer shift the selection. If the number of similar windows changes, WindowLayout can skip uncertain matches. A delayed permission check no longer starts a full restore over a manual selection.
- The menu shows whether the running copy has Accessibility access. The guide helps you locate the app when the switch is already on or the app is missing from System Settings.
- Settings now includes a “Designed by sylpht” credit. Click the name to open the GitHub profile.
- Review a layout before deleting it. Find verified older backups in **Help → Older App Backups…**. When there is no manual layout for these displays, WindowLayout picks the newest matching automatic snapshot.

### Before you install

1. Back up `~/Library/Application Support/WindowLayout/profiles.json` if it exists. The in-app updater follows stable releases. Download **WindowLayout.dmg** and **SHA256SUMS** from this prerelease into the same folder.
2. In that folder, run `shasum -a 256 -c SHA256SUMS`. Continue only if the result is `WindowLayout.dmg: OK`.
3. RC5 uses the same local self-signed certificate as RC4 and has no Apple notarization. macOS may block the first launch. Review [Apple’s guidance](https://support.apple.com/en-us/102445) and proceed only if you trust this download.
4. Open the disk image and install WindowLayout in Applications. If WindowLayout offers **Replace and Open**, that option keeps a rollback copy. Open the installed app and check **Help → Diagnostics…** for build **23** and Accessibility status.

### What to test

If access is denied, reopen the installed app and record its status before changing any permissions. Upgrading from an older ad-hoc build may require approval again. If the switch is on, try **Already enabled?** in the guide. If the app is missing, choose **Not listed? → Request Access** to request permission without resetting it. If a second copy blocked recovery, quit that copy and choose **Check Again**. A permission reset is optional.

With access granted and Stage Manager off, use one normal window from a different app on each physical display. Keep the same active desktops and save a new test layout. Move and resize all the windows. Restore just one, then try the full layout. Check the final positions and sizes after the animations finish. Test app restart, sleep and reconnect separately. Allow 20 seconds after each change.

Please share your macOS version, build, display arrangement and the step that failed in [issue #2](https://github.com/sylpht/WindowLayout/issues/2). Redact private details from any log excerpt. You can review a report before submitting it. Automatic reporting is disabled in this candidate.

### Verification and limits

Earlier local tests covered seven scenarios with three AppKit windows on one display using build 20 sources. Accessibility stayed enabled on one Mac after upgrading from build 20 to 21 and relaunching. Build 23 includes further fixes that need their own live checks.

Please test build 23 on a clean Mac and after an upgrade. Check Accessibility after a relaunch, the menu and global shortcuts. We also need results from physical Intel hardware, macOS 13, iCloud sync between Macs and the two-monitor setup. Issue #2 remains open. Identical or hidden titles can still depend on window order. Stage Manager pauses automatic restoration. WindowLayout does not reopen closed apps or restore Spaces membership.
