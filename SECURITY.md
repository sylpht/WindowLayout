# Security Policy

## Reporting a vulnerability

If you find a security issue in WindowLayout, please **do not** open a public
GitHub issue. Instead, email the maintainer at <shtoce@icloud.com> with:

- A description of the issue
- Steps to reproduce
- The macOS version and WindowLayout version affected

You can expect an initial response within 7 days.

## What this app handles

WindowLayout reads (via macOS Accessibility API) and persists:

- Window positions and sizes per running app
- Window titles (truncated to 64 characters)
- The bundle ID of the owning app
- Display configuration (vendor / model / serial / resolution)

It does **not** collect, transmit, or use:

- Account credentials, tokens, or API keys
- Usage analytics or raw crash dumps
- Window contents (screenshots, text within apps)
- Personal data beyond what's listed above

## Error reports

**Report a Bug** opens a GitHub draft with a preview. The user chooses whether to
publish it. The draft omits window titles, window contents, paths, display serials
and raw logs.

Automatic error reports are off by default and require consent to the configured
HTTPS destination. Reports carry the WindowLayout version and build, the macOS
version, a fixed error category and a count. A random ID belongs to one batch
and lets the receiver ignore retries. Reports exclude installation identifiers,
raw logs, window or app details, display identifiers and exact event times.
On the next launch, the app can count an uncleared prior session as an unexpected
exit. This does not include a crash dump.

Disabling reports cancels pending requests and clears the local queue. Changing
the destination requires new consent. The bundled receiver stores aggregate
counts and batch IDs for retry deduplication. Network infrastructure can still
see request metadata such as the source IP.

## Where this data lives

- `~/Library/Application Support/WindowLayout/profiles.json` — local copy, mode `600` (owner read/write only)
- `~/Library/Mobile Documents/com~apple~CloudDocs/WindowLayout/profiles.json` — iCloud copy when sync is enabled, mode `600`
- `~/Library/Logs/WindowLayout/WindowLayout.log` — info log, auto-rotated at 1 MB

When iCloud sync is on, your `profiles.json` is uploaded by macOS via your iCloud
Drive account. Apple encrypts it in transit and at rest; only Macs signed in to
the same Apple ID can read it.

## Distribution integrity

RC3 used ad-hoc signing. RC4 uses the self-signed `WindowLayout Local Release`
certificate and has no Apple notarization. Check the release notes for the
specific build. Download the DMG and `SHA256SUMS` from the same
[official GitHub release](https://github.com/sylpht/WindowLayout/releases).
In that folder run `shasum -a 256 -c SHA256SUMS` to check the downloaded bytes.
A matching checksum alone cannot authenticate the publisher.

The in-app updater uses a separate embedded public key to check signed stable
update information, verifies the disk image digest and checks the candidate
application's code signature before replacement. See [RELEASE.md](RELEASE.md).
