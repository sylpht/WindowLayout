import AppKit

/// Keep both windows off screen. Only click controls with injected, local actions.
@MainActor
func runAccessGuideChecks(_ check: (Bool, String) -> Void) {
    var trusted = false
    var opens = 0
    var seen: [URL] = []
    let url = URL(fileURLWithPath: "/Applications/WindowLayout.app", isDirectory: true)
    let controller = AccessGuideWindowController(
        isAccessibilityTrusted: { trusted }, bundleURL: url,
        openSettings: { opens += 1 }, reveal: { seen.append($0) }
    )
    let guide = controller.guide
    controller.refreshAccess()
    check(controller.window?.isVisible == false && guide.trusted == false,
          "the guide reads the current permission without presenting a window")
    let compactHeight = controller.window?.frame.height ?? 0
    check(!guide.isExpanded && opens == 0 && seen.isEmpty,
          "first-time setup leads with normal permission steps and opens nothing")
    for step in 0...2 {
        guide.showStep(step)
        check(guide.isExpanded && guide.selectedStep == step && guide.trusted == false,
              "instruction \(step + 1) can be reviewed without granting access")
    }
    check((controller.window?.frame.height ?? 0) > compactHeight,
          "expanding the recovery steps makes room for the illustration")
    guide.showStep(3)
    check(guide.selectedStep != 3 && guide.trusted == false && opens == 0 && seen.isEmpty,
          "the success illustration cannot be selected or triggered by browsing instructions")
    guide.showStep(1)
    guide.finderButton.performClick(nil)
    check(seen == [url] && opens == 0, "Finder receives exactly the running application URL")
    guide.settingsButton.performClick(nil)
    check(opens == 1 && guide.trusted == false, "opening Settings does not imply a grant")

    // The permission changes after the last refresh but before the button action.
    trusted = true
    guide.settingsButton.performClick(nil)
    check(opens == 1 && guide.trusted == true && guide.settingsButton.isHidden && guide.finderButton.isHidden,
          "a stale Settings click detects an external grant and avoids opening Settings again")
    trusted = false
    controller.refreshAccess()
    check(guide.trusted == false && !guide.settingsButton.isHidden && guide.settingsButton.isEnabled,
          "revoking access restores the guide's Settings action")

    let temporary = URL(fileURLWithPath: "/private/var/folders/zz/test/T/AppTranslocation/123/d/WindowLayout.app",
                        isDirectory: true)
    let moved = AccessGuideWindowController(
        isAccessibilityTrusted: { false }, bundleURL: temporary,
        openSettings: { opens += 1 }, reveal: { seen.append($0) }
    )
    moved.refreshAccess()
    check(moved.guide.settingsButton.isHidden || !moved.guide.settingsButton.isEnabled,
          "a translocated application is not offered for authorization")
    moved.guide.settingsButton.performClick(nil)
    moved.guide.missingButton.performClick(nil)
    check(moved.guide.missingButton.isHidden && moved.guide.copyAndOpenButton.isHidden
          && moved.guide.phase == .ready && opens == 1, "a temporary copy never offers manual addition to Settings")
    moved.guide.finderButton.performClick(nil)
    check(seen == [url, temporary] && opens == 1,
          "the temporary copy can still be located without silently substituting the installed path")

    let other = URL(fileURLWithPath: "/Users/Example/Applications/Other Folder/WindowLayout.app", isDirectory: true)
    let nonstandard = AccessGuideWindowController(
        isAccessibilityTrusted: { false }, bundleURL: other,
        openSettings: { opens += 1 }, reveal: { seen.append($0) }
    )
    nonstandard.guide.finderButton.performClick(nil)
    check(seen.last == other && opens == 1, "Finder can locate the active app outside /Applications")

    check(guide.finderButton.isHidden && !guide.disclosure.isHidden && !guide.doneButton.isHidden,
          "revocation starts with the same small set of actions")
    guide.settingsButton.performClick(nil)
    check(opens == 2 && !guide.finderButton.isHidden && !guide.settingsButton.isHidden && guide.doneButton.isHidden,
          "opening Settings reveals the running app location without crowding the controls")

    var backupActions = 0
    let update = UpdateCompletionWindow(
        previousVersion: "1.1.3 (15)", installedVersion: "1.1.3 (16)",
        onRollback: { backupActions += 1 }, onTrash: { backupActions += 1 },
        isAccessibilityTrusted: { trusted }, bundleURL: url
    )
    guard let panel = update.window else {
        check(false, "find the update completion window")
        return
    }
    check(!panel.hidesOnDeactivate, "the update instructions stay available when switching to Settings or Finder")
    let access = update.guide
    check(!panel.isVisible && access.trusted == false && !access.isExpanded
          && access.finderButton.isHidden && access.recoverButton.isHidden && access.manualButton.isHidden
          && !access.settingsButton.isHidden && !access.disclosure.isHidden && !access.doneButton.isHidden,
          "an update starts with Settings, Later and a single recovery link")
    let initialHeight = panel.frame.height
    access.disclosure.performClick(nil)
    check(access.isExpanded && !access.recoverButton.isHidden && !access.manualButton.isHidden
          && access.settingsButton.isHidden && access.finderButton.isHidden && access.doneButton.isHidden,
          "the recovery choices replace the original setup actions")
    access.manualButton.performClick(nil)
    check(!access.finderButton.isHidden && !access.settingsButton.isHidden && access.recoverButton.isHidden
          && panel.frame.height > initialHeight, "manual steps reveal the Finder action on demand")
    access.manualButton.performClick(nil)
    access.disclosure.performClick(nil)
    check(!access.isExpanded && panel.frame.height == initialHeight && access.finderButton.isHidden,
          "back navigation restores the compact update panel")
    update.setBusy(true)
    update.refreshAccess()
    check(!access.settingsButton.isEnabled && !access.finderButton.isEnabled && !access.doneButton.isEnabled,
          "refreshing while a backup operation is busy keeps access and dismissal controls disabled")
    update.setBusy(false)
    check(access.settingsButton.isEnabled && access.finderButton.isEnabled && access.doneButton.isEnabled,
          "finishing the operation restores the update controls")

    let deniedHeight = panel.frame.height
    for _ in 0..<2 {
        trusted = true
        update.refreshAccess()
        check(access.trusted == true && access.settingsButton.isHidden && access.finderButton.isHidden
              && panel.frame.height < deniedHeight, "granting access compacts the update window")
        trusted = false
        update.refreshAccess()
        check(access.trusted == false && !access.isExpanded && panel.frame.height == deniedHeight,
              "revocation restores the compact guide without accumulating height changes")
    }
    update.showBackupInTrash()
    update.refreshAccess()
    check(!panel.isVisible && backupActions == 0 && access.trusted == false && access.doneButton.isEnabled,
          "changing the backup status does not run backup actions or dismiss the access guide")
}
