#!/bin/bash
# Run the Welcome regression on a logged-in macOS session. The test creates
# an invisible AppKit window; it never opens the app or calls the real AX API.
set -euo pipefail
cd "$(dirname "$0")/.."
SDK=$(xcrun --show-sdk-path --sdk macosx)
TEST_DIR=$(mktemp -d /tmp/windowlayout-onboarding-test.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
SOURCES=()
for source in WindowLayout/*.swift; do
    if [ "$source" != WindowLayout/main.swift ]; then SOURCES+=("$source"); fi
done
swiftc -parse-as-library "${SOURCES[@]}" Tests/OnboardingPermissionTests.swift \
    -sdk "$SDK" -target "$(uname -m)-apple-macos13.0" -o "$TEST_DIR/OnboardingPermissionTests"
"$TEST_DIR/OnboardingPermissionTests"
