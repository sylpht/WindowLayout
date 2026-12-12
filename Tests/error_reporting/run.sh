#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

TEST_DIR=$(mktemp -d /tmp/WindowLayoutReportChecks.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
SDK=$(xcrun --show-sdk-path --sdk macosx)
TARGET="$(uname -m)-apple-macos13.0"
mkdir "$TEST_DIR/home"

swiftc WindowLayout/ErrorReporter.swift Tests/error_reporting/main.swift \
    -sdk "$SDK" -target "$TARGET" -o "$TEST_DIR/app"
CFFIXED_USER_HOME="$TEST_DIR/home" /usr/bin/python3 -B Tests/error_reporting/transport.py "$TEST_DIR/app"
