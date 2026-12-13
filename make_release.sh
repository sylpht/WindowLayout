#!/bin/bash
# Build an optimized .dmg with an explicit distribution identity.
# Three signing lanes:
#   --ad-hoc                       diagnostic build; Accessibility grant can
#                                  reset after replacement.
#   Developer ID Application:*     paid lane; sign/notarize/staple before
#                                  distribution (see CONTRIBUTING.md).
#   any other code-signing name    local self-signed identity for the unpaid
#                                  lane. Its default designated requirement
#                                  pins the certificate. Test Accessibility
#                                  again after replacement. Rotating the
#                                  identity later needs --identity-migration.
#
# Output:
#   release/WindowLayout.dmg   — drag-to-Applications DMG
#   SHA256 printed for Homebrew cask formula
#
# Does NOT touch /Applications or your dev build — those stay as-is.

set -eo pipefail
CALLER_DIR="$PWD"
cd "$(dirname "$0")"

source scripts/release_policy.sh

usage() {
    echo "Usage: $0 --tag vX.Y.Z[-prerelease] [--previous-app PATH | --identity-migration] [--dry-run] [--update-cask] [--ad-hoc]"
    echo "  --tag          Required GitHub release tag, separate from the numeric bundle version."
    echo "  --dry-run      Validate and print the plan without building or changing files."
    echo "  --update-cask  Opt in to updating a local stable Homebrew cask; forbidden for prereleases."
    echo "  --ad-hoc       Explicitly build a diagnostic app with a per-build signing identity."
    echo "  --previous-app Compare the new app with the previous distributed app before packaging."
    echo "  --identity-migration  Explicitly prepare a first signing identity or a change needing renewed consent."
    echo "  WL_SIGN_IDENTITY must select a Developer ID Application certificate or a"
    echo "  local self-signed code-signing identity (or use --ad-hoc for diagnostics)."
}

tag=""
update_cask=0
dry_run=0
ad_hoc=0
previous_app=""
identity_migration=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --tag)
            if [ "$#" -lt 2 ] || [ -n "$tag" ]; then usage >&2; exit 1; fi
            tag="$2"
            shift 2
            ;;
        --update-cask) update_cask=1; shift ;;
        --dry-run) dry_run=1; shift ;;
        --ad-hoc) ad_hoc=1; shift ;;
        --previous-app)
            if [ "$#" -lt 2 ] || [ -n "$previous_app" ] || [ -z "$2" ]; then usage >&2; exit 1; fi
            previous_app="$2"
            shift 2
            ;;
        --identity-migration)
            if [ "$identity_migration" = 1 ]; then usage >&2; exit 1; fi
            identity_migration=1
            shift
            ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 1 ;;
    esac
done
bundle_version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" WindowLayout/Info.plist)
configure_release "$tag" "$bundle_version" "$update_cask"
CASK="homebrew-tap/Casks/windowlayout.rb"
if [ "$UPDATE_CASK" = 1 ] && [ ! -f "$CASK" ]; then
    echo "Error: --update-cask requires $CASK." >&2
    exit 1
fi
if [ -n "$previous_app" ]; then
    case "$previous_app" in /*) ;; *) previous_app="$CALLER_DIR/$previous_app" ;; esac
    if [ ! -d "$previous_app" ]; then
        echo "Error: previous app bundle not found: $previous_app" >&2
        exit 1
    fi
fi
if { [ -n "$previous_app" ] && [ "$identity_migration" = 1 ]; } \
    || { [ "$ad_hoc" = 1 ] && { [ -n "$previous_app" ] || [ "$identity_migration" = 1 ]; }; }; then
    echo 'Error: use one continuity option for Developer ID builds; ad-hoc diagnostics take neither.' >&2
    exit 1
fi

# Keep development defaults out of the release path. A .signing.local file may
# select Apple Development, whose identity is for local development only.
# Anything beyond Developer ID / fingerprint is treated as a local self-signed
# identity: valid for distribution, skipped from the Apple-anchor requirement.
LOCAL_IDENTITY=0
IDENTITY="${WL_SIGN_IDENTITY:-}"
if [ "$ad_hoc" = 1 ]; then
    if [ -n "$IDENTITY" ] && [ "$IDENTITY" != - ]; then
        echo 'Error: --ad-hoc conflicts with WL_SIGN_IDENTITY; unset it for a diagnostic build.' >&2
        exit 1
    fi
    IDENTITY=-
elif [ -n "$IDENTITY" ]; then
    case "$IDENTITY" in
        -)
            echo 'Error: WL_SIGN_IDENTITY=- requires explicit --ad-hoc for diagnostics.' >&2
            exit 1
            ;;
        'Developer ID Application:'*) ;;
        'Apple Development:'*)
            echo 'Error: Apple Development identities are for local development; use a Developer ID Application certificate, a local self-signed code-signing identity or --ad-hoc.' >&2
            exit 1
            ;;
        *)
            if [[ ! "$IDENTITY" =~ ^[[:xdigit:]]{40}$ ]]; then
                case "$IDENTITY" in
                    *\"*|*\\*)
                        echo 'Error: local identity names cannot contain quotes or backslashes.' >&2
                        exit 1
                        ;;
                    *) LOCAL_IDENTITY=1 ;;
                esac
            fi
            ;;
    esac
fi
if [ "$UPDATE_CASK" = 1 ] && [ "$ad_hoc" = 0 ] && [ "$LOCAL_IDENTITY" = 0 ]; then
    echo 'Error: update the cask from the final DMG checksum after signing, notarization and stapling; see RELEASE.md.' >&2
    exit 1
fi
validate_release_metadata WindowLayout/Info.plist "$previous_app" "${WL_UPDATE_PUBLIC_KEY:-}"

OUT="release"
DMG="$OUT/WindowLayout.dmg"
echo "▶ Release tag: $RELEASE_TAG; bundle version: $BUNDLE_VERSION; prerelease: $IS_PRERELEASE"
echo "▶ Update stable Homebrew cask: $UPDATE_CASK"
if [ "$ad_hoc" = 1 ]; then
    echo '▶ Ad-hoc diagnostic signing: replacing this build may require granting Accessibility again.'
elif [ "$LOCAL_IDENTITY" = 1 ]; then
    echo "▶ Local self-signed identity: $IDENTITY (unpaid distribution lane)."
    if [ "$identity_migration" = 1 ]; then
        echo '▶ Explicit identity migration: affected users may need to grant Accessibility again.'
    elif [ -n "$previous_app" ]; then
        echo "▶ Identity continuity reference: $previous_app"
    else
        echo '▶ Identity continuity: --previous-app or --identity-migration is required to build.'
    fi
else
    echo "▶ Developer ID Application signing: ${IDENTITY:-WL_SIGN_IDENTITY is required to build}"
    if [ "$identity_migration" = 1 ]; then
        echo '▶ Explicit identity migration: affected users may need to grant Accessibility again.'
    elif [ -n "$previous_app" ]; then
        echo "▶ Identity continuity reference: $previous_app"
    else
        echo '▶ Identity continuity: --previous-app or --identity-migration is required to build.'
    fi
fi
print_release_command "$DMG"
if [ "$dry_run" = 1 ]; then exit 0; fi
if [ -z "$IDENTITY" ]; then
    echo 'Error: set WL_SIGN_IDENTITY to a Developer ID Application or local self-signed code-signing certificate, or explicitly use --ad-hoc for diagnostics.' >&2
    exit 1
fi
if [ "$ad_hoc" = 0 ] && [ -z "$previous_app" ] && [ "$identity_migration" = 0 ]; then
    echo 'Error: provide --previous-app for an update, or explicitly select --identity-migration.' >&2
    exit 1
fi

# Everything happens in /tmp because ~/Documents has a file-provider extension that
# auto-adds com.apple.FinderInfo to bundles, which codesign --strict rejects.
WORKDIR=$(mktemp -d /tmp/WindowLayoutRelease.XXXXXX)
PUBLISH_DMG=""
cleanup() {
    if [ -n "$PUBLISH_DMG" ]; then rm -f "$PUBLISH_DMG"; fi
    rm -rf "$WORKDIR"
}
trap cleanup EXIT
APP="$WORKDIR/WindowLayout.app"
SDK=$(xcrun --show-sdk-path --sdk macosx)

SOURCES=(
  WindowLayout/Log.swift
  WindowLayout/ErrorReporter.swift
  WindowLayout/Localization.swift
  WindowLayout/Geometry.swift
  WindowLayout/DisplayPlacement.swift
  WindowLayout/WindowSnapshot.swift
  WindowLayout/SnapshotMatchPool.swift
  WindowLayout/ProfileFileStore.swift
  WindowLayout/DisplayProfile.swift
  WindowLayout/iCloudSync.swift
  WindowLayout/RestoreDiagnostics.swift
  WindowLayout/RestoreFramePlan.swift
  WindowLayout/RestoreScheduler.swift
  WindowLayout/RestoreLifecycle.swift
  WindowLayout/PreviewLayout.swift
  WindowLayout/LayoutManager.swift
  WindowLayout/HotKeyManager.swift
  WindowLayout/AccessIllustration.swift
  WindowLayout/AccessRecovery.swift
  WindowLayout/AccessGuide.swift
  WindowLayout/OnboardingWindowController.swift
  WindowLayout/PreviewWindowController.swift
  WindowLayout/SettingsWindowController.swift
  WindowLayout/StatusBarController.swift
  WindowLayout/AppDelegate.swift
  WindowLayout/UpdateFeed.swift
  WindowLayout/UpdateInstaller.swift
  WindowLayout/UpdateMenuController.swift
  WindowLayout/UpdateWindows.swift
  WindowLayout/main.swift
)

echo "▶ Building WindowLayout $RELEASE_TAG"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "▶ Compiling arm64…"
swiftc "${SOURCES[@]}" -O -sdk "$SDK" -target arm64-apple-macos13.0 -o "$WORKDIR/WL_arm64"

echo "▶ Compiling x86_64…"
swiftc "${SOURCES[@]}" -O -sdk "$SDK" -target x86_64-apple-macos13.0 -o "$WORKDIR/WL_x86_64"

echo "▶ Creating universal binary…"
lipo -create "$WORKDIR/WL_arm64" "$WORKDIR/WL_x86_64" \
  -output "$APP/Contents/MacOS/WindowLayout"
rm -f "$WORKDIR/WL_arm64" "$WORKDIR/WL_x86_64"

cp WindowLayout/Info.plist "$APP/Contents/"
if [ -n "${WL_UPDATE_PUBLIC_KEY:-}" ]; then
    /usr/bin/plutil -replace WLUpdatePublicKey -string "$WL_UPDATE_PUBLIC_KEY" "$APP/Contents/Info.plist"
fi
if [ -n "${WL_ERROR_REPORT_URL:-}" ]; then
    /usr/bin/plutil -replace WLErrorReportURL -string "$WL_ERROR_REPORT_URL" "$APP/Contents/Info.plist"
fi
# Check the actual staged metadata as well as the dry-run inputs.
validate_release_metadata "$APP/Contents/Info.plist" "$previous_app"
cp WindowLayout/AppIcon.icns "$APP/Contents/Resources/"

echo "▶ Signing with Hardened Runtime…"
xattr -cr "$APP" 2>/dev/null || true
SIGN_ARGS=(--force --sign "$IDENTITY" --options runtime
    --entitlements WindowLayout/WindowLayout.entitlements)
if [ "$ad_hoc" = 1 ] || [ "$LOCAL_IDENTITY" = 1 ]; then
    # Offline-friendly: RFC 3161 countersignatures benefit Apple-anchored
    # chains; a local root gains nothing from Apple's timestamp service.
    SIGN_ARGS+=(--timestamp=none)
else
    SIGN_ARGS+=(--timestamp)
fi
codesign "${SIGN_ARGS[@]}" "$APP"

echo "▶ Verifying…"
VERIFY_ARGS=(--verify --all-architectures --deep --strict --verbose=2)
if [ "$ad_hoc" = 0 ] && [ "$LOCAL_IDENTITY" = 0 ]; then
    # Check the actual signer, including when selected by fingerprint. Let
    # codesign generate the app's default DR so certificate renewal can work.
    VERIFY_ARGS+=(-R '=identifier "com.windowlayout.app" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists')
fi
codesign "${VERIFY_ARGS[@]}" "$APP"
if [ -n "$previous_app" ]; then
    bash scripts/check_signing_continuity.sh "$previous_app" "$APP"
fi

echo "▶ Building DMG…"
DMG_STAGE="$WORKDIR/dmg-stage"
mkdir -p "$DMG_STAGE"
ditto --noextattr --noacl "$APP" "$DMG_STAGE/WindowLayout.app"
codesign "${VERIFY_ARGS[@]}" "$DMG_STAGE/WindowLayout.app"
ln -s /Applications "$DMG_STAGE/Applications"
# Create the disk image in /tmp before copying the completed file to release/.
TMP_DMG="$WORKDIR/WindowLayout.dmg"
hdiutil create \
  -volname "WindowLayout" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$TMP_DMG" >/dev/null
hdiutil verify "$TMP_DMG" >/dev/null
# Copy beside the destination before renaming so a failed build or a failed
# cross-filesystem copy preserves the previous artifact.
mkdir -p "$OUT"
PUBLISH_DMG=$(mktemp "$OUT/.WindowLayout.dmg.XXXXXX")
cp "$TMP_DMG" "$PUBLISH_DMG"
cmp "$TMP_DMG" "$PUBLISH_DMG"
chmod 644 "$PUBLISH_DMG"
if [ -d "$DMG" ]; then
    echo "Cannot replace $DMG: the destination is a directory." >&2
    exit 1
fi
mv -f "$PUBLISH_DMG" "$DMG"
PUBLISH_DMG=""

SHA=$(shasum -a 256 "$DMG" | awk '{print $1}')
SIZE=$(du -h "$DMG" | awk '{print $1}')

# Stable cask updates are opt-in. RC builds never touch the stable channel.
# Rebuilding a stable version already in the cask preserves its published SHA.
update_release_cask "$CASK" "$SHA"

echo ""
echo "════════════════════════════════════════════════════════"
echo "  ✓ RELEASE BUILD READY"
echo "════════════════════════════════════════════════════════"
echo ""
echo "  DMG:     $DMG ($SIZE)"
echo "  SHA256:  $SHA"
if [ "$ad_hoc" = 0 ]; then
    if [ "$LOCAL_IDENTITY" = 1 ]; then
        echo "  Local signature verified. This build is not notarized by Apple."
        echo "  Test the downloaded copy on a clean Mac and check Accessibility after upgrading."
        echo "  Use --identity-migration when changing the signing identity."
    else
        echo "  Developer ID app prepared. Sign/notarize/staple the DMG before distribution; see CONTRIBUTING.md."
    fi
fi
echo ""
echo "  Test install:"
echo "    open $DMG  # drag WindowLayout to Applications"
echo "    open /Applications/WindowLayout.app  # macOS 15+: approve in System Settings → Privacy"
echo ""
echo "  After testing, commit and tag the release sources as $RELEASE_TAG."
echo "  Publish using the exact tag (do not replace an existing release):"
print_release_command "$DMG"
if [ "$CASK_BUMPED" = "1" ]; then
    echo "════════════════════════════════════════════════════════"
    echo "  RELEASE CHECKLIST — stable cask bumped to $RELEASE_TAG:"
    echo "════════════════════════════════════════════════════════"
    echo ""
    echo "  Once the GitHub release exists, push the tap so 'brew upgrade' picks it up:"
    echo "     cd homebrew-tap && git add Casks/windowlayout.rb \\"
    echo "       && git commit -m \"Bump windowlayout to $RELEASE_TAG\" \\"
    echo "       && git push"
    echo ""
    echo "  Order matters: GitHub Release must exist BEFORE users 'brew install',"
    echo "  otherwise the cask URL 404s."
fi
