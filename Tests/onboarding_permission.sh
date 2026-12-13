#!/bin/bash
# Run the Welcome and access regressions on a logged-in macOS session.
# AppKit windows stay hidden. The tests never launch the app or call the real AX API.
set -euo pipefail
cd "$(dirname "$0")/.."
SDK=$(xcrun --show-sdk-path --sdk macosx)
TEST_DIR=$(mktemp -d /tmp/windowlayout-onboarding-test.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
SOURCES=()
for source in WindowLayout/*.swift; do
    if [ "$source" != WindowLayout/main.swift ]; then SOURCES+=("$source"); fi
done
swiftc -D WL_ACCESS_TEST -parse-as-library "${SOURCES[@]}" Tests/OnboardingPermissionTests.swift Tests/InterfaceTests.swift \
    Tests/AccessGuideTests.swift Tests/AccessRecoveryTests.swift \
    -sdk "$SDK" -target "$(uname -m)-apple-macos13.0" -o "$TEST_DIR/OnboardingPermissionTests"
"$TEST_DIR/OnboardingPermissionTests"
