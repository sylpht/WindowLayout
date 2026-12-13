# Diagnose a restore failure

Diagnostics were introduced in `v1.1.3-rc.1` for [issue #2](https://github.com/sylpht/WindowLayout/issues/2).
Candidate `v1.1.3-rc.6` uses app version 1.1.3, build 25. The issue remains
open pending live results from a MacBook with two external displays.
WindowLayout restores positions on physical displays. It does not save or
change which Space a window belongs to.

## Controlled reproduction

1. Back up `~/Library/Application Support/WindowLayout/profiles.json` and keep the
   original layout. Check Accessibility permission for the build you are running;
   replacing an ad-hoc-signed build may require granting it again. Open
   **Help → Diagnostics** and record the actual build number and Accessibility status.
   If access is denied, stop here and report the status after reopening the
   menu and restarting the installed copy. Keep the original profile.
2. With Stage Manager off, use one ordinary, unminimized window from a different
   app on each physical display. Keep window titles unchanged. For this first
   experiment, keep the windows on the currently active desktops.
3. Save a **new** separate `issue-2-control-rc6` layout with this candidate. New
   profiles include display identities; old profiles cannot recover missing identities
   from a display index. Keep the original layout for comparison. Check the capture
   counts for the test apps; the total may exceed the test-window count if other
   eligible windows are open. Stop if the save fails. Move the test windows
   and select that layout manually. Then repeat after both moving and resizing
   the windows. Record each final display, position and size after animations finish.
   In **Preview and Select Windows…**, restore only one window and confirm that
   the other two stay where you put them.
4. Enable **Automatic window restore** and confirm Accessibility permission.
   If manual restore works, test app restart with displays already attached,
   then sleep/wake and display reconnect separately. Move the test windows again
   before each trial and allow 20 seconds after the last display change.
   After each automatic failure,
   wait for displays and apps to settle and try the same manual restore.
5. Record timestamps, affected apps, primary display and vertical alignment,
   connection or dock details, and whether the test windows were on active desktops.
   Report any separate Spaces behavior as a distinct observation.

If manual restore reports unresolved placement, check that the saved displays are
connected. A legacy layout is restored only when its original AX screen rectangle
still has a unique match; arrange windows and save a fresh layout if the topology
changed. Identical serial-zero monitors remain ambiguous even when their connector
UUIDs differ, including after resaving. A skipped window is logged instead of sent to an unrelated monitor.
If a sole serial-zero model has a different UUID after reconnect, WindowLayout can infer
its target from the unique matching model in both configurations. The log reports
`uniqueModelFallback`; this cannot distinguish replacing it with the same model.

WindowLayout only operates on existing AX windows; it does not reopen closed
documents or store or restore Space membership. A profile containing two window
records cannot restore an entire workspace with more windows. This does not
establish why capture included only two records: apps, exclusions, window states
and Accessibility availability need to be checked.

## Read the log

The file is `~/Library/Logs/WindowLayout/WindowLayout.log` (with one rotated `.log.1`).

| Field/message | Meaning |
|---|---|
| `App launched` | Version, build, initial Accessibility trust result and display signature |
| `autoRestore using … (N windows)` | A profile with N saved records was selected; no movement has been verified yet |
| `captureWindows` | Counts of available, skipped and captured windows, with captured counts by app |
| `capture screens` / `apply screens` | Screen array order, hardware identity and AppKit frames |
| `Auto-restore attempt` | Planned delay and measured time since scheduling for the attempt that ran |
| `reason=startup`, `wake`, `display-change`, `accessibility-granted` | Event that scheduled the automatic attempts |
| `manualRestore using …` | The hotkey selected a profile explicitly; pending automatic retries are cancelled |
| `placementUnresolved` | Saved record matched a window, but its target display could not be resolved safely; no AX setter was called for it |
| `notRunning`, `notRegular`, `excluded`, `axWindowsUnavailable` | Why saved records for an app were not processed |
| `titleMismatch` | No remaining snapshot matched the live title; this can also reflect a failed AXTitle read |
| `unconsumedSaved` | Saved records not matched to a live window across all running processes with this bundle ID; a matched record stays consumed even if placement or an AX write subsequently fails |
| `sizeAX`, `positionAX` | AX write return codes. Zero means macOS accepted a request. In RC5 and RC6, `skipped` indicates that no write was attempted for the attribute |
| `immediateChanged` | Frame changed by more than one point between reads immediately before/after the writes; unknown if either read is missing |
| `immediateTargetMatch` | Immediate frame readback matches the requested target within one point; unknown if unavailable |
| `immediateReadbackMissing` | Number of attempted windows with a missing before or after frame read; a window missing both counts once |
| `verifiedAfter`, `verifiedTargetMatch` | In RC5 and RC6, the later frame and its match within one point of the target. A missing final read counts as unverified |
| `verified=N/M` | In RC5 and RC6, the number of selected windows at the target on the later check, out of the total selected |

An observed change can be partial or off target. An unchanged immediate readback
can precede a delayed move. Observe the final window positions as well as the log.
The added reads and logs can affect timing, so this build is intended for diagnosis.
The planned retry delays are 2.5, 6 and 14 seconds.

`apply app=… scope=bundle` summaries combine all running processes of one app;
`saved` is counted once, `processes` counts inspected processes, and
`axWindowFailures` counts processes whose windows could not be enumerated.
Per-window lines still include the PID. A saved record is consumed at most once
per restore, including when several processes share a bundle ID.

Use **Help → Diagnostics → Copy Diagnostics** for a short summary. For a log
excerpt, share only the time around the test. Redact private names and paths,
and replace monitor serials and UUIDs with consistent labels such as A and B.
Keep geometry and screen indices. Avoid sharing the profile JSON.

## Validation scope

The Swift tests cover storage, sync, geometry, display placement, matching,
scheduling, lifecycle notifications and interpretation of restore outcomes;
shell tests check release policy and packaging without publishing. A universal
app is compiled for arm64 and x86_64. These checks
do not reproduce a multi-display sleep/wake failure or prove successful live AX
restoration. Keep issue #2 open until results on the affected configuration confirm
the relevant fixes.
