#!/bin/bash
# Shared by the release builder and its offline regression tests.

configure_release() {
    local tag="$1" bundle="$2" update_cask="$3"
    local number='(0|[1-9][0-9]*)'
    local identifier="($number|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
    local pattern="^v$number\\.$number\\.$number(-$identifier(\\.$identifier)*)?$"
    if [[ ! "$tag" =~ $pattern ]]; then
        echo "Error: --tag must be explicit, e.g. v1.1.3-rc.2 or v1.1.3." >&2
        return 1
    fi
    RELEASE_TAG="$tag"
    RELEASE_VERSION="${tag#v}"
    BUNDLE_VERSION="$bundle"
    if [ "${RELEASE_VERSION%%-*}" != "$BUNDLE_VERSION" ]; then
        echo "Error: tag $tag does not match bundle version $BUNDLE_VERSION." >&2
        return 1
    fi
    IS_PRERELEASE=0
    case "$RELEASE_VERSION" in *-*) IS_PRERELEASE=1 ;; esac
    UPDATE_CASK="$update_cask"
    if [ "$IS_PRERELEASE" = 1 ] && [ "$UPDATE_CASK" = 1 ]; then
        echo "Error: prereleases cannot update the stable Homebrew cask." >&2
        return 1
    fi
}

# Keep this in sync with UpdateFeed.verify and the installer. A matching
# codesign identity alone does not make a candidate installable.
release_build_number() {
    local build
    if ! build=$(/usr/bin/plutil -extract CFBundleVersion raw -expect string "$1") \
        || [[ ! "$build" =~ ^[1-9][0-9]{0,8}$ ]]; then
        echo "Error: expected a positive 1–9 digit CFBundleVersion in $1." >&2
        return 1
    fi
    printf '%s' "$build"
}

# UpdateFeed.versionParts accepts two components only for a minimum OS version.
release_app_version() {
    local version LC_ALL=C component='(0|[1-9][0-9]{0,8})'
    local pattern="^$component[.]$component[.]$component$"
    if ! version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -expect string "$1") \
        || [[ ! "$version" =~ $pattern ]]; then
        echo "Error: expected a numeric X.Y.Z CFBundleShortVersionString in $1." >&2
        return 1
    fi
    printf '%s' "$version"
}

release_update_key() {
    local key="${2:-}"
    if [ -z "$key" ]; then
        # Legacy builds can predate the signed feed. A malformed field is
        # different from an absent one, even when it is an empty string.
        /usr/bin/plutil -type WLUpdatePublicKey "$1" >/dev/null 2>&1 || return 0
        key=$(/usr/bin/plutil -extract WLUpdatePublicKey raw -expect string "$1") || {
            echo "Error: WLUpdatePublicKey must be a string in $1." >&2
            return 1
        }
    fi
    if [[ ! "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]] \
        || [ "$(printf '%s' "$key" | /usr/bin/base64 -D | /usr/bin/base64)" != "$key" ]; then
        echo 'Error: WLUpdatePublicKey must be the canonical base64 encoding of a 32-byte Ed25519 public key.' >&2
        return 1
    fi
    printf '%s' "$key"
}

validate_release_metadata() {
    local build key previous_build previous_key previous="$2/Contents/Info.plist"
    local version previous_version i
    local -a parts previous_parts
    build=$(release_build_number "$1") || return 1
    version=$(release_app_version "$1") || return 1
    key=$(release_update_key "$1" "${3:-}") || return 1
    [ -n "$2" ] || return 0
    previous_build=$(release_build_number "$previous") || return 1
    if [ "$build" -le "$previous_build" ]; then
        echo "Error: CFBundleVersion ($build) must exceed the previous build ($previous_build)." >&2
        return 1
    fi
    previous_version=$(release_app_version "$previous") || return 1
    IFS=. read -r -a parts <<< "$version"
    IFS=. read -r -a previous_parts <<< "$previous_version"
    # Compare numbers in order. RCs may share a version when the build increases.
    for i in 0 1 2; do
        if [ "${parts[i]}" -lt "${previous_parts[i]}" ]; then
            echo "Error: CFBundleShortVersionString ($version) is older than the previous app ($previous_version)." >&2
            return 1
        fi
        [ "${parts[i]}" -eq "${previous_parts[i]}" ] || break
    done
    previous_key=$(release_update_key "$previous") || return 1
    if [ -n "$previous_key" ] && [ "$key" != "$previous_key" ]; then
        echo 'Error: WLUpdatePublicKey must match the previous app. Set WL_UPDATE_PUBLIC_KEY before building.' >&2
        return 1
    fi
}

print_release_command() {
    local dmg="$1"
    printf '  gh release create "%s" "%s" --verify-tag --title "%s" --notes-file release-notes.md' \
        "$RELEASE_TAG" "$dmg" "$RELEASE_TAG"
    if [ "$IS_PRERELEASE" = 1 ]; then
        printf ' --prerelease --latest=false'
    fi
    printf '\n'
}

update_release_cask() {
    local cask="$1" sha="$2" current_version current_sha
    CASK_BUMPED=0
    # Keep this guard here as well as at argument validation, so the mutating
    # operation cannot accidentally promote an RC when reused by other scripts.
    if [ "$IS_PRERELEASE" = 1 ] || [ "$UPDATE_CASK" != 1 ]; then
        echo "▶ Stable Homebrew cask unchanged (no stable --update-cask request)."
        return 0
    fi
    if [ ! -f "$cask" ]; then
        echo "Error: cask not found: $cask" >&2
        return 1
    fi
    current_version=$(sed -nE 's/^[[:space:]]*version[[:space:]]+"([^"]+)".*/\1/p' "$cask")
    if [ -z "$current_version" ] || [[ "$current_version" == *$'\n'* ]]; then
        echo "Error: expected one version field in $cask." >&2
        return 1
    fi
    current_sha=$(sed -nE 's/^[[:space:]]*sha256[[:space:]]+"([^"]+)".*/\1/p' "$cask")
    if [ -z "$current_sha" ] || [[ "$current_sha" == *$'\n'* ]]; then
        echo "Error: expected one quoted sha256 field in $cask." >&2
        return 1
    fi
    if [ "$current_version" = "$RELEASE_VERSION" ]; then
        echo "▶ Cask version unchanged ($RELEASE_VERSION); preserving its published SHA."
        return 0
    fi
    sed -i '' -E \
        -e "s/^([[:space:]]*)sha256[[:space:]]+\"[^\"]*\"/\\1sha256 \"$sha\"/" \
        -e "s/^([[:space:]]*)version[[:space:]]+\"[^\"]*\"/\\1version \"$RELEASE_VERSION\"/" \
        "$cask" || return 1
    CASK_BUMPED=1
    echo "▶ Updated $cask: $current_version → $RELEASE_VERSION (SHA $sha)"
}
