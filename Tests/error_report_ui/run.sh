#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/windowlayout-report-ui.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc WindowLayout/RestoreDiagnostics.swift WindowLayout/Localization.swift \
  Tests/error_report_ui/main.swift -target "$(uname -m)-apple-macos13.0" -o "$TEST_DIR/ErrorReportUITests"
"$TEST_DIR/ErrorReportUITests"
