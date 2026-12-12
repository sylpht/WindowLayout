#!/bin/bash
# Test identity comparisons using fake signatures; no certificates or apps are used.
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
TEST_ROOT=$(mktemp -d /tmp/WindowLayoutContinuityTests.XXXXXX) || exit 1
TEST_ROOT=$(cd "$TEST_ROOT" && pwd -P) || exit 1
trap 'rm -rf "$TEST_ROOT"' EXIT
PASSED=0
FAILED=0

fail() { printf '    %s\n' "$*" >&2; return 1; }

fixture() {
    FIXTURE=$(mktemp -d "$TEST_ROOT/case.XXXXXX") || return 1
    mkdir -p "$FIXTURE/bin" "$FIXTURE/tmp" "$FIXTURE/previous app" "$FIXTURE/candidate app" || return 1
    cp "$REPO_ROOT/scripts/check_signing_continuity.sh" "$FIXTURE/check.sh" || return 1
    cat > "$FIXTURE/bin/tool" <<'STUB'
#!/bin/bash
set -eu
name=${0##*/}
printf '%s\n' "$name" >> "$CONT_TEST_CASE/tool-invocations"
case "$name" in
    mktemp)
        [ "$1" = -d ] || exit 91
        /usr/bin/mktemp -d "$CONT_TEST_CASE/tmp/${2##*/}"
        exit
        ;;
    rm)
        for arg in "$@"; do
            case "$arg" in -*) ;; "$CONT_TEST_CASE/tmp/"*) ;; *) exit 92 ;; esac
        done
        /bin/rm "$@"
        exit
        ;;
    codesign) ;;
    *) exit 93 ;;
esac

app=${@: -1}
case "$app" in
    "$CONT_TEST_CASE/previous app") role=previous ;;
    "$CONT_TEST_CASE/candidate app") role=candidate ;;
    *) exit 94 ;;
esac
operation=$1
arch='' requirement='' strict=0 deep=0 all_architectures=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --architecture) arch=$2; shift 2 ;;
        -R) requirement=$2; shift 2 ;;
        --strict) strict=1; shift ;;
        --deep) deep=1; shift ;;
        --all-architectures) all_architectures=1; shift ;;
        *) shift ;;
    esac
done

if [ "$operation" = --verify ] && [ -z "$requirement" ]; then
    [ "$all_architectures:$deep:$strict" = 1:1:1 ] || exit 101
    printf 'strict %s\n' "$role" >> "$CONT_TEST_CASE/calls"
    [ "$CONT_TEST_MODE" != invalid-signature ] || [ "$role" != candidate ] || exit 95
    exit
fi
case "$arch" in arm64|x86_64) ;; *) exit 96 ;; esac
identity="test.signer.$arch"
if [ "$CONT_TEST_MODE" = incompatible-x86 ] && [ "$role:$arch" = candidate:x86_64 ]; then
    identity="test.other.$arch"
fi

if [ "$operation" = --display ]; then
    printf 'display %s %s\n' "$role" "$arch" >> "$CONT_TEST_CASE/calls"
    if [ "$role:$arch" = candidate:x86_64 ]; then
        case "$CONT_TEST_MODE" in
            missing-architecture) exit 97 ;;
            empty-requirement) exit 0 ;;
            multiple-requirements) printf 'designated => identifier "test.extra"\n' ;;
        esac
    fi
    printf '# designated => identifier "%s"\n' "$identity"
elif [ "$operation" = --verify ] && [ -n "$requirement" ]; then
    [ "$deep:$strict" = 1:1 ] || exit 102
    printf 'compare %s %s\n' "$role" "$arch" >> "$CONT_TEST_CASE/calls"
    case "$requirement" in "$CONT_TEST_CASE/tmp/"*) ;; *) exit 98 ;; esac
    [ "$(cat "$requirement")" = "identifier \"$identity\"" ] || exit 99
else
    exit 100
fi
STUB
    chmod +x "$FIXTURE/bin/tool" || return 1
    local name
    for name in codesign mktemp rm; do ln -s tool "$FIXTURE/bin/$name" || return 1; done
}

run_checker() {
    if PATH="$FIXTURE/bin:$PATH" CONT_TEST_CASE="$FIXTURE" CONT_TEST_MODE="${MODE-}" \
        /bin/bash "$FIXTURE/check.sh" "$@" > "$FIXTURE/output" 2>&1; then
        CHECK_STATUS=0
    else
        CHECK_STATUS=$?
    fi
}

compatible() {
    fixture || return 1
    run_checker "$FIXTURE/previous app" "$FIXTURE/candidate app"
    [ "$CHECK_STATUS" -eq 0 ] || { cat "$FIXTURE/output" >&2; fail "Compatible identities failed"; return 1; }
    local role arch
    for role in previous candidate; do
        [ "$(grep -Fxc "strict $role" "$FIXTURE/calls")" = 1 ] || return 1
        for arch in arm64 x86_64; do
            [ "$(grep -Fxc "display $role $arch" "$FIXTURE/calls")" = 1 ] \
                && [ "$(grep -Fxc "compare $role $arch" "$FIXTURE/calls")" = 1 ] \
                || fail "A direction or architecture was skipped" || return 1
        done
    done
    [ -z "$(ls -A "$FIXTURE/tmp")" ] || fail "Comparison left temporary requirements"
}

reject_signature() {
    fixture || return 1
    MODE="$1"
    run_checker "$FIXTURE/previous app" "$FIXTURE/candidate app"
    [ "$CHECK_STATUS" -ne 0 ] || fail "Invalid signature comparison succeeded" || return 1
    [ -z "$(ls -A "$FIXTURE/tmp")" ] || fail "Failed comparison left temporary requirements" || return 1
    if [ "$MODE" = invalid-signature ]; then
        ! grep -Eq '^(display|compare) ' "$FIXTURE/calls" \
            || fail "Requirements were read before signature validation completed"
    fi
}

reject_arguments() {
    fixture || return 1
    case "$1" in
        missing) run_checker ;;
        missing-path) run_checker "$FIXTURE/absent.app" "$FIXTURE/candidate app" ;;
        same-path) run_checker "$FIXTURE/previous app" "$FIXTURE/previous app" ;;
        symlink)
            ln -s "$FIXTURE/previous app" "$FIXTURE/alias app" || return 1
            run_checker "$FIXTURE/previous app" "$FIXTURE/alias app"
            ;;
        *) return 1 ;;
    esac
    [ "$CHECK_STATUS" -ne 0 ] && [ ! -e "$FIXTURE/tool-invocations" ] \
        || fail "Invalid inputs reached signature tools"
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

test_case 'compatible identities are compared in both directions for each architecture' compatible
test_case 'an x86_64-only identity change is rejected' reject_signature incompatible-x86
test_case 'invalid strict signature stops before requirements are read' reject_signature invalid-signature
test_case 'a missing architecture is rejected' reject_signature missing-architecture
test_case 'an empty designated requirement is rejected' reject_signature empty-requirement
test_case 'multiple designated requirements are rejected' reject_signature multiple-requirements
test_case 'missing arguments are rejected before tools' reject_arguments missing
test_case 'missing app path is rejected before tools' reject_arguments missing-path
test_case 'comparing one app with itself is rejected before tools' reject_arguments same-path
test_case 'a symlink to the same app is rejected before tools' reject_arguments symlink

printf '\nSigning continuity: %s passed, %s failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
