import AppKit

/// Exercise the native controls using only injected state and in-memory actions.
@MainActor
func runAccessRecoveryChecks(_ check: (Bool, String) -> Void) {
    // Test the same process lifecycle with harmless system executables only.
    func runFixture(_ path: String, args: [String] = [], timeout: TimeInterval = 2) -> (ok: Bool, running: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let ok = AccessRecovery.runAndWait(process, timeout: timeout)
        return (ok, process.isRunning)
    }
    check(runFixture("/usr/bin/true").ok && !runFixture("/usr/bin/false").ok,
          "the subprocess runner distinguishes successful and failed exits")
    check(!runFixture("/no-such-directory/WindowLayoutTest").ok, "a missing executable fails closed")
    let timeout = runFixture("/bin/sleep", args: ["5"], timeout: 0.05)
    check(!timeout.ok && !timeout.running, "timeout waits for the test child to exit before returning")

    let appURL = URL(fileURLWithPath: "/Applications/WindowLayout.app", isDirectory: true)
    let updater = UpdateMenuController.shared
    var trusted = false, eligible = true, succeeds = true, grantDuringReset = false
    var resets = 0, prompts = 0, opens = 0
    var revealed: [URL] = []
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    var copyAttempts = 0, canCopy = false
    var locked = false, overlapRejected = false

    let recovery = AccessRecovery(canReset: { eligible }, reset: {
        resets += 1
        locked = updater.diskOperationInProgress
        let nested = await updater.withAccessRecovery { true }
        overlapRejected = nested == nil
        if grantDuringReset { trusted = true }
        return succeeds
    }, prompt: { prompts += 1 })

    @MainActor func makeWindow(_ url: URL) -> AccessGuideWindowController {
        AccessGuideWindowController(
            isAccessibilityTrusted: { trusted }, bundleURL: url, expanded: true,
            openSettings: { opens += 1 }, reveal: { revealed.append($0) }, recovery: recovery,
            copyPath: { path in
                copyAttempts += 1
                return canCopy && AccessGuide.writePath(path, to: pasteboard)
            }
        )
    }

    // Dispatch the action synchronously so tests can change state between the
    // confirming click and the next turn of the main actor.
    @MainActor func send(_ button: NSButton) {
        guard let action = button.action, let target = button.target else { return }
        _ = button.sendAction(action, to: target)
    }
    @MainActor func waitFor(_ condition: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while !condition() && ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        return condition()
    }
    @MainActor func available(_ button: NSButton) -> Bool {
        button.window != nil && button.isEnabled && !button.isHiddenOrHasHiddenAncestor
    }
    @MainActor func visibleText(_ view: NSView) -> [String] {
        guard !view.isHidden else { return [] }
        if let label = view as? NSTextField { return [label.stringValue] }
        if let button = view as? NSButton { return [button.title] }
        return view.subviews.flatMap { visibleText($0) }
    }

    check(AccessRecovery.resetArguments == ["reset", "Accessibility", "com.windowlayout.app"],
          "only WindowLayout's Accessibility decision can be reset")
    let testCopy = URL(fileURLWithPath: "/Applications/WindowLayout AX Test.app", isDirectory: true)
    let nested = URL(fileURLWithPath: "/Applications/Backup/WindowLayout.app", isDirectory: true)
    check(UpdateInstaller.isStandardWindowLayoutLocation(appURL)
          && !UpdateInstaller.isStandardWindowLayoutLocation(testCopy)
          && !UpdateInstaller.isStandardWindowLayoutLocation(nested),
          "the location check excludes AX Test and nested backup copies")
    #if WL_ACCESS_TEST
    check(!AccessRecovery.live(at: appURL).canReset(), "the test binary cannot launch live recovery")
    #endif
    // A new install may be missing from Settings without any previous reset.
    // Keep its counters separate from the post-reset sequence below.
    do {
        var setupOpens = 0
        var setupCopies: [String] = []
        let initial = AccessGuideWindowController(
            isAccessibilityTrusted: { trusted }, bundleURL: appURL,
            openSettings: { setupOpens += 1 }, reveal: { revealed.append($0) }, recovery: recovery,
            copyPath: { setupCopies.append($0); return true }
        )
        let access = initial.guide
        send(access.missingButton)
        check(!available(access.missingButton) && access.phase == .ready && setupOpens == 0,
              "first setup keeps the missing-entry action hidden until Settings opens")
        send(access.settingsButton)
        check(available(access.missingButton) && available(access.disclosure) && available(access.finderButton)
              && !available(access.recoverButton) && setupOpens == 1, "an installed copy offers both setup paths")
        access.setBusy(true)
        send(access.missingButton)
        check(access.phase == .ready && !available(access.missingButton), "a busy update blocks setup navigation")
        access.setBusy(false)
        send(access.missingButton)
        let text = initial.window?.contentView.map { visibleText($0) } ?? []
        check(access.phase == .addingFromSetup && available(access.copyAndOpenButton) && setupCopies.isEmpty
              && text.contains(appURL.path) && text.contains { $0.contains("⇧⌘G") }
              && !text.contains { $0.contains("−") } && !available(access.confirmButton)
              && !available(access.recoverButton), "setup can explain adding the app without offering a reset or removal")
        send(access.copyAndOpenButton)
        send(access.manualButton)
        check(access.phase == .ready && available(access.missingButton) && available(access.settingsButton)
              && !available(access.copyAndOpenButton) && setupCopies == [appURL.path] && setupOpens == 2
              && resets == 0 && prompts == 0, "copying and going Back returns to normal setup without a reset or prompt")
        send(access.missingButton)
        trusted = true
        send(access.copyAndOpenButton)
        check(access.trusted == true && access.phase == .ready && !available(access.missingButton)
              && setupOpens == 2 && setupCopies.count == 1 && resets == 0 && prompts == 0,
              "a grant before copying from setup skips both clipboard and Settings")
        trusted = false
        initial.refreshAccess()
        check(!available(access.missingButton) && initial.window?.isVisible == false,
              "revocation restarts setup without remembering the previous visit to Settings")
    }

    do {
        var requests = 0, settings = 0, copies = 0, setupResets = 0
        var granted = false
        let originalLanguage = L.userPreference
        defer { L.userPreference = originalLanguage }
        let initial = AccessGuideWindowController(
            isAccessibilityTrusted: { granted }, bundleURL: appURL,
            openSettings: { settings += 1 }, reveal: { revealed.append($0) },
            recovery: AccessRecovery(canReset: { false }, reset: { setupResets += 1; return false },
                                     prompt: { requests += 1 }),
            copyPath: { _ in copies += 1; return true }
        )
        let access = initial.guide
        send(access.promptButton)
        send(access.settingsButton)
        send(access.promptButton)
        check(settings == 1 && requests == 0 && !available(access.promptButton),
              "opening Settings never prompts or enables a hidden request")
        send(access.missingButton)
        for (language, title) in [(L.Lang.en, "Request Access"), (.ru, "Запросить доступ"), (.zh, "请求权限")] {
            L.userPreference = language
            initial.refreshAccess()
            let text = initial.window?.contentView.map { visibleText($0) } ?? []
            check(available(access.promptButton) && access.promptButton.title == title
                  && access.promptButton.keyEquivalent.isEmpty && available(access.copyAndOpenButton)
                  && text.contains { $0.contains("+") && $0.contains(title) } && requests == 0,
                  "missing-entry instructions offer a localized request alongside manual setup")
        }
        access.setBusy(true)
        send(access.promptButton)
        access.setBusy(false)
        check(requests == 0, "a busy update blocks the first-time system request")
        send(access.promptButton)
        send(access.promptButton)
        check(requests == 1 && setupResets == 0 && settings == 1 && copies == 0
              && access.trusted == false && available(access.settingsButton) && available(access.missingButton),
              "an explicit request prompts once without resetting, copying or assuming access")
        send(access.missingButton)
        granted = true
        send(access.promptButton)
        check(requests == 1 && setupResets == 0 && access.trusted == true && !available(access.promptButton)
              && initial.window?.isVisible == false, "a grant before a stale request suppresses another prompt")
    }

    do {
        let originalLanguage = L.userPreference
        defer { L.userPreference = originalLanguage }
        L.userPreference = .ru
        let localized = makeWindow(appURL)
        let access = localized.guide
        send(access.recoverButton)
        check(access.phase == .confirming && access.confirmButton.title == "Сбросить и запросить заново",
              "the confirmation starts in the guide language")
        L.userPreference = .en
        localized.refreshAccess()
        send(access.confirmButton)
        check(access.phase == .ready && access.trusted == false && !available(access.confirmButton)
              && access.recoverButton.title == "Restore Access…" && access.cancelButton.title == "Cancel"
              && access.confirmButton.title == "Reset and Request Again" && resets == 0 && prompts == 0,
              "a language change invalidates pending confirmation and translates its controls with AX unchanged")
        send(access.manualButton)
        let english = localized.window?.contentView.map { visibleText($0) } ?? []
        check(english.contains("Open Settings") && english.contains("If access is still missing, quit and reopen WindowLayout.")
              && english.contains { $0.hasPrefix("Click +") }, "manual instructions and retry hint use the current language")
        L.userPreference = .zh
        localized.refreshAccess()
        let chinese = localized.window?.contentView.map { visibleText($0) } ?? []
        check(chinese.contains("打开设置") && !chinese.contains("Open Settings") && chinese.contains { $0.hasPrefix("点按“+”") }
              && access.missingButton.title == "列表中没有？" && resets == 0 && prompts == 0,
              "an open manual guide translates without granting or requesting access")
    }

    let window = makeWindow(appURL)
    let guide = window.guide
    check(guide.phase == .ready && available(guide.recoverButton) && !available(guide.confirmButton),
          "recovery starts with an optional action and no confirmation shortcut")
    send(guide.recoverButton)
    check(guide.phase == .confirming && available(guide.confirmButton) && available(guide.cancelButton)
          && guide.confirmButton.keyEquivalent != "\r" && resets == 0 && prompts == 0,
          "the first click asks for separate confirmation and Return cannot reset access")
    send(guide.cancelButton)
    check(guide.phase == .ready && resets == 0 && prompts == 0 && opens == 0 && revealed.isEmpty,
          "cancelling recovery has no system side effects")

    send(guide.recoverButton)
    guide.setBusy(true)
    check(guide.phase != .confirming && !available(guide.confirmButton) && !available(guide.recoverButton),
          "an update cancels confirmation and disables recovery")
    guide.setBusy(false)
    send(guide.confirmButton)
    check(guide.phase != .confirming && resets == 0, "a cancelled confirmation cannot be reused after an update")

    send(guide.recoverButton)
    trusted = true
    send(guide.confirmButton)
    check(waitFor { guide.trusted == true } && resets == 0 && prompts == 0,
          "a grant before confirmation skips reset and the system prompt")
    trusted = false
    window.refreshAccess()
    send(guide.disclosure)
    send(guide.recoverButton)
    send(guide.confirmButton)
    trusted = true
    check(waitFor { guide.trusted == true && !updater.diskOperationInProgress } && resets == 0 && prompts == 0,
          "a grant while the confirmed action is queued also skips reset")

    trusted = false
    window.refreshAccess()
    send(guide.disclosure)
    send(guide.recoverButton)
    eligible = false
    send(guide.confirmButton)
    check(waitFor { guide.phase == .unavailable } && resets == 0 && prompts == 0,
          "a copy that becomes ineligible during confirmation is not reset")
    check(available(guide.manualButton) && !available(guide.confirmButton),
          "a failed identity check still leaves the manual guide available")
    send(guide.recoverButton)
    send(guide.confirmButton)
    check(guide.phase == .unavailable && available(guide.recoverButton) && resets == 0 && prompts == 0,
          "retrying while another copy is running keeps the original confirmation invalid")
    send(guide.manualButton)
    eligible = true
    window.refreshAccess()
    send(guide.manualButton)
    check(available(guide.recoverButton) && guide.phase == .unavailable && !available(guide.confirmButton),
          "after closing another copy the same guide offers a retry even after manual steps")
    guide.setCheckingUpdates(true)
    send(guide.recoverButton)
    guide.setCheckingUpdates(false)
    check(guide.phase == .unavailable, "the retry respects the update check")
    send(guide.recoverButton)
    send(guide.recoverButton)
    check(guide.phase == .confirming && available(guide.confirmButton) && resets == 0 && prompts == 0,
          "a successful recheck requires a fresh confirmation without resetting automatically")
    send(guide.cancelButton)
    check(guide.phase == .ready && available(guide.recoverButton) && resets == 0,
          "cancelling a retry returns to the original recovery choice")

    let temporary = makeWindow(URL(fileURLWithPath: "/tmp/WindowLayout.app", isDirectory: true))
    if available(temporary.guide.recoverButton) { send(temporary.guide.recoverButton) }
    check(!available(temporary.guide.confirmButton) && resets == 0 && prompts == 0,
          "a copy in /tmp cannot confirm recovery even with an injected positive eligibility probe")

    let success = makeWindow(appURL)
    let access = success.guide
    send(access.recoverButton)
    send(access.confirmButton)
    send(access.confirmButton)
    check(waitFor { access.phase == .waiting } && resets == 1 && prompts == 1 && opens == 0,
          "rapid confirmation runs one reset and one prompt without separately opening Settings")
    check(locked && overlapRejected && !updater.diskOperationInProgress,
          "recovery excludes competing updates and releases the shutdown guard")
    success.refreshAccess()
    check(access.trusted == false && available(access.settingsButton) && !available(access.recoverButton),
          "a successful reset keeps waiting for AX and leaves a Settings fallback")
    send(access.recoverButton)
    send(access.confirmButton)
    check(access.phase == .waiting && resets == 1 && prompts == 1,
          "stale actions cannot reset the decision again while waiting")
    send(access.copyAndOpenButton)
    check(available(access.manualButton) && !available(access.copyAndOpenButton) && copyAttempts == 0,
          "the initial wait offers a missing-entry action without copying anything")
    send(access.manualButton)
    let instructions = success.window?.contentView.map { visibleText($0) } ?? []
    send(access.promptButton)
    check(!available(access.promptButton) && prompts == 1, "post-reset setup does not repeat the native request")
    check(access.phase == .adding && available(access.finderButton) && available(access.copyAndOpenButton)
          && instructions.contains(appURL.path) && instructions.contains { $0.contains("⇧⌘G") }
          && !instructions.contains { $0.contains("−") } && access.copyAndOpenButton.keyEquivalent.isEmpty,
          "after a reset the missing-entry guide shows the real path and omits the removal step")
    send(access.manualButton)
    check(access.phase == .waiting && !available(access.finderButton) && copyAttempts == 0 && opens == 0,
          "Back leaves the missing-entry instructions without opening Settings or changing the clipboard")
    send(access.settingsButton)
    check(opens == 1 && access.phase == .adding && access.trusted == false && copyAttempts == 0,
          "opening Settings while waiting exposes the path without copying it")
    send(access.finderButton)
    check(revealed == [appURL] && copyAttempts == 0, "Finder reveals the exact copy without copying a path")
    access.setBusy(true)
    send(access.copyAndOpenButton)
    access.setBusy(false)
    check(copyAttempts == 0 && opens == 1, "a busy update prevents clipboard and Settings actions")
    send(access.copyAndOpenButton)
    let retryText = success.window?.contentView.map { visibleText($0) } ?? []
    check(copyAttempts == 1 && access.phase == .adding && opens == 1 && available(access.finderButton)
          && retryText.contains { $0.contains("⌘C") },
          "a failed copy offers manual copying and Finder without switching apps")
    canCopy = true
    send(access.copyAndOpenButton)
    success.refreshAccess()
    check(copyAttempts == 2 && pasteboard.string(forType: .string) == appURL.path && opens == 2
          && resets == 1 && prompts == 1 && access.trusted == false,
          "explicit copy writes the running path and opens Settings once without resetting or granting access")
    let copiedText = success.window?.contentView.map { visibleText($0) } ?? []
    check(copiedText.contains { $0.contains("⌘V") } && !copiedText.contains { $0.contains("⌘C") }
          && copiedText != instructions, "a successful retry replaces manual copy guidance with paste instructions")
    trusted = true
    send(access.copyAndOpenButton)
    check(access.trusted == true && access.phase == .ready && !available(access.copyAndOpenButton)
          && !available(access.finderButton) && copyAttempts == 2 && opens == 2,
          "a grant just before a stale copy click ends the flow without touching the clipboard or Settings")

    trusted = false
    succeeds = false
    let failed = makeWindow(appURL)
    send(failed.guide.recoverButton)
    send(failed.guide.confirmButton)
    check(waitFor { failed.guide.phase == .failed } && resets == 2 && prompts == 1 && opens == 2
          && !updater.diskOperationInProgress && failed.guide.trusted == false,
          "a failed command releases the lock without prompting or claiming access")
    check(available(failed.guide.manualButton) && !available(failed.guide.copyAndOpenButton),
          "a failed reset retains manual recovery instead of assuming the entry is absent")

    succeeds = true
    grantDuringReset = true
    var backupActions = 0
    let update = UpdateCompletionWindow(
        previousVersion: "1.1.3 (16)", installedVersion: "1.1.3 (17)",
        onRollback: { backupActions += 1 }, onTrash: { backupActions += 1 },
        isAccessibilityTrusted: { trusted }, bundleURL: appURL, recovery: recovery
    )
    send(update.guide.disclosure)
    send(update.guide.recoverButton)
    send(update.guide.confirmButton)
    check(waitFor { update.guide.trusted == true && !updater.diskOperationInProgress }
          && resets == 3 && prompts == 1 && backupActions == 0,
          "an external grant during reset avoids the prompt and leaves the update backup alone")
    grantDuringReset = false
    trusted = false
    let localURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Applications/WindowLayout.app", isDirectory: true)
    let local = makeWindow(localURL)
    send(local.guide.recoverButton)
    send(local.guide.confirmButton)
    check(waitFor { local.guide.phase == .waiting }, "a user Applications copy can enter the waiting state")
    send(local.guide.manualButton)
    send(local.guide.copyAndOpenButton)
    check(pasteboard.string(forType: .string) == localURL.path && copyAttempts == 3 && opens == 3,
          "a user Applications copy uses its full local path instead of the system Applications directory")
    trusted = true
    local.refreshAccess()
    check(local.guide.phase == .ready && !available(local.guide.copyAndOpenButton)
          && local.guide.trusted == true && resets == 4 && prompts == 2,
          "a grant on return clears the missing-entry instructions without another request")
    check([window, temporary, success, failed, local].allSatisfy { $0.window?.isVisible == false }
          && update.window?.isVisible == false && revealed == [appURL] && opens == 3,
          "recovery tests stay offscreen and use only injected Settings and Finder actions")
}
