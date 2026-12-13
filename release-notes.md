## WindowLayout 1.1.3 RC6 · build 25

When Stage Manager is on, pressing **⌘⇧⌥S** can bring up a blank warning. A screenshot can make the text appear. RC6 lets the interface process pending updates while the warning is open. A second shortcut waits until the dialog closes. We need your help checking whether the warning now appears fully drawn every time.

### Install the candidate

1. Back up `~/Library/Application Support/WindowLayout/profiles.json` if it exists. The in-app updater follows stable releases. Download **WindowLayout.dmg** and **SHA256SUMS** from this same prerelease.
2. In the download folder, run `shasum -a 256 -c SHA256SUMS`. Proceed only if it prints `WindowLayout.dmg: OK`.
3. RC6 uses the same local self-signed certificate as RC5. Apple has not notarized it. If macOS blocks the app, review [Apple’s guidance](https://support.apple.com/en-us/102445). Open the app only if you trust the download.
4. Install in Applications. **Replace and Open** keeps a rollback copy when upgrading. Open **Help → Diagnostics…** and confirm build **25** and Accessibility access. Quit and reopen the installed copy to check again. If access is denied, record the status before changing any permissions.

### Test the shortcuts

- With **Stage Manager on**, press **⌘⇧⌥S** from another app. Look for the warning text and both buttons immediately. Choose **Cancel** and repeat twice. If the window stays blank, tell us which app was in front, how long it stayed blank and what made the text appear. A screenshot is optional.
- With **Stage Manager off**, arrange three test windows from different apps. Press **⌘⇧⌥S** to save. Confirm the save succeeded before moving and resizing all three windows. Press **⌘⇧⌥R** once. Check the final positions and sizes after the windows settle.

### Help test two external displays

[Issue #2](https://github.com/sylpht/WindowLayout/issues/2) remains open. On a MacBook with both external displays connected, keep the same Spaces active and save a fresh layout with one window per screen. Try restoring one selected window, then the full layout. With automatic restore enabled and Stage Manager off, test app restart, wake and reconnect separately. Allow 20 seconds after the displays settle each time. WindowLayout does not restore Spaces membership or reopen closed apps.

Please include your macOS version, app build and the step that failed. Redact personal details from any logs. Automatic reporting is disabled in this build.

### What we verified

We verified the disk image and both architecture signatures. On one Apple Silicon Mac running macOS 27.2.1, Accessibility remained enabled after upgrading from local build 24 to the packaged build 25 and after relaunching. With Stage Manager on, the warning text appeared immediately in three attempts. More testing would help because the blank warning was intermittent.

On the built-in display, we used the keyboard shortcuts to save three windows from one test app, moved and resized all three, then restored them. An independent check over 15 seconds later found all three back at their exact saved positions and sizes.

We still need results for a clean first launch, a direct upgrade from RC5, menu and selective restores, long document titles, physical Intel hardware, macOS 13, iCloud sync between Macs and automatic restoration with two external displays.
