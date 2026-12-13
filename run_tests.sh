#!/bin/bash
# Compile and run the test suite.

set -e
cd "$(dirname "$0")"

SDK=$(xcrun --show-sdk-path --sdk macosx)
TARGET="$(uname -m)-apple-macos13.0"

swiftc \
  WindowLayout/Log.swift \
  WindowLayout/ErrorReporter.swift \
  WindowLayout/Localization.swift \
  WindowLayout/Geometry.swift \
  WindowLayout/DisplayPlacement.swift \
  WindowLayout/WindowSnapshot.swift \
  WindowLayout/ProfileFileStore.swift \
  WindowLayout/DisplayProfile.swift \
  WindowLayout/iCloudSync.swift \
  WindowLayout/RestoreDiagnostics.swift \
  WindowLayout/RestoreFramePlan.swift \
  WindowLayout/RestoreScheduler.swift \
  WindowLayout/RestoreLifecycle.swift \
  WindowLayout/SnapshotMatchPool.swift \
  WindowLayout/PreviewLayout.swift \
  WindowLayout/LayoutManager.swift \
  Tests/RestoreSchedulerTests.swift \
  Tests/RestoreFramePlanTests.swift \
  Tests/RestoreLifecycleTests.swift \
  Tests/SnapshotMatchPoolTests.swift \
  Tests/main.swift \
  -sdk "$SDK" \
  -target "$TARGET" \
  -o TestRunner

./TestRunner

swiftc \
  WindowLayout/WindowSnapshot.swift \
  WindowLayout/ProfileFileStore.swift \
  WindowLayout/iCloudSync.swift \
  Tests/sync_safety.swift \
  -sdk "$SDK" -target "$TARGET" -o SyncSafetyRunner
./SyncSafetyRunner

swiftc \
  WindowLayout/Log.swift \
  WindowLayout/ErrorReporter.swift \
  WindowLayout/Localization.swift \
  WindowLayout/Geometry.swift \
  WindowLayout/DisplayPlacement.swift \
  WindowLayout/WindowSnapshot.swift \
  WindowLayout/ProfileFileStore.swift \
  WindowLayout/DisplayProfile.swift \
  WindowLayout/iCloudSync.swift \
  WindowLayout/RestoreDiagnostics.swift \
  WindowLayout/RestoreFramePlan.swift \
  WindowLayout/SnapshotMatchPool.swift \
  WindowLayout/PreviewLayout.swift \
  WindowLayout/LayoutManager.swift \
  Tests/storage_safety/main.swift \
  -sdk "$SDK" -target "$TARGET" -o StorageSafetyRunner
./StorageSafetyRunner

swiftc \
  WindowLayout/Geometry.swift \
  WindowLayout/WindowSnapshot.swift \
  WindowLayout/DisplayPlacement.swift \
  WindowLayout/ProfileFileStore.swift \
  WindowLayout/iCloudSync.swift \
  Tests/display_placement.swift \
  -sdk "$SDK" -target "$TARGET" -o DisplayPlacementRunner
./DisplayPlacementRunner

bash Tests/release_tooling.sh

bash Tests/signing_continuity.sh

bash Tests/dev_packaging.sh

bash Tests/update_feed/run.sh

bash Tests/update_recovery/run.sh

bash Tests/preview/run.sh

bash Tests/error_report_ui/run.sh
bash Tests/error_reporting/run.sh
/usr/bin/python3 -B -m unittest discover -s tools/error_reports
