import AppKit
import Carbon.HIToolbox
import CoreGraphics
import ServiceManagement

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusBarController: StatusBarController?
    private var accessWindow: AccessGuideWindowController?
    private var onboardingController: OnboardingWindowController?
    /// Observer token for the onboarding window's willClose. Stored so we can
    /// remove the previous observer before showOnboarding() registers a new one
    /// — otherwise each language switch leaks an observer bound to a dead window.
    private var onboardingCloseObserver: NSObjectProtocol?
    private var autoRestorePreferenceObserver: NSObjectProtocol?
    private lazy var restoreScheduler = RestoreScheduler(
        isEnabled: { UserDefaults.standard.bool(forKey: "autoRestore") },
        currentSignature: { DisplayConfiguration.current().signature },
        restore: { LayoutManager.shared.autoRestore() },
        manualRestore: { LayoutManager.shared.restoreMostRecentLayout() },
        onScheduled: { signature, trigger in
            Log.info("Auto-restore scheduled: reason=\(trigger.rawValue), signature=\(signature)")
        },
        onAttempt: { attempt in
            let elapsed = String(format: "%.3f", attempt.elapsed)
            Log.info("Auto-restore attempt \(attempt.number)/3: reason=\(attempt.trigger.rawValue), delay=\(attempt.delay)s, elapsed=\(elapsed)s, scheduledSignature=\(attempt.scheduledSignature), currentSignature=\(attempt.currentSignature)")
        }
    )
    private lazy var restoreLifecycle = RestoreLifecycle(
        scheduler: restoreScheduler,
        currentSignature: { DisplayConfiguration.current().signature },
        cancelFrameWork: { LayoutManager.shared.cancelPendingRestore() }
    )
    /// Track signature, not just count — hot-swapping one display for another
    /// keeps the count the same but produces a different signature, and the user
    /// expects layouts for the new display to restore.
    private var lastSignature: String = ""
    private let snapshotGate = DisplaySnapshotGate()
    private var isFirstLaunch = false
    private var localReplacementInProgress = false
    private var axPollTimer: Timer?
    private var lastAXState: Bool = AXIsProcessTrusted()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let replacement = UpdateInstaller.localReplacement() {
            offerLocalReplacement(replacement)
            return
        }
        ErrorReporter.shared.startSession()
        UpdateInstaller.reportLastFailureIfNeeded()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        Log.info("App launched — version \(version), build \(build), axTrusted=\(lastAXState), signature \(DisplayConfiguration.current().signature)")
        // Touch LayoutManager.shared first so its observer for iCloud-remote-change is
        // registered before iCloudSync.shared starts watching. Avoids losing a remote
        // change that fires during the tiny window between iCloud init and observer setup.
        _ = LayoutManager.shared
        setupFirstLaunch()

        lastSignature = DisplayConfiguration.current().signature
        statusBarController = StatusBarController()
        LayoutManager.shared.onRestoreVerified = { [weak self] in
            self?.statusBarController?.refreshMenu()
            self?.statusBarController?.showManualOperationFeedback()
        }
        observeScreenParameters()
        observeAutoRestorePreference()
        installDisplayReconfigurationCallback()
        registerGlobalHotkeys()
        startAXPolling()
        restoreLifecycle.start(isFirstLaunch: isFirstLaunch)

        UpdateMenuController.shared.scheduleCompletionNotice { [weak self] in
            self?.showStandardStartupUI()
        }
    }

    @MainActor
    private func showStandardStartupUI() {
        if isFirstLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.showOnboarding()
            }
        } else if !AXIsProcessTrusted() {
            // A Finder replacement has no update receipt. Never assume why AX denied access.
            showAccessGuide()
        }
    }

    private func offerLocalReplacement(_ replacement: UpdateInstaller.LocalReplacement) {
        let choice = NSAlert()
        if replacement.canReplace {
            choice.messageText = L.s("Заменить WindowLayout в «Программах»?",
                                     "Replace WindowLayout in Applications?", "替换“应用程序”中的 WindowLayout？")
            choice.informativeText = "\(replacement.installedVersion) → \(replacement.newVersion)\n\n" + L.s(
                "Новая сборка откроется из «Программ». Раскладки сохранятся. macOS может снова запросить Универсальный доступ.",
                "The new build will open from Applications. Your layouts will be kept. macOS may ask for Accessibility access again.",
                "新版将从“应用程序”打开，并保留您的布局。macOS 可能会再次请求辅助功能权限。"
            )
            choice.addButton(withTitle: L.s("Заменить и открыть", "Replace and Open", "替换并打开"))
        } else {
            choice.messageText = L.s("Открыть WindowLayout из «Программ»?",
                                     "Open WindowLayout from Applications?", "从“应用程序”打开 WindowLayout？")
            choice.informativeText = L.s("Установленная версия", "Installed version", "已安装版本")
                + " \(replacement.installedVersion)"
            choice.addButton(withTitle: L.s("Открыть установленную", "Open Installed Copy", "打开已安装的版本"))
        }
        choice.addButton(withTitle: L.s("Отмена", "Cancel", "取消"))
        NSApp.activate(ignoringOtherApps: true)
        guard choice.runModal() == .alertFirstButtonReturn else {
            NSApp.terminate(nil)
            return
        }

        localReplacementInProgress = true
        Task { @MainActor in
            let progress = UpdateProgressWindow()
            if replacement.canReplace { progress.show(.verifying) }
            do {
                try await Task.detached(priority: .userInitiated) {
                    if replacement.canReplace {
                        try UpdateInstaller.replaceLocalInstallation(replacement) { stage in
                            Task { @MainActor in progress.showReplacementStage(stage) }
                        }
                    } else {
                        try UpdateInstaller.openInstalledCopy(replacement)
                    }
                }.value
            } catch {
                progress.close()
                Log.warn("Local replacement: \(error.localizedDescription)")
                let failure = NSAlert()
                failure.alertStyle = .warning
                failure.messageText = L.s("Не удалось открыть WindowLayout из «Программ»",
                                          "Couldn’t Open WindowLayout from Applications", "无法从“应用程序”打开 WindowLayout")
                failure.informativeText = error.localizedDescription
                failure.addButton(withTitle: L.s("Закрыть", "Close", "关闭"))
                NSApp.activate(ignoringOtherApps: true)
                failure.runModal()
            }
            progress.close()
            localReplacementInProgress = false
            NSApp.terminate(nil)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshAccessWindows()
    }

    @MainActor
    var standaloneAccessGuide: AccessGuide? { accessWindow?.guide }

    @MainActor
    func showAccessGuide() {
        if UpdateMenuController.shared.focusVisibleCompletion() { return }
        if accessWindow?.window?.isVisible != true {
            accessWindow = AccessGuideWindowController()
        }
        accessWindow?.guide.setCheckingUpdates(UpdateMenuController.shared.checkingUpdates)
        accessWindow?.present()
    }

    @MainActor
    func closeAccessGuide() {
        accessWindow?.close()
        accessWindow = nil
    }

    @MainActor
    func refreshAccessWindows() {
        if accessWindow?.window?.isVisible == true { accessWindow?.refreshAccess() }
        UpdateMenuController.shared.refreshCompletionAccess()
    }

    func showOnboarding() {
        // Remove any previous observer before adding a new one — happens on every
        // language switch, which closes & reopens the window.
        if let prev = onboardingCloseObserver {
            NotificationCenter.default.removeObserver(prev)
        }

        let wc = OnboardingWindowController()
        onboardingController = wc

        onboardingCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: wc.window,
            queue: .main
        ) { [weak self] _ in
            self?.onboardingController = nil
            self?.statusBarController?.refreshMenu()
        }

        wc.present()
    }

    private func setupFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: "hasLaunched") else { return }
        isFirstLaunch = true
        UserDefaults.standard.set(true, forKey: "hasLaunched")
        UserDefaults.standard.set(true, forKey: "autoRestore")
        try? SMAppService.mainApp.register()
    }

    // MARK: - Screen observer (post-change)

    private func observeScreenParameters() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.snapshotGate.finish()
            let newSig = DisplayConfiguration.current().signature
            let signatureChanged = newSig != self.lastSignature
            let oldSig = self.lastSignature
            self.lastSignature = newSig
            self.statusBarController?.refreshMenu()

            // Trigger autoRestore on ANY signature change (connect, disconnect, hot-swap).
            // autoRestore() itself bails out gracefully if no profile matches the new
            // signature, so a pure resolution change with no saved layout is a free no-op.
            guard signatureChanged else { return }
            Log.info("Display signature changed: \(oldSig) → \(newSig)")
            self.restoreLifecycle.displayDidChange(signature: newSig)
        }
    }

    private func observeAutoRestorePreference() {
        autoRestorePreferenceObserver = NotificationCenter.default.addObserver(
            forName: RestoreScheduler.preferenceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.restoreScheduler.preferenceDidChange()
            if !UserDefaults.standard.bool(forKey: "autoRestore") {
                LayoutManager.shared.cancelPendingRestore(automaticOnly: true)
            }
        }
    }

    // MARK: - Save on disconnect (pre-change)

    private func installDisplayReconfigurationCallback() {
        let ptr = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback({ _, flags, userData in
            guard let userData else { return }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            guard flags.contains(.beginConfigurationFlag) else {
                delegate.snapshotGate.finish()
                return
            }
            guard let token = delegate.snapshotGate.begin() else { return }
            DispatchQueue.main.async {
                delegate.snapshotGate.handleQueuedChange(token, cancelRestore: {
                    LayoutManager.shared.cancelPendingRestore()
                }, capture: {
                    delegate.autoSnapshotBeforeChange(token: token)
                })
            }
        }, ptr)
    }

    private func autoSnapshotBeforeChange(token: UInt) {
        guard AXIsProcessTrusted() else { return }
        LayoutManager.shared.captureAutoSnapshot(expectedSignature: lastSignature) {
            snapshotGate.isCurrent(token)
        }
    }

    // MARK: - Accessibility polling

    /// Detect when the user grants / revokes Accessibility outside the app
    /// so the menu reflects reality without a restart.
    private func startAXPolling() {
        axPollTimer?.invalidate()
        axPollTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let current = AXIsProcessTrusted()
            if current != self.lastAXState {
                self.lastAXState = current
                Log.info("Accessibility permission changed: \(current ? "granted" : "revoked")")
                self.statusBarController?.refreshMenu()
            }
            // The lifecycle also observes manual commands between UI polls.
            self.restoreLifecycle.accessibilityDidChange(trusted: current)
            // A focus refresh may have seen a transient grant between two ticks.
            Task { @MainActor [weak self] in self?.refreshAccessWindows() }
        }
    }

    // MARK: - Global hotkeys

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        localReplacementInProgress || UpdateMenuController.shared.diskOperationInProgress
            ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard statusBarController != nil else { return }
        ErrorReporter.shared.endSession()
        restoreLifecycle.shutdown()
        axPollTimer?.invalidate()
        if let observer = autoRestorePreferenceObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        // Drain any in-flight iCloud push before termination — saving a layout then
        // quitting immediately could otherwise lose the push if the process gets killed
        // before the async closure runs. macOS gives apps ~5s here, so a short barrier
        // is safe.
        iCloudSync.shared.syncDispatchQueue.sync { }
        // Explicitly unregister the file presenter so NSFileCoordinator's process-wide
        // registry doesn't keep a dangling reference (mostly cleanliness — process death
        // also clears it, but defensive against future in-process recycling).
        iCloudSync.shared.shutdown()
    }

    private func registerGlobalHotkeys() {
        let modCmdShiftOpt = UInt32(cmdKey | shiftKey | optionKey)

        // ⌘⇧⌥S → save current layout (auto-named)
        HotKeyManager.shared.register(
            keyCode: UInt32(kVK_ANSI_S),
            modifiers: modCmdShiftOpt
        ) { [weak self] in
            self?.statusBarController?.saveLayout(named: LayoutManager.shared.suggestedNameForNewLayout())
        }

        // ⌘⇧⌥R → restore most-recent layout for current setup
        HotKeyManager.shared.register(
            keyCode: UInt32(kVK_ANSI_R),
            modifiers: modCmdShiftOpt
        ) { [weak self] in
            self?.restoreScheduler.restoreManually()
            self?.statusBarController?.showManualOperationFeedback()
        }
    }
}
