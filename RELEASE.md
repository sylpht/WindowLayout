# Release procedure

How to ship a new version of WindowLayout. The numeric app bundle version and
the GitHub release tag are separate: app `1.1.3`, build `7` can be distributed as
`v1.1.3-rc.3`. The builder requires an explicit `--tag`; it never infers a stable
release from `Info.plist`.

Candidates through `v1.1.3-rc.5` have already been published. Use a new tag
and build number for their successor. Preserve existing tags and release assets.

Keep the signing identifier `com.windowlayout.app` on both distribution paths.

- **Developer ID Application**. Use the same Apple team and follow the
  notarization and stapling procedure in CONTRIBUTING.md.
- **Local self-signed certificate**. Reuse the same certificate, compare
  signing requirements, and disclose the lack of Apple notarization. macOS
  may block the first launch. Check live Accessibility after each upgrade.

Use `--identity-migration` for an intentional change to an incompatible
identity, including the transition from RC3's ad-hoc signature to RC4.
Affected users may need to grant access again.
`security find-identity -v -p codesigning` lists usable local identities.
See [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)
and the [notarization procedure](CONTRIBUTING.md#cutting-a-release-notarised-dmg) for the paid lane.

## 0. Pre-flight: 30-second manual smoke test

Unit tests cover sync, JSON, geometry, naming. They do **not** cover the
core feature — actually moving windows. AX permission and runtime windows
make that untestable in unit tests, so a quick human pass before each
release catches what CI cannot.

**Run before every stable release. For diagnostic candidates record any gaps.**

1. Open three apps you don't normally use that way: e.g. **Safari**,
   **Notes**, **Calendar**. Arrange them as three non-overlapping
   windows on whichever monitor.
2. Click the WindowLayout menu bar icon → **Save New Layout…** → name it `smoke`.
3. Drag each window to a new corner. Also resize at least two windows by a
   noticeable amount. Keep a record of the saved positions and sizes.
4. Menu bar → click `smoke` row to restore.
5. **Verify all three windows returned to their saved positions and sizes**
   after the animations finish. Move and resize all three again. In the
   preview, select just one window and restore it.
   - The selected window must return to its saved position and size.
   - Both unselected windows must keep their new positions and sizes.
   - If you see an alert about empty layouts → save is broken.
   - If the icon flashed but placement is wrong → inspect the AX/readback
     diagnostics and Accessibility permission; a resize or later rearrangement
     does not prove the requested position persisted.
6. Open a document in TextEdit with a long filename
   (`This_is_a_very_long_filename_test_for_window_titles.txt`),
   save another layout, restore it. **TextEdit window must move too** —
   regression guard for the title-truncation bug from v1.0 ↔ v1.1.

For a stable release, fix any failure before tagging. If a diagnostic prerelease
is needed to investigate a setup you cannot reproduce, explicitly list the
unperformed live checks and unresolved issues in its release notes. Passing unit
tests or CI is not a substitute for confirming live restoration.

---

## 1. Set bundle version and choose the release tag

```bash
plutil -replace CFBundleShortVersionString -string "1.1.3" WindowLayout/Info.plist
plutil -replace CFBundleVersion -string "25" WindowLayout/Info.plist
```

RC6 uses tag `v1.1.3-rc.6` and build 25. Build 24 was a local test build.
Use the verified RC5 image (build 23) as the public upgrade reference.
Also check that the installer offers to replace build 24, if available.

On the packaged build, enable Stage Manager for the shortcut check. Press
**⌘⇧⌥S** from another app, check the text and buttons on first appearance
and choose **Cancel**. Repeat twice. Test saving and restoring a fresh
layout with **⌘⇧⌥S** and **⌘⇧⌥R** using disposable windows. The next
shortcut should wait for an open warning to close. Run the automatic
multi-display checks separately with Stage Manager off.

The numeric part of the tag must match `CFBundleShortVersionString`.
Increment `CFBundleVersion` for every new distributed build.

Before publishing, date the matching `CHANGELOG.md` entry and prepare
`release-notes.md` with the changes, validation and unresolved limitations.

## 2. Tests + release build

For a normal update, verify the previous official DMG checksum and mount the
image read-only. Set `WL_PREVIOUS_APP` to the enclosed application. Use the
existing signing identity and the same public update key. For the local
certificate used by RC4 and RC5, the following commands prepare the next candidate.

```bash
set -e
./run_tests.sh
bash Tests/onboarding_permission.sh
WL_RELEASE_TAG=v1.1.3-rc.6
export WL_SIGN_IDENTITY="WindowLayout Local Release"
unset WL_ERROR_REPORT_URL WL_UPDATE_TEST
: "${WL_PREVIOUS_APP:?Set the path to the previous verified application}"
WL_UPDATE_PUBLIC_KEY=$(plutil -extract WLUpdatePublicKey raw -expect string "$WL_PREVIOUS_APP/Contents/Info.plist")
export WL_UPDATE_PUBLIC_KEY
./make_release.sh --tag "$WL_RELEASE_TAG" --previous-app "$WL_PREVIOUS_APP" --dry-run
./make_release.sh --tag "$WL_RELEASE_TAG" --previous-app "$WL_PREVIOUS_APP"
```

The local certificate does not provide Apple notarization. Disclose this in
the release notes. For Developer ID, follow CONTRIBUTING.md to sign, notarize
and staple the exact DMG before computing its checksums. Verify that
notarization reports **Accepted** and stapler validation succeeds.

```bash
(cd release && shasum -a 256 WindowLayout.dmg > SHA256SUMS)
(cd release && shasum -a 256 -c SHA256SUMS)
```

The dry run validates the tag and prints the same publish command as the build,
without invoking the SDK/build tools or changing files. A prerelease never edits
`homebrew-tap/Casks/windowlayout.rb`; requesting `--update-cask` for it is an error.

Normal builds require `WL_SIGN_IDENTITY`. A dry run can plan without a certificate.
With `--previous-app`, both the plan and build require the same or a newer
app version, a higher build number and the same public update key if present. Use
`--identity-migration` only for a deliberate signing identity transition.
It skips continuity checks, so verify the update key and build number separately.
Exactly one of these options is required for a signed distribution build.
Relative paths are resolved from the caller's working directory. Ad-hoc mode
rejects both continuity options.
For intentional ad-hoc diagnostics, unset `WL_SIGN_IDENTITY` and supply `--ad-hoc`.
A bare `WL_SIGN_IDENTITY=-` is rejected. The diagnostic app has a per-build identity and may need renewed Accessibility.
For a stable release use `--tag v1.1.3`. Developer ID builds reject `--update-cask`
because the checksum changes during container signing and stapling. Update the
stable cask from the final notarized DMG as described below.

Verify the resulting DMG with `hdiutil verify release/WindowLayout.dmg`. Mount it
read-only and check the enclosed app's strict signature, bundle/build versions
and both architectures. The build script does not install or launch the app.

### Check identity continuity before distribution

Mount the previous and candidate DMGs read-only and set `WL_PREVIOUS_APP` and
`WL_CANDIDATE_APP` to their enclosed apps. The following check verifies both
signatures, reads arm64 and x86_64 requirements separately, and tests them in both
directions for the corresponding architecture. The release builder runs the same
check automatically when `--previous-app` is supplied.

```bash
bash scripts/check_signing_continuity.sh "$WL_PREVIOUS_APP" "$WL_CANDIDATE_APP"
```

A failed comparison blocks distribution and requires investigation.
The first Developer ID build will fail the old ad-hoc hash requirement, so plan
renewed consent for affected users. For later Developer ID updates, these checks
should pass with the same team and identifier, including normal certificate
renewal. Confirm on a test Mac that a granted build still has access after
replacement and restart, and that saving captures actual windows. A compatible
signature is a prerequisite for preserving consent, and does not prove live
restoration on physical displays or membership in Spaces.

Before a stable Developer ID release, test the signed, notarized and stapled DMG on a
fresh Mac or VM snapshot. Download it through Safari so quarantine is present,
then check first launch with the normal macOS trust settings. An offline first
launch checks that the stapled ticket works. Cover the minimum supported macOS
13 and a current macOS version, plus Apple Silicon and Intel execution. Record
unavailable combinations explicitly. Apple describes this procedure in
[Testing a Notarised Product](https://developer.apple.com/forums/thread/130560).
Also perform the existing-grant A-to-B update test above. Verification of issue
#2 additionally requires restoration on the affected physical display setup.

## 3. Commit, tag, push

```bash
git add WindowLayout/Info.plist WindowLayout/HotKeyManager.swift Tests/InterfaceTests.swift
git add CHANGELOG.md release-notes.md RELEASE.md README.md README.ru.md README.zh-CN.md
git add docs/guide.md docs/restore-diagnostics.md
git commit -m "Prepare v1.1.3-rc.6"
```

Push the change through a pull request. Wait for CI **and the repository's code
review** to finish before merging. Then tag the exact merged, tested source
commit; verify that the packaged app was built from the same source tree.

```bash
git tag -a v1.1.3-rc.6 -m "WindowLayout v1.1.3-rc.6" <tested-commit-sha>
git push origin v1.1.3-rc.6
```

## 4. GitHub Release

```bash
gh release create v1.1.3-rc.6 release/WindowLayout.dmg release/SHA256SUMS \
  --verify-tag --prerelease --latest=false \
  --title "v1.1.3-rc.6" --notes-file release-notes.md
```

Use the command above for RC6 after approval. The example printed by the
builder omits the checksum asset. Include both files and leave the stable
feed, Homebrew cask and latest-release designation unchanged.

## 5. Stable releases only: publish the Homebrew update

Skip this entire step for RCs. For a tested stable release, sign, notarize and
staple the DMG, compute its final checksum, and publish that exact artifact under
the stable tag first. With a local tap checkout, prepare its cask using the same
policy helper as the builder, then review the diff.

```bash
source scripts/release_policy.sh
configure_release v1.1.3 "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' WindowLayout/Info.plist)" 1
update_release_cask homebrew-tap/Casks/windowlayout.rb \
  "$(shasum -a 256 release/WindowLayout.dmg | awk '{print $1}')"
```

An explicit ad-hoc diagnostic build retains the legacy `--update-cask` opt-in
for stable tags. Rebuilding a version already in the cask preserves its published
checksum.

**Order matters:** the stable GitHub release and asset must exist before the tap
update is pushed, otherwise `brew install` will fail. Do not rebuild or change
the checksum after publishing an asset under that version.

```bash
cd homebrew-tap
git add Casks/windowlayout.rb
git commit -m "Bump windowlayout to v1.1.3"
git push
```

## 6. Post-release sanity check

```bash
gh release view v1.1.3-rc.6 --json isDraft,isPrerelease,tagName,assets
RC_CHECK_DIR=$(mktemp -d /tmp/WindowLayout-rc-check.XXXXXX)
curl -fL --output "$RC_CHECK_DIR/WindowLayout.dmg" \
  https://github.com/sylpht/WindowLayout/releases/download/v1.1.3-rc.6/WindowLayout.dmg
curl -fL --output "$RC_CHECK_DIR/SHA256SUMS" \
  https://github.com/sylpht/WindowLayout/releases/download/v1.1.3-rc.6/SHA256SUMS
(cd "$RC_CHECK_DIR" && shasum -a 256 -c SHA256SUMS)
cmp release/WindowLayout.dmg "$RC_CHECK_DIR/WindowLayout.dmg"
```

Checksums must match. An RC must show `isPrerelease: true`; the latest stable
release and the stable Homebrew cask should remain unchanged. For a stable
release, additionally run `brew update` and inspect `brew info --cask sylpht/tap/windowlayout`.

## After-shipping

- Reset `defaults write com.windowlayout.app hasLaunched -bool true`
  if you opened the welcome window during testing
- Watch GitHub Issues for early adopters' bug reports for ~48 hours
- If a regression slips through, prepare a new version/tag and build number;
  do not overwrite the old release.

## In-app update assets

The embedded Ed25519 key authenticates release information. Keep its private
key outside the checkout and upload only the generated `update.json`. Reuse
the same public key in subsequent versions.

Generate the signing key once and back it up in secure storage. The script
refuses to replace an existing key.

```bash
swift scripts/sign_update.swift new-key /private/path/windowlayout-ed25519.key
```

Before building, set `WL_UPDATE_PUBLIC_KEY` to the public key printed by the
script. Both build scripts insert it before signing the app. Use a consistent
bundle ID and code signing identity. WindowLayout checks the update archive
against the signed manifest and compares the old and new app signatures.

Generate the manifest from the **final** DMG and the exact app it contains,
after any notarization and stapling. The signer checks that the private key
corresponds to the application’s embedded update key. Mount the final DMG read-only to obtain
the app path. Use the stable release tag and an explicit future UTC expiry.
For example, for release `v1.1.4`:

```bash
swift scripts/sign_update.swift manifest \
  /private/path/windowlayout-ed25519.key \
  release/WindowLayout.dmg "/Volumes/WindowLayout/WindowLayout.app" \
  https://github.com/sylpht/WindowLayout/releases/download/v1.1.4/WindowLayout.dmg \
  stable 2028-01-01T00:00:00Z release/update.json
```

Attach `update.json` and `WindowLayout.dmg` to the same stable GitHub release.
The app uses the latest stable release's manifest. Use a build number greater
than the previous release. If the expiry passes before the next release, replace
the manifest with a fresh signature over the same release information and hash.

The updater supports apps in a writable Applications folder. It stages and
verifies the candidate before quitting the running app. It swaps the app
bundle, launches it from the same path, and keeps the previous signed bundle
for recovery. A user who migrates from an older ad-hoc-installed copy can still
need to grant Accessibility when installing the first signed version.

## Optional error report receiver

To enable the consent option in a build, set `WL_ERROR_REPORT_URL` to the full
HTTPS receiver URL when running `build.sh --no-install` or `make_release.sh`.
Leaving it unset disables the automated channel in that artifact. The GitHub
draft works independently of the receiver. On a test machine, verify that a
fresh install sends no requests until the user opts in.

The [receiver instructions](tools/error_reports/README.md) describe local
verification, aggregate counts and production setup. Configure the HTTPS
destination before distributing a build that offers automatic reporting.
