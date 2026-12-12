#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

TEST_DIR=$(mktemp -d /tmp/WindowLayoutFeedChecks.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
SDK=$(xcrun --show-sdk-path --sdk macosx)
TARGET="$(uname -m)-apple-macos13.0"
SOURCES=(WindowLayout/UpdateFeed.swift Tests/update_feed/main.swift)

swiftc "${SOURCES[@]}" -sdk "$SDK" -target "$TARGET" -o "$TEST_DIR/production"
"$TEST_DIR/production"
swiftc "${SOURCES[@]}" -sdk "$SDK" -target "$TARGET" -D WL_UPDATE_TEST -o "$TEST_DIR/test"
"$TEST_DIR/test"
