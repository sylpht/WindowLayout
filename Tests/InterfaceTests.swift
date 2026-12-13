import AppKit

/// Run with the same prohibited activation policy as OnboardingPermissionTests.
/// Do not attach a status item, move windows, change settings or call the real AX API.
@MainActor
func runInterfaceChecks(_ check: (Bool, String) -> Void) {
    func profile(_ name: String) -> LayoutProfile {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let windows = (0...1).map { i in
            WindowSnapshot(bundleID: "example.test.app", windowTitle: "",
                           frame: CGRect(x: i * 600, y: 36, width: 600, height: 700),
                           normalizedFrame: .zero, screenIndex: 0)
        }
        return LayoutProfile(id: UUID(), displaySignature: "test", name: name, capturedAt: Date(),
                             windows: windows, screenFrames: [screen])
    }
    func control(_ name: String, in root: NSView) -> NSControl? {
        if let control = root as? NSControl, control.action == NSSelectorFromString(name) { return control }
        for subview in root.subviews {
            if let found = control(name, in: subview) { return found }
        }
        return nil
    }
    let first = profile("🚀 Проект 👨‍👩‍👧‍👦")
    let second = profile("演示")
    let denied = LayoutOperationReport(action: .save, outcome: .blocked(.accessibilityDenied))
    let saved = LayoutOperationReport(action: .save, outcome: .saved(windows: 2, applications: 1, skipped: 0))
    check(StatusBarController.menuSummary(denied, trusted: true) == nil && !denied.summary.isEmpty,
          "after a grant an old denial remains in diagnostics only")
    check(StatusBarController.menuSummary(saved, trusted: true) == saved.summary
          && StatusBarController.menuSummary(saved, trusted: false) == nil,
          "save results are visible until access is revoked")
    let deletion = StatusBarController.deletionPrompt(for: first)
    let stage = StatusBarController.stageSaveWarning()
    check(deletion.messageText.contains(first.name) && deletion.informativeText.contains("2")
          && deletion.buttons.count == 2 && !deletion.buttons[0].hasDestructiveAction
          && deletion.buttons[1].hasDestructiveAction && deletion.buttons[1].keyEquivalent != "\r",
          "deletion names the layout and requires a separate destructive action")
    check(stage.buttons.count == 2 && stage.buttons[0].title == deletion.buttons[0].title
          && stage.buttons[1].keyEquivalent != "\r" && stage.messageText.contains("Stage Manager"),
          "the shared Stage Manager confirmation defaults to cancellation")

    // Model the loop entered by the Stage Manager alert without showing a
    // window or registering real shortcuts. Work posted during the alert
    // must run before the user closes it.
    var hotkeyEvents: [String] = []
    HotKeyManager.enqueue {
        hotkeyEvents.append("open")
        HotKeyManager.enqueue { hotkeyEvents.append("next") }
        DispatchQueue.main.async { hotkeyEvents.append("update") }
        let limit = Date(timeIntervalSinceNow: 0.5)
        while !hotkeyEvents.contains("update") && Date() < limit {
            if !RunLoop.main.run(mode: .modalPanel, before: limit) { break }
        }
        hotkeyEvents.append("close")
    }
    check(hotkeyEvents.isEmpty, "a shortcut returns from Carbon before presenting UI")
    let limit = Date(timeIntervalSinceNow: 2)
    while hotkeyEvents.count < 4 && Date() < limit {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    check(hotkeyEvents == ["open", "update", "close", "next"],
          "main queue updates run during confirmation and the next shortcut waits")

    let guideWindow = AccessGuideWindowController(
        isAccessibilityTrusted: { false },
        bundleURL: URL(fileURLWithPath: "/Applications/WindowLayout.app", isDirectory: true),
        expanded: true, openSettings: {}, reveal: { _ in },
        recovery: AccessRecovery(canReset: { true }, reset: { false }, prompt: {})
    )
    let guide = guideWindow.guide
    guide.recoverButton.performClick(nil)
    check(guide.phase == .confirming, "access confirmation is pending before the update check")
    let checker = UpdateMenuController(standaloneGuide: { guide })
    var checksRun = 0
    checker.runUpdateCheck { checksRun += 1 }
    checker.runUpdateCheck { checksRun += 1 }
    check(checker.checkingUpdates && !checker.diskOperationInProgress
          && guide.phase == .ready && !guide.recoverButton.isEnabled
          && guideWindow.window?.standardWindowButton(.closeButton)?.isEnabled == true,
          "network checks invalidate pending reset and keep the guide closable")
    let deadline = ProcessInfo.processInfo.systemUptime + 2
    while checker.checkingUpdates && ProcessInfo.processInfo.systemUptime < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    check(checksRun == 1 && !checker.checkingUpdates && guide.recoverButton.isEnabled && guide.phase == .ready,
          "a completed check releases the guide without reviving pending confirmation")
    guideWindow.close()
    let menu = NSMenu()
    menu.autoenablesItems = false
    StatusBarController.addLayouts([], to: menu, canRestore: true, target: nil)
    check(menu.items.isEmpty, "an empty setup adds no inactive layout menu")
    StatusBarController.addLayouts([first], to: menu, canRestore: true, target: nil)
    let direct = menu.items.first
    check(direct?.action == NSSelectorFromString("previewProfile:") && direct?.submenu == nil
          && direct?.representedObject as? String == first.id.uuidString, "single layout previews in one step")
    let restore = menu.items.first { $0.action == NSSelectorFromString("restoreProfile:") }
    check(restore?.isEnabled == true && restore?.attributedTitle?.string.hasPrefix(first.name) == true,
          "one-click restore keeps Unicode names intact")
    let alternates = menu.items.filter(\.isAlternate)
    check(alternates.count == 3 && alternates.allSatisfy { $0.representedObject as? String == first.id.uuidString }
          && alternates.first { $0.keyEquivalentModifierMask == .shift }?.action == NSSelectorFromString("previewProfile:"),
          "preview, delete and rename point to the correct saved UUID")
    menu.removeAllItems()
    StatusBarController.addLayouts([first, second], to: menu, canRestore: false, target: nil)
    let choices = menu.items.first?.submenu?.items ?? []
    check(choices.compactMap { $0.representedObject as? String } == [first.id.uuidString, second.id.uuidString]
          && choices.allSatisfy(\.isEnabled), "previews of multiple layouts remain available without access")
    let blocked = menu.items.filter { $0.action == NSSelectorFromString("restoreProfile:") }
    check(blocked.count == 2 && blocked.allSatisfy { !$0.isEnabled }, "denied access disables direct restore")

    let error = NSError(domain: "test", code: 1)
    let warning = StatusBarController.settingsMenuItem(target: nil, syncEnabled: true, syncError: error)
    let off = StatusBarController.settingsMenuItem(target: nil, syncEnabled: false, syncError: error)
    let ok = StatusBarController.settingsMenuItem(target: nil, syncEnabled: true, syncError: nil)
    check(warning.title.contains("iCloud") && warning.toolTip != nil && warning.image != nil
          && warning.action == ok.action, "sync failure is visible without opening Settings")
    check(off.title == ok.title && off.toolTip == nil && ok.toolTip == nil,
          "disabling sync or completing it clears the warning")

    var state = SettingsSnapshot(trusted: true, launchAtLogin: false, needsLoginApproval: false,
                                 hideTitles: true, excludedCount: 2, syncEnabled: true,
                                 syncAvailable: false, syncDetail: "Offline", syncError: nil, language: .system)
    var events: [SettingsWindowController.Action] = []
    let settings = SettingsWindowController(read: { state }, send: { events.append($0) }, exclusions: { NSMenu() })
    guard let window = settings.window, let view = window.contentView,
          let sync = control("syncChanged", in: view) as? NSSwitch,
          let privacy = control("privacyChanged", in: view) as? NSSwitch,
          let folder = control("revealFolder", in: view),
          let access = control("checkAccess", in: view) as? NSButton else {
        check(false, "find settings controls")
        return
    }
    view.layoutSubtreeIfNeeded()
    check(!window.isVisible && events.isEmpty && privacy.state == .on,
          "drawing Settings reflects preferences and makes no changes")
    check(sync.isEnabled && sync.state == .on && folder.isHidden,
          "sync can be turned off when iCloud Drive becomes unavailable")
    sync.state = .off
    _ = sync.sendAction(sync.action, to: sync.target)
    if case .sync(false)? = events.first { check(events.count == 1, "one user action requests disabling sync") }
    else { check(false, "disabling sync sends the requested state") }
    let grantedLabel = access.title
    state.trusted = false
    state.syncEnabled = false
    settings.refresh()
    check(!sync.isEnabled && sync.state == .off && access.title != grantedLabel,
          "refresh reflects revoked access and prevents enabling unavailable sync")
    let originalLanguage = L.userPreference
    for language in L.Lang.allCases {
        L.userPreference = language
        state.language = language
        state.syncEnabled = true
        state.syncAvailable = true
        settings.refresh()
        guard let root = window.contentView,
              let author = control("openProfile", in: root) as? NSButton,
              let credit = author.superview as? NSStackView else {
            check(false, "find the settings credit after changing language")
            continue
        }
        root.layoutSubtreeIfNeeded()
        let prefix = credit.arrangedSubviews.first as? NSTextField
        check(prefix?.stringValue == "Designed by" && author.attributedTitle.string == "sylpht"
              && author.toolTip?.contains("GitHub") == true && !author.isHiddenOrHasHiddenAncestor
              && root.bounds.contains(credit.frame) && abs(credit.frame.midX - root.bounds.midX) < 1,
              "settings credit stays visible and centered in \(language.rawValue)")
    }
    L.userPreference = originalLanguage
    check(events.count == 1 && folder.window === window && !folder.isHidden && sync.isEnabled,
          "rebuilding settings keeps controls attached without firing callbacks")
    if let root = window.contentView, let author = control("openProfile", in: root) as? NSButton {
        author.performClick(nil)
    }
    if case .openProfile(let url)? = events.last {
        check(events.count == 2 && url.absoluteString == "https://github.com/sylpht",
              "only a click on the author requests the GitHub profile once")
    } else { check(false, "author link requests the GitHub profile") }
    window.close()

    var trusted = true
    var restored: [IndexSet] = []
    let preview = PreviewWindowController(profile: first, canRestore: { trusted },
                                          onRestore: { restored.append($0.selectedIndices) })
    guard let content = preview.window?.contentView,
          let confirm = control("restoreSelected", in: content) as? NSButton,
          let table = content.subviews.compactMap({ $0 as? NSScrollView }).first?.documentView as? NSTableView else {
        check(false, "find preview controls")
        return
    }
    content.layoutSubtreeIfNeeded()
    guard let checkbox = table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? NSButton else {
        check(false, "find preview checkbox")
        return
    }
    checkbox.performClick(nil)
    check(restored.isEmpty && confirm.isEnabled && confirm.title.contains("(1)"),
          "changing the preview does not restore any windows")
    trusted = false
    confirm.performClick(nil)
    check(restored.isEmpty && !confirm.isEnabled, "preview rechecks permission before submitting")
    trusted = true
    preview.refreshAccess()
    confirm.performClick(nil)
    check(restored == [IndexSet(integer: 0)], "restoring after permission returns keeps the selection")
}
