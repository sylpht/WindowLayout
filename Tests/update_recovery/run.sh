#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

TEST_DIR=$(mktemp -d /tmp/WindowLayoutRecoveryChecks.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
SDK=$(xcrun --show-sdk-path --sdk macosx)
TARGET="$(uname -m)-apple-macos13.0"

swiftc WindowLayout/Log.swift WindowLayout/ErrorReporter.swift WindowLayout/UpdateFeed.swift WindowLayout/UpdateInstaller.swift \
    Tests/update_recovery/main.swift -sdk "$SDK" -target "$TARGET" -o "$TEST_DIR/checks"
"$TEST_DIR/checks"
