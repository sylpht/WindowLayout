#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/windowlayout-preview.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Tests/preview/Stubs.swift WindowLayout/Localization.swift \
  WindowLayout/Geometry.swift WindowLayout/DisplayPlacement.swift WindowLayout/WindowSnapshot.swift \
  WindowLayout/ProfileFileStore.swift WindowLayout/DisplayProfile.swift WindowLayout/iCloudSync.swift \
  WindowLayout/RestoreDiagnostics.swift WindowLayout/SnapshotMatchPool.swift WindowLayout/PreviewLayout.swift \
  WindowLayout/RestoreFramePlan.swift WindowLayout/LayoutManager.swift Tests/preview/main.swift \
  -target "$(uname -m)-apple-macos13.0" -o "$TEST_DIR/PreviewTests"
"$TEST_DIR/PreviewTests"
