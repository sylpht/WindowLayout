#!/bin/bash
# Exercise release policy and signing with isolated tool stubs; never build or publish.
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/windowlayout-release-tests.XXXXXX") || exit 1
trap 'rm -rf "$TEST_ROOT"' EXIT
PASSED=0
FAILED=0
OLD_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
NEW_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
TEST_KEY='MDEyMzQ1Njc4OWFiY2RlZmdoaWprbG1ub3BxcnN0dXY='
OTHER_KEY='MDEyMzQ1Njc4OWFiY2RlZmdoaWprbG1ub3BxcnN0dXc='

fail() { printf '    %s\n' "$*" >&2; return 1; }

write_cask() {
    cat > "$1" <<EOF
cask "windowlayout" do
  version "$2"
  sha256 "$OLD_SHA"
  url "https://github.com/sylpht/WindowLayout/releases/download/v#{version}/WindowLayout.dmg"
end
EOF
}

make_fixture() {
    FIXTURE=$(mktemp -d "$TEST_ROOT/case.XXXXXX") || return 1
    mkdir -p "$FIXTURE/scripts" "$FIXTURE/WindowLayout" "$FIXTURE/homebrew-tap/Casks" \
        "$FIXTURE/release" "$FIXTURE/bin" || return 1
    cp "$REPO_ROOT/make_release.sh" "$FIXTURE/" || return 1
    cp "$REPO_ROOT/scripts/release_policy.sh" "$FIXTURE/scripts/" || return 1
    cp "$REPO_ROOT/scripts/check_signing_continuity.sh" "$FIXTURE/scripts/" || return 1
    cat > "$FIXTURE/WindowLayout/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleShortVersionString</key><string>1.1.3</string>
<key>CFBundleVersion</key><string>6</string>
</dict></plist>
EOF
    CASK="$FIXTURE/homebrew-tap/Casks/windowlayout.rb"
    write_cask "$CASK" 1.1.2 || return 1
    cp "$CASK" "$FIXTURE/original-cask" || return 1
    printf 'keep existing release asset\n' > "$FIXTURE/release/WindowLayout.dmg"
    cp "$FIXTURE/release/WindowLayout.dmg" "$FIXTURE/original-dmg" || return 1
    printf 'icon fixture\n' > "$FIXTURE/WindowLayout/AppIcon.icns"
    printf 'entitlements fixture\n' > "$FIXTURE/WindowLayout/WindowLayout.entitlements"
    mkdir "$FIXTURE/tmp" "$FIXTURE/WindowLayout.app" || return 1
    printf 'keep dev app\n' > "$FIXTURE/WindowLayout.app/untouched"
    local tool
    for tool in xcrun swiftc lipo codesign hdiutil gh git; do
        cat > "$FIXTURE/bin/$tool" <<'EOF'
#!/bin/bash
printf '%s\n' "$0" >> "$RELEASE_TEST_TOOL_LOG"
exit 97
EOF
        chmod +x "$FIXTURE/bin/$tool" || return 1
    done
    CLI_OUTPUT="$FIXTURE/output"
}

execute_cli() {
    if PATH="$FIXTURE/bin:$PATH" RELEASE_TEST_TOOL_LOG="$FIXTURE/tool-calls" \
        RELEASE_TEST_CASE="$FIXTURE" WL_SIGN_IDENTITY="${TEST_IDENTITY-}" \
        RELEASE_TEST_FAIL="${BUILD_FAILURE-}" WL_UPDATE_PUBLIC_KEY="${TEST_UPDATE_KEY-}" \
        WL_ERROR_REPORT_URL='' \
        /bin/bash "$FIXTURE/make_release.sh" "$@" > "$CLI_OUTPUT" 2>&1; then
        CLI_STATUS=0
    else
        CLI_STATUS=$?
    fi
}

enable_build_stubs() {
    cat > "$FIXTURE/bin/build-tool" <<'STUB'
#!/bin/bash
set -eo pipefail
name=${0##*/}
printf '%s %s\n' "$name" "$*" >> "$RELEASE_TEST_TOOL_LOG"
allowed_path() {
    case "$1" in
        "$RELEASE_TEST_CASE"/*) ;;
        /*|*../*) exit 101 ;;
    esac
}
case "$name" in
    mktemp)
        template=${@: -1}
        case "$template" in
            /tmp/*) template="$RELEASE_TEST_CASE/tmp/${template##*/}" ;;
            *) allowed_path "$template" ;;
        esac
        if [ "$1" = -d ]; then /usr/bin/mktemp -d "$template"; else /usr/bin/mktemp "$template"; fi
        ;;
    xcrun) printf '/fake-sdk\n' ;;
    swiftc|lipo)
        [ "$RELEASE_TEST_FAIL" != compile ] || exit 91
        output=''
        while [ "$#" -gt 0 ]; do
            case "$1" in
                -o|-output) output=$2; shift 2 ;;
                *) shift ;;
            esac
        done
        allowed_path "$output"
        printf 'binary fixture\n' > "$output"
        ;;
    codesign)
        app=${@: -1}
        allowed_path "$app"
        if [ "$1" = --verify ]; then
            [ "$RELEASE_TEST_FAIL" != verify ] || exit 92
            [ -e "$app/Contents/_CodeSignature/fixture" ] || exit 93
            requirement=''
            while [ "$#" -gt 0 ]; do
                case "$1" in
                    -R|--test-requirement) requirement=$2; shift 2 ;;
                    *) shift ;;
                esac
            done
            if [ -n "$requirement" ]; then
                case "$requirement" in =*) ;; *) exit 104 ;; esac
                printf '%s\n' "$requirement" > "$RELEASE_TEST_CASE/requirement"
                [ "$RELEASE_TEST_FAIL" != certificate-type ] || exit 94
            fi
        else
            [ "$RELEASE_TEST_FAIL" != sign ] || exit 95
            identity='' timestamp=default runtime='' entitlements=''
            while [ "$#" -gt 0 ]; do
                case "$1" in
                    --sign) identity=$2; shift 2 ;;
                    --timestamp) timestamp=secure; shift ;;
                    --timestamp=none) timestamp=none; shift ;;
                    --options) runtime=$2; shift 2 ;;
                    --entitlements) entitlements=$2; shift 2 ;;
                    *) shift ;;
                esac
            done
            [ "$runtime" = runtime ] && [ "$entitlements" = WindowLayout/WindowLayout.entitlements ] || exit 96
            /bin/mkdir -p "$app/Contents/_CodeSignature"
            printf '%s\n' "$identity" > "$app/Contents/_CodeSignature/fixture"
            printf '%s\n' "$identity" > "$RELEASE_TEST_CASE/signed-identity"
            printf '%s\n' "$timestamp" > "$RELEASE_TEST_CASE/timestamp"
        fi
        ;;
    xattr) allowed_path "${@: -1}" ;;
    ditto)
        [ "$1" = --noextattr ] && [ "$2" = --noacl ] || exit 97
        allowed_path "$3"
        allowed_path "$4"
        /usr/bin/ditto "$@"
        ;;
    hdiutil)
        case "$1" in
            create)
                [ "$RELEASE_TEST_FAIL" != image-create ] || exit 98
                allowed_path "${@: -1}"
                printf 'new verified DMG\n' > "${@: -1}"
                ;;
            verify) [ "$RELEASE_TEST_FAIL" != image-verify ] || exit 99 ;;
            *) exit 100 ;;
        esac
        ;;
    cp|mv|mkdir|rm)
        for arg in "$@"; do case "$arg" in -*) ;; *) allowed_path "$arg" ;; esac; done
        if [ "$name" = cp ] && [[ "${@: -1}" == "$RELEASE_TEST_CASE/release/"* || "${@: -1}" == release/* ]]; then
            case "$RELEASE_TEST_FAIL" in
                copy) printf 'partial copy\n' > "${@: -1}"; exit 102 ;;
                copy-corrupt) printf 'corrupt copy\n' > "${@: -1}"; exit 0 ;;
            esac
        fi
        "/bin/$name" "$@"
        ;;
    *) exit 103 ;;
esac
STUB
    chmod +x "$FIXTURE/bin/build-tool" || return 1
    local tool
    for tool in mktemp xcrun swiftc lipo codesign xattr ditto hdiutil cp mv mkdir rm open pkill pgrep killall gh git; do
        ln -sf build-tool "$FIXTURE/bin/$tool" || return 1
    done
    cat > "$FIXTURE/scripts/check_signing_continuity.sh" <<'STUB'
#!/bin/bash
set -eu
[ "$#" -eq 2 ] && [ -d "$1" ] && [ -d "$2" ] || exit 105
printf 'continuity %s\n' "$*" >> "$RELEASE_TEST_TOOL_LOG"
printf '%s\n' "$1" > "$RELEASE_TEST_CASE/checked-previous"
printf '%s\n' "$2" > "$RELEASE_TEST_CASE/checked-candidate"
[ "$RELEASE_TEST_FAIL" != continuity ] || exit 106
STUB
    chmod +x "$FIXTURE/scripts/check_signing_continuity.sh"
}

assert_release_preserved() {
    cmp -s "$FIXTURE/original-dmg" "$FIXTURE/release/WindowLayout.dmg" \
        && cmp -s "$FIXTURE/original-cask" "$CASK" \
        && [ "$(cat "$FIXTURE/WindowLayout.app/untouched")" = 'keep dev app' ] \
        || fail "Failed release changed an existing artifact"
}

reject_signing() {
    make_fixture || return 1
    TEST_IDENTITY="$1"
    shift
    execute_cli --tag v1.1.3 "$@"
    [ "$CLI_STATUS" -ne 0 ] || fail "Invalid signing configuration succeeded" || return 1
    assert_untouched
}

release_signing() {
    make_fixture || return 1
    TEST_IDENTITY="$1"
    local expected_timestamp="$2"
    shift 2
    enable_build_stubs || return 1
    printf 'printf unexpected > local-signing-was-sourced\nWL_SIGN_IDENTITY="Apple Development: Local Default (OTHER)"\n' \
        > "$FIXTURE/.signing.local"
    execute_cli --tag v1.1.3-rc.3 "$@"
    [ "$CLI_STATUS" -eq 0 ] || { cat "$CLI_OUTPUT" >&2; fail "Stubbed release failed"; return 1; }
    [ "$(cat "$FIXTURE/signed-identity")" = "${TEST_IDENTITY:--}" ] \
        && [ "$(cat "$FIXTURE/timestamp")" = "$expected_timestamp" ] \
        && [ ! -e "$FIXTURE/local-signing-was-sourced" ] \
        && [ "$(cat "$FIXTURE/release/WindowLayout.dmg")" = 'new verified DMG' ] \
        && [ "$(cat "$FIXTURE/WindowLayout.app/untouched")" = 'keep dev app' ] \
        && cmp -s "$FIXTURE/original-cask" "$CASK" \
        && [ -z "$(ls -A "$FIXTURE/tmp")" ] \
        || fail "Release signing or artifact isolation failed" || return 1
    ! grep -Eq '^(open|pkill|pgrep|killall|gh|git) ' "$FIXTURE/tool-calls" \
        || fail "Release invoked a lifecycle or publication tool" || return 1
    if [ "$expected_timestamp" = secure ]; then
        [ -f "$FIXTURE/requirement" ] || fail "Developer ID requirement was never checked" || return 1
        local required
        for required in 'com.windowlayout.app' 'anchor apple generic' '1.2.840.113635.100.6.2.6' '1.2.840.113635.100.6.1.13'; do
            grep -F "$required" "$FIXTURE/requirement" >/dev/null \
                || fail "Incomplete Developer ID requirement" || return 1
        done
        grep -Ei 'migration.*(access|consent)|grant.*(access|consent)' "$CLI_OUTPUT" >/dev/null \
            || fail "Identity migration omitted the renewed-consent warning" || return 1
        [ ! -e "$FIXTURE/checked-previous" ] || fail "Migration unexpectedly ran the continuity check" || return 1
    else
        [ ! -e "$FIXTURE/requirement" ] || fail "Ad-hoc signing was checked as Developer ID" || return 1
    fi
    local required
    for required in --all-architectures --deep --strict; do
        grep '^codesign --verify ' "$FIXTURE/tool-calls" | grep -F -- "$required" >/dev/null \
            || fail "Incomplete signature verification" || return 1
    done
    grep '^swiftc ' "$FIXTURE/tool-calls" | grep -F -- ' -O ' >/dev/null \
        && grep -F 'hdiutil verify ' "$FIXTURE/tool-calls" >/dev/null \
        || fail "Optimized build or image verification was omitted"
}

local_selfsigned_release() {
    release_signing 'WindowLayout Local Release' none --identity-migration || return 1
    grep '^codesign --force ' "$FIXTURE/tool-calls" \
        | grep -F -- '--sign WindowLayout Local Release' >/dev/null \
        || fail "Local identity was not handed to codesign" || return 1
}

release_failure() {
    make_fixture || return 1
    enable_build_stubs || return 1
    TEST_IDENTITY=0123456789ABCDEF0123456789ABCDEF01234567
    BUILD_FAILURE="$1"
    execute_cli --tag v1.1.3-rc.3 --identity-migration
    [ "$CLI_STATUS" -ne 0 ] || fail "Expected release failure was ignored" || return 1
    assert_release_preserved || return 1
    [ -z "$(ls -A "$FIXTURE/tmp")" ] \
        && [ -z "$(find "$FIXTURE/release" -name '.WindowLayout.dmg.*' -print)" ] \
        || fail "Failed release left staging files" || return 1
    case "$BUILD_FAILURE" in
        sign|verify|certificate-type)
            ! grep -F 'hdiutil create ' "$FIXTURE/tool-calls" >/dev/null \
                || fail "Rejected signature was packaged"
            ;;
    esac
}

reject_continuity() {
    make_fixture || return 1
    TEST_IDENTITY='Developer ID Application: Test (FAKE)'
    local previous="$FIXTURE/previous app"
    mkdir "$previous" || return 1
    local args=(--tag v1.1.3-rc.3)
    case "$1" in
        missing) ;;
        missing-value) args+=(--previous-app) ;;
        nonexistent) args+=(--previous-app "$FIXTURE/missing.app" --dry-run) ;;
        conflicting) args+=(--previous-app "$previous" --identity-migration --dry-run) ;;
        duplicate-previous) args+=(--previous-app "$previous" --previous-app "$previous" --dry-run) ;;
        duplicate-migration) args+=(--identity-migration --identity-migration --dry-run) ;;
        ad-hoc-previous) TEST_IDENTITY=''; args+=(--ad-hoc --previous-app "$previous" --dry-run) ;;
        ad-hoc-migration) TEST_IDENTITY=''; args+=(--ad-hoc --identity-migration --dry-run) ;;
        *) return 1 ;;
    esac
    execute_cli "${args[@]}"
    [ "$CLI_STATUS" -ne 0 ] || fail "Invalid continuity configuration succeeded" || return 1
    assert_untouched
}

make_previous_app() {
    local plist="$1/Contents/Info.plist"
    mkdir -p "$1/Contents" || return 1
    cp "$FIXTURE/WindowLayout/Info.plist" "$plist" || return 1
    /usr/bin/plutil -replace CFBundleVersion -string "$2" "$plist" || return 1
    if [ -n "${3-}" ]; then
        /usr/bin/plutil -replace WLUpdatePublicKey -string "$3" "$plist" || return 1
    fi
}

continuity_release() {
    make_fixture || return 1
    enable_build_stubs || return 1
    TEST_IDENTITY='Developer ID Application: Test (FAKE)'
    BUILD_FAILURE="$1"
    local previous="$FIXTURE/previous app"
    make_previous_app "$previous" 5 "${2-}" || return 1
    TEST_UPDATE_KEY="${3-}"
    printf 'keep previous app\n' > "$previous/untouched"
    execute_cli --tag v1.1.3-rc.3 --previous-app "$previous"
    [ "$(cat "$FIXTURE/checked-previous")" = "$previous" ] \
        && [[ "$(cat "$FIXTURE/checked-candidate")" == "$FIXTURE/tmp/"*/WindowLayout.app ]] \
        && [ "$(cat "$previous/untouched")" = 'keep previous app' ] \
        && [ -z "$(ls -A "$FIXTURE/tmp")" ] \
        || fail "Continuity checker arguments or artifact isolation failed" || return 1
    if [ "$BUILD_FAILURE" = continuity ]; then
        [ "$CLI_STATUS" -ne 0 ] || fail "Failed continuity check was ignored" || return 1
        assert_release_preserved || return 1
        ! grep -F 'hdiutil create ' "$FIXTURE/tool-calls" >/dev/null \
            || fail "Incompatible release was packaged"
    else
        [ "$CLI_STATUS" -eq 0 ] \
            && [ "$(cat "$FIXTURE/release/WindowLayout.dmg")" = 'new verified DMG' ] \
            || { cat "$CLI_OUTPUT" >&2; fail "Compatible release failed"; return 1; }
    fi
}

reject_metadata() {
    make_fixture || return 1
    local previous="$FIXTURE/previous app"
    make_previous_app "$previous" "$1" "$2" || return 1
    TEST_IDENTITY='WindowLayout Local Release'
    TEST_UPDATE_KEY="$3"
    execute_cli --tag v1.1.3-rc.5 --previous-app "$previous" --dry-run
    [ "$CLI_STATUS" -ne 0 ] && grep -F "$4" "$CLI_OUTPUT" >/dev/null \
        || { cat "$CLI_OUTPUT" >&2; fail "Invalid update metadata passed preflight"; return 1; }
    assert_untouched
}

check_version_change() {
    make_fixture || return 1
    local previous="$FIXTURE/previous app"
    make_previous_app "$previous" 5 || return 1
    /usr/bin/plutil -replace CFBundleShortVersionString -string "$1" "$previous/Contents/Info.plist" || return 1
    /usr/bin/plutil -replace CFBundleShortVersionString -string "$2" "$FIXTURE/WindowLayout/Info.plist" || return 1
    execute_cli --tag "v$2-rc.5" --previous-app "$previous" --dry-run
    if [ "$3" = allow ]; then
        [ "$CLI_STATUS" -eq 0 ] || { cat "$CLI_OUTPUT" >&2; fail "Rejected $1 → $2"; return 1; }
    else
        [ "$CLI_STATUS" -ne 0 ] && grep -F CFBundleShortVersionString "$CLI_OUTPUT" >/dev/null \
            || { cat "$CLI_OUTPUT" >&2; fail "Expected a version error for $1 → $2"; return 1; }
    fi
    assert_untouched
}

check_migration_example() {
    # Check the documented command without executing any Markdown as a shell script.
    awk '
        /^: .*WL_UPDATE_PUBLIC_KEY/ { checked = 1 }
        checked && /^export WL_UPDATE_PUBLIC_KEY$/ { exported = 1 }
        checked && /\.\/make_release\.sh/ { found = exported; exit }
        END { exit !found }
    ' "$REPO_ROOT/CONTRIBUTING.md" || fail "Export the public key before invoking the Developer ID migration build"
}

manifest_key_binding() {
    make_fixture || return 1
    local app="$FIXTURE/Previous.app" key="$FIXTURE/test-key" tool="$FIXTURE/sign-update"
    local output="$FIXTURE/update.json" public_key
    # Use only a disposable key and a synthetic archive, never a real signing identity.
    swiftc "$REPO_ROOT/scripts/sign_update.swift" -o "$tool" || return 1
    public_key=$("$tool" new-key "$key") || return 1
    make_previous_app "$app" 5 || return 1
    local plist="$app/Contents/Info.plist"
    /usr/bin/plutil -replace CFBundleIdentifier -string com.windowlayout.app "$plist" || return 1
    /usr/bin/plutil -replace LSMinimumSystemVersion -string 13.0 "$plist" || return 1
    local args=(manifest "$key" "$FIXTURE/release/WindowLayout.dmg" "$app"
        https://github.com/sylpht/WindowLayout/releases/download/v1.1.3/WindowLayout.dmg
        stable 2099-01-01T00:00:00Z "$output")
    printf 'existing metadata\n' > "$output"
    local candidate
    for candidate in '' "$OTHER_KEY"; do
        if [ -n "$candidate" ]; then
            /usr/bin/plutil -replace WLUpdatePublicKey -string "$candidate" "$plist" || return 1
        fi
        if "$tool" "${args[@]}" > "$CLI_OUTPUT" 2>&1; then
            fail "Signed a manifest for a missing or mismatched update key"; return 1
        fi
        grep -F WLUpdatePublicKey "$CLI_OUTPUT" >/dev/null && [ "$(cat "$output")" = 'existing metadata' ] \
            || { cat "$CLI_OUTPUT" >&2; fail "Wrong key must preserve existing metadata"; return 1; }
    done
    /usr/bin/plutil -replace WLUpdatePublicKey -string "$public_key" "$plist" || return 1
    "$tool" "${args[@]}" || return 1
    /usr/bin/plutil -extract signature raw -expect string "$output" >/dev/null
}

assert_untouched() {
    [ ! -e "$FIXTURE/tool-calls" ] || fail "Planning invoked a build/publication tool" || return 1
    cmp -s "$FIXTURE/original-dmg" "$FIXTURE/release/WindowLayout.dmg" \
        || fail "Planning changed an existing release asset" || return 1
    cmp -s "$FIXTURE/original-cask" "$CASK" \
        || fail "Planning changed the stable cask" || return 1
}

reject_cli() {
    make_fixture || return 1
    execute_cli "$@"
    [ "$CLI_STATUS" -ne 0 ] || fail "Expected invalid arguments to fail: $*" || return 1
    assert_untouched
}

plan_release() {
    local tag="$1"
    shift
    make_fixture || return 1
    execute_cli --tag "$tag" --dry-run "$@"
    [ "$CLI_STATUS" -eq 0 ] || { cat "$CLI_OUTPUT" >&2; fail "Dry-run failed"; return 1; }
    assert_untouched || return 1
    if [[ " $* " != *' --ad-hoc '* ]]; then
        grep -F 'WL_SIGN_IDENTITY is required' "$CLI_OUTPUT" >/dev/null \
            || fail "Dry-run hid the missing distribution identity" || return 1
        grep -F -- '--previous-app or --identity-migration is required' "$CLI_OUTPUT" >/dev/null \
            || fail "Dry-run hid the missing continuity policy" || return 1
    fi
    local command
    command=$(grep 'gh release create' "$CLI_OUTPUT") || fail "No release command in plan" || return 1
    case "$command" in
        *"$tag"*) ;;
        *) fail "Release plan lost its explicit tag"; return 1 ;;
    esac
    case "$tag" in
        *-*)
            [[ "$command" == *--prerelease* && "$command" == *--latest=false* ]] \
                || fail "Prerelease flags missing" || return 1
            ;;
        *)
            [[ "$command" != *--prerelease* ]] || fail "Stable release marked prerelease" || return 1
            ;;
    esac
}

missing_cask() {
    make_fixture || return 1
    rm "$CASK" || return 1
    execute_cli --tag v1.1.3 --ad-hoc --update-cask --dry-run
    [ "$CLI_STATUS" -ne 0 ] || fail "Missing opt-in cask was accepted" || return 1
    [ ! -e "$CASK" ] && [ ! -e "$FIXTURE/tool-calls" ] \
        && cmp -s "$FIXTURE/original-dmg" "$FIXTURE/release/WindowLayout.dmg" \
        || fail "Missing-cask validation had side effects"
}

plan_without_cask() {
    make_fixture || return 1
    mv "$CASK" "$FIXTURE/saved-cask" || return 1
    execute_cli --tag v1.1.3-rc.2 --dry-run
    [ "$CLI_STATUS" -eq 0 ] && [ ! -e "$CASK" ] && [ ! -e "$FIXTURE/tool-calls" ] \
        && cmp -s "$FIXTURE/original-dmg" "$FIXTURE/release/WindowLayout.dmg" \
        && cmp -s "$FIXTURE/original-cask" "$FIXTURE/saved-cask" \
        || fail "RC planning without a cask failed or changed files" || return 1
    grep -F 'gh release create "v1.1.3-rc.2"' "$CLI_OUTPUT" \
        | grep -F -- '--prerelease --latest=false' >/dev/null \
        || fail "No complete prerelease command without a tap checkout"
}

helper_skips_cask() {
    make_fixture || return 1
    source "$FIXTURE/scripts/release_policy.sh" || return 1
    configure_release "$1" 1.1.3 0 || return 1
    update_release_cask "$CASK" "$NEW_SHA" || return 1
    [ "$CASK_BUMPED" = 0 ] && cmp -s "$FIXTURE/original-cask" "$CASK" \
        || fail "Non-opt-in release changed the cask"
}

helper_rejects_prerelease_opt_in() {
    make_fixture || return 1
    source "$FIXTURE/scripts/release_policy.sh" || return 1
    if configure_release v1.1.3-rc.2 1.1.3 1; then
        fail "Helper allowed prerelease stable-cask opt-in"; return 1
    fi
    cmp -s "$FIXTURE/original-cask" "$CASK" || fail "Rejected configuration changed the cask"
}

helper_stable_update() {
    make_fixture || return 1
    source "$FIXTURE/scripts/release_policy.sh" || return 1
    configure_release v1.1.3 1.1.3 1 || return 1
    update_release_cask "$CASK" "$NEW_SHA" || return 1
    [ "$CASK_BUMPED" = 1 ] || fail "Stable opt-in did not report an update" || return 1
    write_cask "$FIXTURE/expected-cask" 1.1.3 || return 1
    sed "s/$OLD_SHA/$NEW_SHA/" "$FIXTURE/expected-cask" > "$FIXTURE/expected-updated-cask" || return 1
    cmp -s "$FIXTURE/expected-updated-cask" "$CASK" \
        || fail "Stable update changed unexpected content or omitted version/SHA"
}

helper_same_version() {
    make_fixture || return 1
    write_cask "$CASK" 1.1.3 || return 1
    cp "$CASK" "$FIXTURE/same-version-cask" || return 1
    source "$FIXTURE/scripts/release_policy.sh" || return 1
    configure_release v1.1.3 1.1.3 1 || return 1
    update_release_cask "$CASK" "$NEW_SHA" || return 1
    [ "$CASK_BUMPED" = 0 ] && cmp -s "$FIXTURE/same-version-cask" "$CASK" \
        || fail "Same-version rebuild replaced the published cask SHA"
}

helper_write_failure() {
    make_fixture || return 1
    source "$FIXTURE/scripts/release_policy.sh" || return 1
    configure_release v1.1.3 1.1.3 1 || return 1
    cat > "$FIXTURE/bin/sed" <<'EOF'
#!/bin/bash
if [ "$1" = -i ]; then exit 96; fi
exec /usr/bin/sed "$@"
EOF
    chmod +x "$FIXTURE/bin/sed" || return 1
    if PATH="$FIXTURE/bin:$PATH" update_release_cask "$CASK" "$NEW_SHA"; then
        fail "Cask write failure reported success"; return 1
    fi
    [ "$CASK_BUMPED" = 0 ] && cmp -s "$FIXTURE/original-cask" "$CASK" \
        || fail "Failed write reported an update or changed the cask"
}

helper_invalid_sha() {
    make_fixture || return 1
    write_cask "$CASK" "${2:-1.1.2}" || return 1
    case "$1" in
        missing) sed '/sha256/d' "$CASK" > "$FIXTURE/invalid-cask" || return 1 ;;
        duplicate) awk '/sha256/ { print } { print }' "$CASK" > "$FIXTURE/invalid-cask" || return 1 ;;
    esac
    cp "$FIXTURE/invalid-cask" "$CASK" || return 1
    source "$FIXTURE/scripts/release_policy.sh" || return 1
    configure_release v1.1.3 1.1.3 1 || return 1
    if update_release_cask "$CASK" "$NEW_SHA"; then
        fail "Cask with $1 SHA field was accepted"; return 1
    fi
    [ "$CASK_BUMPED" = 0 ] && cmp -s "$FIXTURE/invalid-cask" "$CASK" \
        || fail "Invalid cask was changed"
}

test_case() {
    local name="$1"
    shift
    if ( "$@" ); then
        PASSED=$((PASSED + 1))
        printf 'PASS %s\n' "$name"
    else
        FAILED=$((FAILED + 1))
        printf 'FAIL %s\n' "$name" >&2
    fi
}

test_case "tag is required" reject_cli --dry-run
test_case "tag value is required" reject_cli --tag --dry-run
test_case "tag requires v prefix" reject_cli --tag 1.1.3-rc.2 --dry-run
test_case "malformed tag rejected" reject_cli --tag 'v1.1.3;invalid' --dry-run
test_case "leading-zero numeric prerelease identifier rejected" reject_cli --tag v1.1.3-rc.02 --dry-run
test_case "mismatched numeric bundle version rejected" reject_cli --tag v1.1.4-rc.2 --dry-run
test_case "unknown options rejected" reject_cli --tag v1.1.3 --unknown --dry-run
test_case "prerelease plan preserves tag and leaves stable cask untouched" plan_release v1.1.3-rc.2
test_case "prerelease stable-cask opt-in rejected before work" reject_cli --tag v1.1.3-rc.2 --update-cask --dry-run
test_case "stable plan requires no cask mutation by default" plan_release v1.1.3
test_case "stable opt-in dry-run still leaves files untouched" plan_release v1.1.3 --ad-hoc --update-cask
test_case "stable opt-in requires an existing cask" missing_cask
test_case "prerelease plan works without a local cask" plan_without_cask
test_case "helper leaves prerelease cask untouched" helper_skips_cask v1.1.3-rc.2
test_case "helper leaves stable cask untouched without opt-in" helper_skips_cask v1.1.3
test_case "helper rejects prerelease stable-cask opt-in" helper_rejects_prerelease_opt_in
test_case "stable opt-in updates only cask version and SHA" helper_stable_update
test_case "same-version rebuild preserves existing cask SHA" helper_same_version
test_case "cask write failure does not report success" helper_write_failure
test_case "missing cask SHA rejected before mutation" helper_invalid_sha missing
test_case "duplicate cask SHA rejected before mutation" helper_invalid_sha duplicate
test_case "same-version cask with missing SHA is rejected" helper_invalid_sha missing 1.1.3
test_case "same-version cask with duplicate SHA is rejected" helper_invalid_sha duplicate 1.1.3
test_case "release requires an explicit distribution identity before work" reject_signing ''
test_case "implicit ad-hoc identity is rejected before work" reject_signing '-'
test_case "migration cannot enable implicit ad-hoc signing" reject_signing '-' --identity-migration
test_case "planning rejects implicit ad-hoc migration" reject_signing '-' --identity-migration --dry-run
test_case "Apple Development identity is rejected before work" reject_signing 'Apple Development: Test (FAKE)'
test_case "malformed certificate fingerprint is rejected before work" reject_signing 0123456789ABCDEF
test_case "ad-hoc mode rejects a conflicting distribution identity" reject_signing 'Developer ID Application: Test (FAKE)' --ad-hoc
test_case "signed release cannot precompute a cask SHA before notarization" reject_signing 'Developer ID Application: Test (FAKE)' --identity-migration --update-cask
test_case "signed cask update is rejected during dry-run planning" reject_signing 'Developer ID Application: Test (FAKE)' --identity-migration --update-cask --dry-run
test_case "named Developer ID signs the release with a secure timestamp" release_signing 'Developer ID Application: Test (FAKE)' secure --identity-migration
test_case "certificate fingerprint is preserved and checked as Developer ID" release_signing 0123456789ABCDEF0123456789ABCDEF01234567 secure --identity-migration
test_case "local self-signed release signs offline without the Apple-anchor requirement" local_selfsigned_release
test_case "ad-hoc test release requires explicit opt-in and disables timestamps" release_signing '' none --ad-hoc
test_case "explicit ad-hoc identity is accepted only with its opt-in flag" release_signing '-' none --ad-hoc
test_case "compilation failure preserves the previous release" release_failure compile
test_case "signing failure preserves the previous release" release_failure sign
test_case "strict verification failure prevents packaging" release_failure verify
test_case "non-distribution certificate is rejected by artifact verification" release_failure certificate-type
test_case "image creation failure preserves the previous release" release_failure image-create
test_case "image verification failure preserves the previous release" release_failure image-verify
test_case "failed output copy preserves the previous release" release_failure copy
test_case "corrupt output copy preserves the previous release" release_failure copy-corrupt
test_case "normal release requires a previous app or explicit migration before work" reject_continuity missing
test_case "previous-app flag requires a path" reject_continuity missing-value
test_case "nonexistent previous app is rejected even while planning" reject_continuity nonexistent
test_case "comparison and migration flags are mutually exclusive" reject_continuity conflicting
test_case "repeated previous-app flag is rejected" reject_continuity duplicate-previous
test_case "repeated identity-migration flag is rejected" reject_continuity duplicate-migration
test_case "ad-hoc diagnostic rejects a previous-app comparison" reject_continuity ad-hoc-previous
test_case "ad-hoc diagnostic rejects an identity migration flag" reject_continuity ad-hoc-migration
test_case "normal update checks its previous app with spaces in its path" continuity_release ''
test_case "an older app without a feed can adopt a valid update key" continuity_release '' '' "$TEST_KEY"
test_case "a normal update preserves its feed key" continuity_release '' "$TEST_KEY" "$TEST_KEY"
test_case "reused build numbers are rejected" reject_metadata 6 '' '' CFBundleVersion
test_case "lower build numbers are rejected" reject_metadata 7 '' '' CFBundleVersion
test_case "malformed previous builds fail closed" reject_metadata 05 '' '' CFBundleVersion
test_case "an RC may increase its build at the same version" check_version_change 1.1.3 1.1.3 allow
test_case "a higher build cannot downgrade the patch version" check_version_change 1.1.4 1.1.3 reject
test_case "a two-digit patch is newer than a single-digit patch" check_version_change 1.1.9 1.1.10 allow
test_case "a patch increase cannot hide a minor downgrade" check_version_change 1.10.0 1.9.99 reject
test_case "a major upgrade may reset both lower components" check_version_change 1.99.99 2.0.0 allow
test_case "a major downgrade is never an update" check_version_change 2.0.0 1.99.99 reject
test_case "legacy version 1.1.2 without a feed remains upgradable" check_version_change 1.1.2 1.1.3 allow
test_case "two-component app versions are invalid even for a previous app" check_version_change 1.1 1.1.3 reject
test_case "previous version components must be canonical" check_version_change 1.01.3 1.1.3 reject
test_case "version components follow the updater's nine-digit limit" check_version_change 1.1.3 1.1.1000000000 reject
test_case "the Developer ID example exports the key for the build process" check_migration_example
test_case "a previous update key cannot be dropped" reject_metadata 5 "$TEST_KEY" '' WLUpdatePublicKey
test_case "a previous update key cannot be replaced" reject_metadata 5 "$TEST_KEY" "$OTHER_KEY" WLUpdatePublicKey
test_case "new update keys must be 32 bytes" reject_metadata 5 '' YWJj WLUpdatePublicKey
test_case "manifest signer must match the embedded key" manifest_key_binding
test_case "failed continuity check preserves the previous release and prevents packaging" continuity_release continuity

printf '\nRelease tooling: %s passed, %s failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
