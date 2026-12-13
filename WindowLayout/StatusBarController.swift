import AppKit
import ServiceManagement

class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var diagnosticsOpen = false
    private var issueReportOpen = false
    private var confirmingStageSave = false
    private var previewController: PreviewWindowController?

    override init() {
        super.init()
        setupIcon()
        menu.minimumWidth = 314
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        refreshMenu()
        NotificationCenter.default.addObserver(
            self, selector: #selector(layoutsChanged),
            name: LayoutManager.didChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(layoutsChanged),
            name: LayoutManager.didEncounterErrorNotification, object: nil
        )
    }

    @objc private func layoutsChanged() { refreshMenu() }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenu()
    }

    private func setupIcon() {
        guard let button = statusItem.button else { return }
        button.image = defaultIconImage()
        button.image?.isTemplate = true
        button.toolTip = Self.defaultToolTip
    }

    private static var defaultToolTip: String {
        L.s("WindowLayout — расположения окон", "WindowLayout — window arrangements", "WindowLayout — 窗口布局")
    }

    /// Diagnostics retain the previous operation, even after its blocker has cleared.
    static func menuSummary(_ report: LayoutOperationReport?, trusted: Bool) -> String? {
        guard trusted, let report, report.outcome != .blocked(.accessibilityDenied) else { return nil }
        return report.summary
    }

    private func defaultIconImage() -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        return NSImage(systemSymbolName: "macwindow", accessibilityDescription: "WindowLayout")?
            .withSymbolConfiguration(cfg)
    }

    /// Briefly show the result of an explicit operation.
    /// Uses a generation counter so rapid back-to-back flashes don't leave the icon
    /// stuck — only the LATEST scheduled revert actually fires.
    private var flashGeneration: Int = 0

    func showManualOperationFeedback() {
        let manager = LayoutManager.shared
        guard let report = manager.lastOperationReport, report.action != .autoRestore else { return }
        if case .blocked(.storage) = report.outcome, let error = manager.lastStorageError {
            showPersistenceError(error)
        }
        guard let button = statusItem.button else { return }
        let symbolName: String
        switch report.outcome {
        case .saved: symbolName = "checkmark.circle.fill"
        case .restored(let counts): symbolName = counts.allAtTarget ? "checkmark.circle.fill" : "info.circle"
        case .blocked: symbolName = "info.circle"
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        let icon = NSImage(systemSymbolName: symbolName, accessibilityDescription: report.summary)?
            .withSymbolConfiguration(cfg)
        icon?.isTemplate = true
        setFeedbackIcon(icon, on: button)
        button.toolTip = "WindowLayout · \(report.summary)"

        flashGeneration &+= 1
        let myGen = flashGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.flashGeneration == myGen else { return }
            let img = self.defaultIconImage()
            img?.isTemplate = true
            if let button = self.statusItem.button {
                self.setFeedbackIcon(img, on: button)
                button.toolTip = Self.defaultToolTip
            }
        }
    }

    private func setFeedbackIcon(_ icon: NSImage?, on button: NSStatusBarButton) {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.14
            button.layer?.add(fade, forKey: "operationFeedback")
        }
        button.image = icon
    }

    func refreshMenu() {
        if let settings, settings.window?.isVisible == true { settings.refresh() }
        previewController?.refreshAccess()
        menu.removeAllItems()

        let isAccessible = AXIsProcessTrusted()
        let lastReport = LayoutManager.shared.lastOperationReport
        if isAccessible, lastReport?.outcome == .blocked(.accessibilityDenied) {
            statusItem.button?.toolTip = Self.defaultToolTip
        }
        let currentProfiles = LayoutManager.shared.profilesForCurrentSetup()

        menu.addItem(makeHeader(isAccessible: isAccessible, profileCount: currentProfiles.count))
        if let error = LayoutManager.shared.lastStorageError {
            let warning = NSMenuItem(title: L.s("Ошибка сохранения расположений", "Layout storage error", "布局存储错误"), action: nil, keyEquivalent: "")
            warning.isEnabled = false
            warning.image = symbol("exclamationmark.triangle")
            warning.toolTip = error.localizedDescription
            menu.addItem(warning)
        }
        menu.addItem(.separator())

        if !isAccessible {
            menu.addItem(action(
                L.s("Настроить Универсальный доступ…", "Set Up Accessibility…", "设置辅助功能权限…"),
                symbol: "lock.open",
                sel: #selector(showAccessGuide)
            ))
        } else {
            menu.addItem(action(
                L.s("Сохранить новое расположение…", "Save New Layout…", "保存新布局…"),
                symbol: "square.and.arrow.down",
                sel: #selector(promptSaveLayout),
                key: "s"
            ))
        }

        Self.addLayouts(currentProfiles, to: menu, canRestore: isAccessible, target: self)

        if !isAccessible {
            menu.addItem(.separator())
            menu.addItem(action(L.s("Проверить доступ…", "Check Access…", "检查权限…"),
                                symbol: "checkmark.shield", sel: #selector(showDiagnostics)))
        } else if let summary = Self.menuSummary(lastReport, trusted: isAccessible) {
            menu.addItem(.separator())
            menu.addItem(action("\(summary)…", symbol: "info.circle", sel: #selector(showDiagnostics)))
        }
        menu.addItem(.separator())

        let stageActive = WindowEnvironment.isStageManagerActive
        let auto = action(
            L.s("Автовосстановление окон", "Automatic window restore", "自动还原窗口"),
            symbol: "display.and.arrow.down",
            sel: #selector(toggleAutoRestore)
        )
        // When Stage Manager is on, auto-restore is a no-op — disable the toggle
        // visually so the ON state doesn't contradict the warning row below.
        auto.state = (UserDefaults.standard.bool(forKey: "autoRestore") && !stageActive) ? .on : .off
        auto.isEnabled = !stageActive
        menu.addItem(auto)

        if stageActive {
            let warn = NSMenuItem(title: L.s("Пауза из-за Stage Manager", "Paused by Stage Manager", "台前调度已暂停自动还原"),
                                  action: nil, keyEquivalent: "")
            warn.isEnabled = false
            warn.image = symbol("pause.circle")
            menu.addItem(warn)
        }

        menu.addItem(.separator())
        menu.addItem(Self.settingsMenuItem(target: self, syncEnabled: iCloudSync.shared.enabled,
                                           syncError: LayoutManager.shared.lastSyncError))

        let help = NSMenuItem(title: L.s("Помощь", "Help", "帮助"), action: nil, keyEquivalent: "")
        help.image = symbol("questionmark.circle")
        let helpMenu = NSMenu()
        helpMenu.autoenablesItems = false
        helpMenu.addItem(action(
            L.s("Показать приветствие…", "Show Welcome…", "显示欢迎页…"),
            symbol: "questionmark.circle",
            sel: #selector(showWelcome)
        ))
        helpMenu.addItem(action(L.s("Диагностика…", "Diagnostics…", "诊断…"),
                                symbol: "info.circle", sel: #selector(showDiagnostics)))
        helpMenu.addItem(action(L.s("Старые копии приложения…", "Older App Backups…", "旧版应用备份…"),
                                symbol: "archivebox", sel: #selector(showArchivedBackups)))
        helpMenu.addItem(.separator())
        let report = action(L.s("Сообщить об ошибке…", "Report a Bug…", "报告问题…"),
                            symbol: "ladybug", sel: #selector(reportIssue))
        report.toolTip = L.s("Проверь краткую диагностику перед открытием формы GitHub.",
                             "Review brief diagnostics before opening the GitHub form.",
                             "打开 GitHub 表单前，请检查简要诊断信息。")
        helpMenu.addItem(report)
        helpMenu.addItem(makeAutomaticReportsMenuItem())
        help.submenu = helpMenu
        menu.addItem(help)
        if let update = UpdateMenuController.shared.menuItem() { menu.addItem(update) }

        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: L.s("Закрыть WindowLayout", "Quit WindowLayout", "退出 WindowLayout"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.image = symbol("power")
        menu.addItem(quit)
    }

    // MARK: - Header

    private func makeHeader(isAccessible: Bool, profileCount: Int) -> NSMenuItem {
        let item = NSMenuItem()
        item.isEnabled = false
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 314, height: 54))
        let icon = NSImageView(frame: NSRect(x: 14, y: 13, width: 28, height: 28))
        icon.image = symbol(isAccessible ? "display" : "exclamationmark.shield")
        icon.symbolConfiguration = .init(pointSize: 21, weight: .medium)
        icon.contentTintColor = isAccessible ? .controlAccentColor : .systemOrange
        view.addSubview(icon)
        let count = NSScreen.screens.count
        let configuration = DisplayConfiguration.friendlyName()
        let title = NSTextField(labelWithString: count > 1 ? L.displaysCount(count) : configuration)
        title.toolTip = configuration
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.frame = NSRect(x: 51, y: 28, width: 252, height: 17)
        view.addSubview(title)
        let message: String
        if !isAccessible {
            message = L.s("Нужен Универсальный доступ", "Accessibility access required", "需要辅助功能权限")
        } else if profileCount == 0 {
            message = L.s("Нет сохранённых расположений", "No layouts saved for this setup", "此配置尚无保存的布局")
        } else {
            message = L.layoutsCount(profileCount) + L.s("  ·  ⇧ просмотр", "  ·  ⇧ preview", "  ·  ⇧ 预览")
        }
        let sub = NSTextField(labelWithString: message)
        sub.font = .systemFont(ofSize: 11)
        sub.textColor = isAccessible ? .secondaryLabelColor : .systemOrange
        sub.frame = NSRect(x: 51, y: 10, width: 252, height: 15)
        view.addSubview(sub)
        item.view = view
        return item
    }

    // MARK: - Layouts

    /// A single layout needs no second menu. Shift provides the same preview
    /// directly on any named row while preserving one-click full restore.
    static func addLayouts(_ profiles: [LayoutProfile], to menu: NSMenu, canRestore: Bool,
                           target: StatusBarController?) {
        guard let first = profiles.first else { return }
        func item(_ title: String, _ icon: String, _ selector: Selector, _ profile: LayoutProfile,
                  modifier: NSEvent.ModifierFlags? = nil) -> NSMenuItem {
            let result = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            result.target = target
            result.representedObject = profile.id.uuidString
            result.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            if let modifier {
                result.keyEquivalentModifierMask = modifier
                result.isAlternate = true
            }
            return result
        }

        let previewTitle = L.s("Предпросмотр и выбор окон…", "Preview and Select Windows…", "预览并选择窗口…")
        let previewAction = #selector(StatusBarController.previewProfile(_:))
        let preview = item(previewTitle, "rectangle.split.2x1", previewAction, first)
        if profiles.count > 1 {
            preview.action = nil
            preview.representedObject = nil
            let choices = NSMenu()
            choices.autoenablesItems = false
            for profile in profiles {
                choices.addItem(item(profile.name, "display", previewAction, profile))
            }
            preview.submenu = choices
        }
        menu.addItem(preview)
        menu.addItem(.separator())
        let heading = NSMenuItem(title: L.s("Восстановить", "Restore", "还原"), action: nil, keyEquivalent: "")
        heading.isEnabled = false
        heading.attributedTitle = NSAttributedString(string: heading.title,
            attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)])
        menu.addItem(heading)

        for profile in profiles {
            let name = profile.name
            let restore = item(name, "arrow.counterclockwise", #selector(StatusBarController.restoreProfile(_:)), profile)
            let age = L.timeAgo(Int(Date().timeIntervalSince(profile.capturedAt)))
            let title = NSMutableAttributedString(string: name, attributes: [.font: NSFont.menuFont(ofSize: 13)])
            title.append(NSAttributedString(string: "   \(age)", attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor
            ]))
            restore.attributedTitle = title
            restore.isEnabled = canRestore
            restore.toolTip = L.s("⇧ Предпросмотр   ⌘ Переименовать   ⌥ Удалить",
                                  "⇧ Preview   ⌘ Rename   ⌥ Delete", "⇧ 预览   ⌘ 重命名   ⌥ 删除")
            menu.addItem(restore)
            menu.addItem(item(L.s("Просмотреть «\(name)»…", "Preview “\(name)”…", "预览“\(name)”…"),
                              "eye", previewAction, profile, modifier: .shift))
            menu.addItem(item(L.s("Удалить «\(name)»…", "Delete “\(name)”…", "删除“\(name)”…"),
                              "trash", #selector(StatusBarController.deleteProfile(_:)), profile, modifier: .option))
            menu.addItem(item(L.s("Переименовать «\(name)»…", "Rename “\(name)”…", "重命名“\(name)”…"),
                              "pencil", #selector(StatusBarController.renameProfile(_:)), profile, modifier: .command))
        }
    }

    // MARK: - Excluded apps submenu

    private func makeExcludedAppsMenu() -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false

        let excluded = Set(UserDefaults.standard.stringArray(forKey: "excludedApps") ?? [])
        var names: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let id = app.bundleIdentifier { names[id] = app.localizedName ?? id }
        }
        // Keep previously excluded apps individually removable after they quit.
        for id in excluded where names[id] == nil {
            names[id] = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?
                .deletingPathExtension().lastPathComponent ?? id
        }

        if names.isEmpty {
            let empty = NSMenuItem(title: L.s("Нет запущенных", "None running", "暂无运行的应用"),
                                   action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        } else {
            for (bid, name) in names.sorted(by: { $0.value.localizedStandardCompare($1.value) == .orderedAscending }) {
                let it = NSMenuItem(title: name, action: #selector(toggleExcludedApp(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = bid
                it.toolTip = bid
                it.state = excluded.contains(bid) ? .on : .off
                sub.addItem(it)
            }
        }

        if !excluded.isEmpty {
            sub.addItem(.separator())
            let clear = NSMenuItem(
                title: L.s("Очистить список", "Clear all exclusions", "清除全部"),
                action: #selector(clearExcludedApps), keyEquivalent: ""
            )
            clear.target = self
            sub.addItem(clear)
        }

        return sub
    }

    @objc private func toggleExcludedApp(_ sender: NSMenuItem) {
        guard let bid = sender.representedObject as? String else { return }
        var set = Set(UserDefaults.standard.stringArray(forKey: "excludedApps") ?? [])
        if set.contains(bid) { set.remove(bid) } else { set.insert(bid) }
        UserDefaults.standard.set(Array(set), forKey: "excludedApps")
        refreshMenu()
    }

    @objc private func clearExcludedApps() {
        UserDefaults.standard.removeObject(forKey: "excludedApps")
        refreshMenu()
    }

    // MARK: - Settings

    /// Keep sync failures visible even when the Settings window is closed.
    static func settingsMenuItem(target: StatusBarController?, syncEnabled: Bool, syncError: Error?) -> NSMenuItem {
        let failed = syncEnabled && syncError != nil
        let title = failed
            ? L.s("Настройки · ошибка iCloud…", "Settings · iCloud error…", "设置 · iCloud 错误…")
            : L.s("Настройки…", "Settings…", "设置…")
        let item = NSMenuItem(title: title, action: #selector(StatusBarController.showSettings), keyEquivalent: ",")
        item.image = NSImage(systemSymbolName: failed ? "exclamationmark.icloud" : "gearshape",
                             accessibilityDescription: nil)
        item.target = target
        item.toolTip = failed ? syncError?.localizedDescription : nil
        return item
    }

    private var settings: SettingsWindowController?

    @objc private func showSettings() {
        if settings == nil {
            settings = SettingsWindowController(
                read: Self.settingsSnapshot,
                send: { [weak self] in self?.applySetting($0) },
                exclusions: { [weak self] in self?.makeExcludedAppsMenu() ?? NSMenu() }
            )
        }
        settings?.present()
    }

    private static func settingsSnapshot() -> SettingsSnapshot {
        let login = SMAppService.mainApp.status
        let sync = iCloudSync.shared
        let available = sync.isAvailable
        let enabled = sync.enabled
        let error = enabled ? LayoutManager.shared.lastSyncError?.localizedDescription : nil
        let detail: String
        if !available {
            detail = L.s("iCloud Drive недоступен", "iCloud Drive is unavailable", "iCloud 云盘不可用")
        } else if error != nil {
            detail = L.s("Ошибка синхронизации", "Sync failed", "同步失败")
        } else if enabled, let date = sync.lastSyncedAt {
            let count = LayoutManager.shared.allProfiles.filter { $0.deletedAt == nil && $0.isAutoSnapshot != true }.count
            detail = "\(L.layoutsCount(count)) · \(L.timeAgo(Int(Date().timeIntervalSince(date))))"
        } else if enabled {
            detail = L.s("Ожидается первое сохранение", "Waiting for first save", "等待首次保存")
        } else {
            detail = L.s("Общие расположения на твоих Mac", "Share layouts across your Macs", "在多台 Mac 上共享布局")
        }
        let defaults = UserDefaults.standard
        return SettingsSnapshot(
            trusted: AXIsProcessTrusted(), launchAtLogin: login == .enabled || login == .requiresApproval,
            needsLoginApproval: login == .requiresApproval,
            hideTitles: defaults.bool(forKey: LayoutManager.privacyHideTitlesPrefKey),
            excludedCount: Set(defaults.stringArray(forKey: "excludedApps") ?? []).count,
            syncEnabled: enabled, syncAvailable: available, syncDetail: detail, syncError: error,
            language: L.userPreference
        )
    }

    private func applySetting(_ action: SettingsWindowController.Action) {
        defer { refreshMenu() }
        switch action {
        case .launchAtLogin(let enabled):
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = L.s("Не удалось изменить запуск при входе", "Couldn’t change the login item", "无法更改登录项")
                alert.runModal()
            }
        case .reviewLogin:
            SMAppService.openSystemSettingsLoginItems()
        case .language(let language):
            L.userPreference = language
            setupIcon()
            Task { @MainActor in (NSApp.delegate as? AppDelegate)?.refreshAccessWindows() }
        case .hideTitles(let hide):
            UserDefaults.standard.set(hide, forKey: LayoutManager.privacyHideTitlesPrefKey)
        case .sync(let enabled):
            let service = iCloudSync.shared
            guard service.enabled != enabled, !enabled || service.isAvailable else { return }
            service.enabled = enabled
            if enabled { LayoutManager.shared.kickPush() }
        case .revealFolder:
            guard iCloudSync.shared.enabled else { return }
            revealSyncFolder()
        case .diagnostics:
            showDiagnostics()
        case .openProfile(let url):
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Helpers

    private func action(_ title: String, symbol: String, sel: Selector, key: String = "") -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        mi.target = self
        mi.image = self.symbol(symbol)
        return mi
    }

    private func symbol(_ name: String) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        img?.isTemplate = true
        return img
    }

    // MARK: - Actions

    func requestSaveLayoutFromWelcome() {
        guard AXIsProcessTrusted() else { showAccessGuide(); return }
        promptSaveLayout()
    }

    @objc private func promptSaveLayout() {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = L.s("Сохранить расположение", "Save Layout", "保存布局")
        alert.informativeText = L.s(
            "Назови это расположение окон. Можешь восстановить его в любой момент.",
            "Name this window arrangement. You can restore it anytime.",
            "为此布局命名。你可以随时还原。"
        )
        alert.alertStyle = .informational

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = LayoutManager.shared.suggestedNameForNewLayout()
        input.placeholderString = L.s("Название", "Layout name", "布局名称")
        input.bezelStyle = .roundedBezel
        alert.accessoryView = input

        alert.addButton(withTitle: L.s("Сохранить", "Save", "保存"))
        alert.addButton(withTitle: L.s("Отмена", "Cancel", "取消"))

        DispatchQueue.main.async { input.selectText(nil) }

        if alert.runModal() == .alertFirstButtonReturn {
            let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = name.isEmpty ? LayoutManager.shared.suggestedNameForNewLayout() : name

            saveLayout(named: finalName)
        }
    }

    /// Both global and menu saves require the same explicit choice for parked windows.
    func saveLayout(named name: String) {
        guard !confirmingStageSave else { return }
        if WindowEnvironment.isStageManagerActive && AXIsProcessTrusted() {
            confirmingStageSave = true
            defer { confirmingStageSave = false }
            let warn = Self.stageSaveWarning()
            NSApp.activate(ignoringOtherApps: true)
            guard warn.runModal() == .alertSecondButtonReturn else { return }
        }
        LayoutManager.shared.saveCurrentLayout(name: name)
        showManualOperationFeedback()
    }

    static func stageSaveWarning() -> NSAlert {
        let warn = NSAlert()
        warn.messageText = L.s("Stage Manager активен", "Stage Manager is active", "Stage Manager 已开启")
        warn.informativeText = L.s(
            "Окна в боковой панели могут сохраниться в неверных позициях. Лучше выключить Stage Manager перед сохранением.",
            "Windows parked in the sidebar may be saved in the wrong positions. Turn off Stage Manager before saving for better results.",
            "侧边栏中的窗口位置可能保存不准确。建议先关闭台前调度。"
        )
        warn.alertStyle = .warning
        warn.addButton(withTitle: L.s("Отмена", "Cancel", "取消"))
        warn.addButton(withTitle: L.s("Всё равно сохранить", "Save Anyway", "仍然保存"))
        return warn
    }

    @objc private func restoreProfile(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString) else { return }
        LayoutManager.shared.restoreLayout(id: id)
        showManualOperationFeedback()
    }

    @objc private func previewProfile(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString),
              let profile = LayoutManager.shared.profile(id: id) else { return }
        previewController?.close()
        let controller = PreviewWindowController(profile: profile, canRestore: { AXIsProcessTrusted() }) { [weak self] selection in
            if LayoutManager.shared.restoreSelection(selection) {
                self?.showManualOperationFeedback()
                self?.refreshMenu()
            }
        }
        controller.onClose = { [weak self, weak controller] in
            if self?.previewController === controller { self?.previewController = nil }
        }
        previewController = controller
        controller.present()
    }

    static func deletionPrompt(for profile: LayoutProfile) -> NSAlert {
        let prompt = NSAlert()
        prompt.messageText = L.s("Удалить «\(profile.name)»?", "Delete “\(profile.name)”?", "删除“\(profile.name)”？")
        let date = DateFormatter.localizedString(from: profile.capturedAt, dateStyle: .medium, timeStyle: .medium)
        let count = profile.windows.count
        prompt.informativeText = L.s(
            "\(date) · Окон \(count)\n\nОтменить удаление нельзя. При синхронизации расположение удалится и с других Mac.",
            "\(date) · Windows saved \(count)\n\nThis cannot be undone. Syncing will also remove this layout from your other Macs.",
            "\(date) · \(count) 个窗口\n\n删除后无法撤销。同步时，此布局也会从其他 Mac 上删除。"
        )
        prompt.alertStyle = .warning
        prompt.addButton(withTitle: L.s("Отмена", "Cancel", "取消"))
        prompt.addButton(withTitle: L.s("Удалить", "Delete", "删除")).hasDestructiveAction = true
        return prompt
    }

    @objc private func deleteProfile(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString),
              let profile = LayoutManager.shared.profile(id: id) else { return }
        NSApp.activate(ignoringOtherApps: true)
        guard Self.deletionPrompt(for: profile).runModal() == .alertSecondButtonReturn else { return }
        // The modal loop can deliver edits from another Mac while the user is deciding.
        guard let current = LayoutManager.shared.profile(id: id),
              LayoutManager.sameContent([current], [profile]) else {
            showPersistenceError(ProfileFileStore.StoreError.changedOnDisk)
            refreshMenu()
            return
        }
        if !LayoutManager.shared.deleteProfile(id: id), let error = LayoutManager.shared.lastStorageError {
            showPersistenceError(error)
        }
        refreshMenu()
    }

    @objc private func renameProfile(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString),
              let profile = LayoutManager.shared.profile(id: id) else { return }

        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = L.s("Переименовать расположение", "Rename Layout", "重命名布局")
        alert.informativeText = L.s("Введи новое название.", "Enter a new name.", "请输入新名称。")
        alert.alertStyle = .informational

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = profile.name
        input.bezelStyle = .roundedBezel
        alert.accessoryView = input

        alert.addButton(withTitle: L.s("Сохранить", "Save", "保存"))
        alert.addButton(withTitle: L.s("Отмена", "Cancel", "取消"))

        DispatchQueue.main.async { input.selectText(nil) }

        if alert.runModal() == .alertFirstButtonReturn {
            let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                if !LayoutManager.shared.renameProfile(id: id, to: name), let error = LayoutManager.shared.lastStorageError {
                    showPersistenceError(error)
                }
                refreshMenu()
            }
        }
    }

    @objc private func toggleAutoRestore() {
        let key = "autoRestore"
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
        NotificationCenter.default.post(name: RestoreScheduler.preferenceDidChangeNotification, object: nil)
        refreshMenu()
    }

    func showPersistenceError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L.s("Не удалось сохранить изменения", "Couldn't save changes", "无法保存更改")
        if case .changedOnDisk? = error as? ProfileFileStore.StoreError {
            alert.informativeText = error.localizedDescription
        } else {
            alert.informativeText = L.s(
                "Изменения не сохранены. Проверь доступ к файлу расположений и свободное место. Если файл повреждён, восстанови его из резервной копии и перезапусти WindowLayout.",
                "Changes were not saved. Check access to the layouts file and free disk space. If the file is damaged, restore a backup and restart WindowLayout.",
                "更改未保存。请检查布局文件的访问权限和磁盘可用空间。如果文件已损坏，请从备份恢复并重新启动 WindowLayout。"
            ) + "\n\n" + error.localizedDescription
        }
        alert.alertStyle = .warning
        alert.addButton(withTitle: L.s("Закрыть", "Close", "关闭"))
        alert.runModal()
    }

    @objc private func showDiagnostics() {
        DispatchQueue.main.async { [weak self] in self?.presentDiagnostics() }
    }

    private func presentDiagnostics() {
        guard !diagnosticsOpen else { return }
        diagnosticsOpen = true
        defer { diagnosticsOpen = false }

        let trusted = AXIsProcessTrusted()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let text = L.diagnosticsText(version: version, build: build,
                                     macOS: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
                                     displayCount: NSScreen.screens.count, trusted: trusted,
                                     report: LayoutManager.shared.lastOperationReport)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 410, height: 190))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let preview = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        preview.string = text
        preview.isEditable = false
        preview.isSelectable = true
        preview.isVerticallyResizable = true
        preview.isHorizontallyResizable = false
        preview.autoresizingMask = [.width]
        preview.maxSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        preview.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        preview.textContainer?.widthTracksTextView = true
        preview.textContainerInset = NSSize(width: 8, height: 8)
        preview.font = .systemFont(ofSize: 13)
        preview.setAccessibilityLabel(L.s("Текст диагностики", "Diagnostics preview", "诊断预览"))
        scroll.documentView = preview

        let alert = NSAlert()
        alert.messageText = L.s("Диагностика WindowLayout", "WindowLayout Diagnostics", "WindowLayout 诊断")
        alert.informativeText = trusted
            ? L.s("Можно скопировать показанный текст. Этот текст диагностики не отправляется автоматически.",
                  "You can copy the text shown below. This diagnostic text is not sent automatically.", "可以复制下方显示的文字，此诊断文本不会自动发送。")
            : L.s("macOS не подтвердила доступ для этой копии. В разделе «Настроить доступ» есть инструкция на случай, если переключатель уже включён.",
                  "macOS hasn’t granted this copy access. Choose Set Up Access for help if the switch is already on.",
                  "macOS 尚未授权当前副本。如果开关已开启，请选择“设置权限”查看说明。")
            + "\n\n" + L.s("Запущенная копия (путь не копируется):", "Running copy (path is not copied):",
                            "正在运行的副本（路径不会复制）：") + "\n" + Bundle.main.bundleURL.path
        alert.accessoryView = scroll
        let close = alert.addButton(withTitle: L.s("Закрыть", "Close", "关闭"))
        close.keyEquivalent = "\u{1b}"
        let copy = alert.addButton(withTitle: L.s("Скопировать диагностику", "Copy Diagnostics", "复制诊断信息"))
        copy.keyEquivalent = ""
        if !trusted {
            alert.addButton(withTitle: L.s("Настроить доступ…", "Set Up Access…", "设置权限…"))
        }

        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertSecondButtonReturn:
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if !pasteboard.setString(text, forType: .string) { NSSound.beep() }
        case .alertThirdButtonReturn where !trusted:
            showAccessGuide()
        default: break
        }
    }

    // MARK: - Error reports

    @objc private func reportIssue() {
        DispatchQueue.main.async { [weak self] in self?.presentIssueReport() }
    }

    private func presentIssueReport() {
        guard !issueReportOpen else { return }
        issueReportOpen = true
        defer { issueReportOpen = false }
        guard let url = L.issueReportURL(
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            macOS: ProcessInfo.processInfo.operatingSystemVersion,
            displayCount: NSScreen.screens.count, trusted: AXIsProcessTrusted(),
            report: LayoutManager.shared.lastOperationReport
        ), let previewText = L.issueReportPreview(url: url) else { NSSound.beep(); return }

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 410, height: 190))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let preview = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        preview.string = previewText
        preview.isEditable = false
        preview.isSelectable = true
        preview.isVerticallyResizable = true
        preview.isHorizontallyResizable = false
        preview.autoresizingMask = [.width]
        preview.maxSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        preview.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        preview.textContainer?.widthTracksTextView = true
        preview.textContainerInset = NSSize(width: 8, height: 8)
        preview.font = .systemFont(ofSize: 13)
        preview.setAccessibilityLabel(L.s("Предпросмотр сообщения", "Report preview", "报告预览"))
        scroll.documentView = preview

        let confirmation = NSAlert()
        confirmation.messageText = L.s("Сообщить об ошибке", "Report a Bug", "报告问题")
        confirmation.informativeText = L.s(
            "При открытии github.com получит показанный текст. В браузере можно дополнить сообщение. Оно станет публичным только после нажатия кнопки публикации на GitHub.",
            "Opening github.com will send it the text shown below. You can add details in your browser. It becomes public only when you submit it on GitHub.",
            "打开 github.com 时，将向其发送下方文字。您可以在浏览器中补充详情。只有在 GitHub 上提交后，内容才会公开。"
        )
        confirmation.accessoryView = scroll
        confirmation.addButton(withTitle: L.s("Отмена", "Cancel", "取消"))
        let open = confirmation.addButton(withTitle: L.s("Открыть GitHub", "Open GitHub", "打开 GitHub"))
        open.keyEquivalent = ""
        NSApp.activate(ignoringOtherApps: true)
        guard confirmation.runModal() == .alertSecondButtonReturn else { return }
        if !NSWorkspace.shared.open(url) {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = L.s("Не удалось открыть GitHub", "Couldn't open GitHub", "无法打开 GitHub")
            alert.informativeText = L.s("Проверь браузер по умолчанию и попробуй ещё раз.",
                                       "Check your default browser and try again.", "请检查默认浏览器后重试。")
            alert.addButton(withTitle: L.s("Закрыть", "Close", "关闭"))
            alert.runModal()
        }
    }

    private func makeAutomaticReportsMenuItem() -> NSMenuItem {
        let reporter = ErrorReporter.shared
        let available = reporter.destinationHost != nil
        let item = action(
            available
                ? L.s("Автоотчёты об ошибках", "Automatic error reports", "自动错误报告")
                : L.s("Автоотчёты недоступны в этой сборке", "Automatic reports unavailable in this build", "此版本不支持自动报告"),
            symbol: "paperplane", sel: #selector(toggleAutomaticReports)
        )
        item.isEnabled = available
        item.state = available && reporter.isEnabled ? .on : .off
        item.toolTip = available
            ? L.s("Отправка включается только после согласия. Нажми ещё раз, чтобы выключить.",
                  "Sending starts only with your consent. Click again to turn it off.", "仅在您同意后开始发送。再次点击即可关闭。")
            : L.s("Адрес приёма отчётов не настроен. Можно сообщить об ошибке через GitHub.",
                  "No reporting destination is configured. You can report a bug through GitHub.", "尚未配置报告接收地址。您可以通过 GitHub 报告问题。")
        return item
    }

    @objc private func toggleAutomaticReports() {
        let reporter = ErrorReporter.shared
        if reporter.isEnabled {
            reporter.setEnabled(false)
            refreshMenu()
            return
        }
        guard let host = reporter.destinationHost else { refreshMenu(); return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L.s("Включить автоотчёты об ошибках?", "Enable automatic error reports?", "启用自动错误报告？")
        alert.informativeText = L.automaticReportsConsent(destinationHost: host)
        alert.addButton(withTitle: L.s("Отмена", "Cancel", "取消"))
        let enable = alert.addButton(withTitle: L.s("Включить", "Enable", "启用"))
        enable.keyEquivalent = ""
        if alert.runModal() == .alertSecondButtonReturn, reporter.destinationHost == host {
            reporter.setEnabled(true)
        }
        refreshMenu()
    }

    @objc private func revealSyncFolder() {
        guard let folder = iCloudSync.shared.syncFolderURL else { return }
        // Folder may be missing if sync was just disabled and macOS hasn't created it yet,
        // or if the user manually deleted it. Create on demand so Finder always opens
        // *something* and the user gets visible feedback.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private var showingArchives = false

    @MainActor @objc private func showArchivedBackups() {
        guard !showingArchives else { return }
        showingArchives = true
        Task { @MainActor in
            defer { showingArchives = false }
            let copies = await Task.detached(priority: .userInitiated) {
                UpdateInstaller.archivedBackups()
            }.value
            let alert = NSAlert()
            alert.messageText = L.s("Старые копии приложения", "Older App Backups", "旧版应用备份")
            NSApp.activate(ignoringOtherApps: true)
            guard !copies.isEmpty else {
                alert.informativeText = L.s("Старых копий с подтверждённой версией не найдено.",
                                            "No verified older copies were found.", "未找到已验证的旧版备份。")
                alert.runModal()
                return
            }
            alert.informativeText = L.s(
                "Здесь только прошлые сборки. Копия для отката и сохранённые расположения в список не входят.",
                "Only older app builds appear here. Your current rollback copy and saved layouts are excluded.",
                "这里只列出旧版应用，不包括当前的回退备份和已保存的布局。"
            )
            let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
            picker.setAccessibilityLabel(alert.messageText)
            for copy in copies {
                picker.menu?.addItem(withTitle: "WindowLayout \(copy.version)", action: nil, keyEquivalent: "")
            }
            picker.selectItem(at: 0)
            alert.accessoryView = picker
            alert.addButton(withTitle: L.s("Показать в Finder", "Show in Finder", "在访达中显示"))
            alert.addButton(withTitle: L.s("Закрыть", "Close", "关闭"))
            guard alert.runModal() == .alertFirstButtonReturn,
                  copies.indices.contains(picker.indexOfSelectedItem) else { return }
            let copy = copies[picker.indexOfSelectedItem]
            guard let url = await Task.detached(priority: .userInitiated, operation: {
                UpdateInstaller.verifiedArchiveURL(copy)
            }).value else {
                let changed = NSAlert()
                changed.messageText = L.s("Список копий изменился. Открой его заново.",
                                          "The backup list changed. Reopen it and try again.", "备份列表已更改，请重新打开。")
                changed.runModal()
                return
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @objc private func showAccessGuide() {
        Task { @MainActor in (NSApp.delegate as? AppDelegate)?.showAccessGuide() }
    }

    @objc private func showWelcome() {
        (NSApp.delegate as? AppDelegate)?.showOnboarding()
    }
}
