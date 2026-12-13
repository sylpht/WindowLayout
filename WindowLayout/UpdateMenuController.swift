import AppKit

final class UpdateMenuController: NSObject {
    static let shared = UpdateMenuController(standaloneGuide: {
        (NSApp.delegate as? AppDelegate)?.standaloneAccessGuide
    })
    private var busy = false
    private(set) var checkingUpdates = false
    private var restoringAccess = false
    private let standaloneGuide: @MainActor () -> AccessGuide?
    private(set) var diskOperationInProgress = false
    private var completionWindow: UpdateCompletionWindow?

    init(standaloneGuide: @escaping @MainActor () -> AccessGuide?) {
        self.standaloneGuide = standaloneGuide
        super.init()
    }

    func menuItem() -> NSMenuItem? {
        if UpdateInstaller.lastFailure() != nil {
            let item = NSMenuItem(
                title: L.s("Обновление не завершено…", "Update Didn’t Complete…", "更新未完成…"),
                action: #selector(showLastFailure), keyEquivalent: ""
            )
            item.target = self
            item.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            return item
        }
        let canCheck = (try? UpdateConfiguration(bundle: .main)) != nil
        let hasRecovery = UpdateInstaller.availableRecovery() != nil
        guard canCheck || hasRecovery else { return nil }
        if hasRecovery && !canCheck { return recentUpdateItem() }
        let title: String
        if restoringAccess {
            title = L.s("Восстановление доступа…", "Restoring Access…", "正在恢复权限…")
        } else if busy {
            title = L.s("Подготовка обновления…", "Preparing Update…", "正在准备更新…")
        } else {
            title = L.s("Обновить…", "Update…", "检查更新…")
        }
        let item = NSMenuItem(title: title, action: #selector(checkForUpdates), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        item.isEnabled = !busy
        if hasRecovery && !busy {
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            item.title = L.s("Обновления", "Updates", "更新")
            item.action = nil
            let check = submenu.addItem(withTitle: L.s("Проверить обновления…", "Check for Updates…", "检查更新…"),
                                        action: #selector(checkForUpdates), keyEquivalent: "")
            check.target = self
            submenu.addItem(recentUpdateItem())
            item.submenu = submenu
        }
        return item
    }

    private func recentUpdateItem() -> NSMenuItem {
        let item = NSMenuItem(title: L.s("Последнее обновление…", "Last Update…", "上次更新…"),
                              action: #selector(showLastUpdate), keyEquivalent: "")
        item.target = self
        item.isEnabled = !busy
        item.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        return item
    }

    /// Keep the menu from starting another update or claiming the same notice
    /// while the installer still checks the new process.
    @MainActor
    func scheduleCompletionNotice(fallback: @escaping @MainActor () -> Void) {
        guard UpdateInstaller.completionNoticePending() else {
            fallback()
            return
        }
        busy = true
        Task { @MainActor in
            let presented = await Self.waitForCompletionNotice(
                isPending: UpdateInstaller.completionNoticePending,
                presentIfReady: {
                    guard let recovery = UpdateInstaller.takeCompletionNotice() else { return false }
                    return self.showCompletion(recovery)
                }
            )
            busy = false
            if !presented { fallback() }
        }
    }

    @MainActor
    static func waitForCompletionNotice(
        isPending: () -> Bool, presentIfReady: () -> Bool,
        pause: () async throws -> Void = { try await Task.sleep(for: .milliseconds(500)) }
    ) async -> Bool {
        // Allow the 15-second Launch Services wait and the 2-second startup check.
        for _ in 0..<40 {
            do { try await pause() } catch { return false }
            if presentIfReady() { return true }
            if !isPending() { return false }
        }
        return false
    }

    @MainActor
    private func presentLastUpdate() {
        guard !busy, let recovery = UpdateInstaller.availableRecovery() else { return }
        if recovery.needsCompletionNotice {
            guard let claimed = UpdateInstaller.takeCompletionNotice() else {
                present(L.s("Обновление ещё не подтверждено", "Update Not Yet Confirmed", "更新尚未确认"),
                        L.s("Повтори проверку через несколько секунд.", "Try again in a few seconds.", "请几秒后再试。"))
                return
            }
            showCompletion(claimed)
        } else {
            showCompletion(recovery)
        }
    }

    /// Respect the same exclusion and shutdown rules as replacement and rollback.
    /// Do not hold this lock while the user is reading the confirmation.
    @MainActor
    func withAccessRecovery(_ operation: @MainActor () async -> Bool) async -> Bool? {
        guard !busy else { return nil }
        busy = true
        restoringAccess = true
        diskOperationInProgress = true
        defer {
            restoringAccess = false
            diskOperationInProgress = false
            busy = false
        }
        return await operation()
    }

    @MainActor
    func refreshCompletionAccess() {
        if completionWindow?.window?.isVisible == true { completionWindow?.refreshAccess() }
    }

    @MainActor
    func focusVisibleCompletion() -> Bool {
        guard let completionWindow, completionWindow.window?.isVisible == true else { return false }
        completionWindow.present()
        return true
    }

    @objc private func showLastUpdate() {
        Task { @MainActor in presentLastUpdate() }
    }

    @MainActor
    @discardableResult
    private func showCompletion(_ recovery: UpdateInstaller.Recovery) -> Bool {
        (NSApp.delegate as? AppDelegate)?.closeAccessGuide()
        completionWindow?.close()
        let controller = UpdateCompletionWindow(recovery: recovery, onRollback: { [weak self] recovery in
            self?.beginRollback(recovery)
        }, onTrash: { [weak self] recovery in
            self?.moveToTrash(recovery)
        })
        completionWindow = controller
        controller.present()
        return controller.window?.isVisible == true
    }

    @MainActor
    private func beginRollback(_ recovery: UpdateInstaller.Recovery) {
        guard !busy, confirm(
            L.s("Вернуть прежнюю сборку?", "Restore the Previous Build?", "恢复旧版本？"),
            L.s("WindowLayout перезапустится со сборкой", "WindowLayout will restart with build", "WindowLayout 将重启并使用版本")
                + " \(recovery.previousVersion).",
            button: L.s("Вернуть и перезапустить", "Restore and Restart", "恢复并重启")
        ) else { return }
        busy = true
        diskOperationInProgress = true
        completionWindow?.setBusy(true)
        Task { @MainActor in
            let progress = UpdateProgressWindow()
            progress.show(.verifying)
            defer {
                progress.close()
                busy = false
                diskOperationInProgress = false
                completionWindow?.setBusy(false)
            }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try UpdateInstaller.handOffRollback(recovery)
                }.value
                progress.show(.handingOff)
                diskOperationInProgress = false
                NSApp.terminate(nil)
            } catch {
                progress.close()
                present(L.s("Не удалось вернуть прежнюю сборку", "Couldn’t Restore the Previous Build", "无法恢复旧版本"),
                        error.localizedDescription)
            }
        }
    }

    @MainActor
    private func moveToTrash(_ recovery: UpdateInstaller.Recovery) {
        guard !busy, confirm(
            L.s("Переместить резервную копию в Корзину?", "Move the Backup to Trash?", "将备份移到废纸篓？"),
            L.s("Сборка в резервной папке", "Build in the backup folder", "备份文件夹中的版本")
                + " \(recovery.previousVersion).",
            button: L.s("Переместить в Корзину", "Move to Trash", "移到废纸篓")
        ) else { return }
        busy = true
        diskOperationInProgress = true
        completionWindow?.setBusy(true)
        Task { @MainActor in
            defer {
                busy = false
                diskOperationInProgress = false
                completionWindow?.setBusy(false)
            }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try UpdateInstaller.trashBackup(recovery)
                }.value
                completionWindow?.showBackupInTrash()
            } catch {
                present(L.s("Не удалось переместить копию в Корзину", "Couldn’t Move the Backup to Trash", "无法将备份移到废纸篓"),
                        error.localizedDescription)
            }
        }
    }

    @objc private func showLastFailure() {
        guard let failure = UpdateInstaller.lastFailure(consume: true) else { return }
        var details = failure.details
        if let path = failure.backupPath {
            details += "\n\n" + L.s("Копия предыдущей версии:", "Previous version backup:", "上一版本备份：") + "\n" + path
        }
        Log.warn("Updater recovery: \(details)")
        present(L.s("Не удалось завершить обновление", "Update Didn’t Complete", "更新未完成"), details)
    }

    @MainActor
    func runUpdateCheck(_ operation: @escaping @MainActor () async -> Void) {
        guard !busy else { return }
        func setChecking(_ value: Bool) {
            busy = value
            checkingUpdates = value
            completionWindow?.guide.setCheckingUpdates(value)
            standaloneGuide()?.setCheckingUpdates(value)
        }
        setChecking(true)
        Task { @MainActor in
            defer { setChecking(false) }
            await operation()
        }
    }

    @MainActor @objc func checkForUpdates() {
        guard let configuration = try? UpdateConfiguration(bundle: .main) else { return }
        runUpdateCheck { [self] in
            do {
                let envelope = try await UpdateFeed.fetchEnvelope(configuration: configuration)
                guard let manifest = try UpdateFeed.verify(
                    envelope: envelope, configuration: configuration, bundle: .main
                ) else {
                    present(
                        L.s("Установлена последняя версия", "You’re Up to Date", "已是最新版本"),
                        L.s("Новых выпусков пока нет.", "There’s no newer release.", "暂无新版本。")
                    )
                    return
                }
                let choice = NSAlert()
                choice.messageText = L.s("Доступен WindowLayout", "WindowLayout Update Available", "WindowLayout 有新版本")
                    + " \(manifest.version) (\(manifest.build))"
                choice.informativeText = L.s(
                    "Приложение скачает новую версию, проверит подпись и перезапустится.",
                    "WindowLayout will download and verify the new version, then restart.",
                    "WindowLayout 将下载并验证新版本，然后重新启动。"
                )
                choice.addButton(withTitle: L.s("Обновить и перезапустить", "Update and Restart", "更新并重新启动"))
                choice.addButton(withTitle: L.s("Позже", "Later", "稍后"))
                NSApp.activate(ignoringOtherApps: true)
                guard choice.runModal() == .alertFirstButtonReturn else { return }

                let progress = UpdateProgressWindow()
                progress.show(.downloading)
                defer {
                    diskOperationInProgress = false
                    progress.close()
                }
                let archive = try await UpdateFeed.download(manifest: manifest, configuration: configuration)
                diskOperationInProgress = true
                progress.show(.verifying)
                try await Task.detached(priority: .userInitiated) {
                    try UpdateInstaller.handOff(
                        envelope: envelope, archive: archive, configuration: configuration
                    )
                }.value
                progress.show(.handingOff)
                diskOperationInProgress = false
                NSApp.terminate(nil)
            } catch UpdateFeedError.feedUnavailable {
                present(
                    L.s("Проверка обновлений пока недоступна", "Update Check Unavailable", "暂时无法检查更新"),
                    L.s("На GitHub нет подписанного списка обновлений для текущего стабильного выпуска. Проверь страницу релизов WindowLayout.",
                        "The signed update feed for the current stable release is unavailable. Check the WindowLayout releases on GitHub.",
                        "当前稳定版本的签名更新信息不可用。请查看 GitHub 上的 WindowLayout 发布页面。")
                )
            } catch {
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    ErrorReporter.shared.record(.updateFailed)
                }
                Log.warn("Updater: \(error.localizedDescription)")
                present(L.s("Не удалось обновить WindowLayout", "WindowLayout Couldn’t Update", "无法更新 WindowLayout"),
                        error.localizedDescription)
            }
        }
    }

    @MainActor
    private func confirm(_ title: String, _ detail: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: L.s("Отмена", "Cancel", "取消"))
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func present(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: L.s("OK", "OK", "好"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
