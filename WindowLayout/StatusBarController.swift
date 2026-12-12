import AppKit
import ServiceManagement

class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var diagnosticsOpen = false
    private var issueReportOpen = false
    private var previewController: PreviewWindowController?

    override init() {
        super.init()
        setupIcon()
        menu.minimumWidth = 280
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
        button.toolTip = L.s("WindowLayout — расположения окон",
                             "WindowLayout — window arrangements",
                             "WindowLayout — 窗口布局")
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
        button.image = icon
        button.toolTip = "WindowLayout · \(report.summary)"

        flashGeneration &+= 1
        let myGen = flashGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.flashGeneration == myGen else { return }
            let img = self.defaultIconImage()
            img?.isTemplate = true
            self.statusItem.button?.image = img
        }
    }

    func refreshMenu() {
        menu.removeAllItems()

        let isAccessible = AXIsProcessTrusted()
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
                L.s("Разрешить Универсальный доступ →", "Enable Accessibility Access →", "开启辅助功能权限 →"),
                symbol: "lock.open",
                sel: #selector(openAccessibilitySettings)
            ))
        } else {
            menu.addItem(action(
                L.s("Сохранить новое расположение…", "Save New Layout…", "保存新布局…"),
                symbol: "square.and.arrow.down",
                sel: #selector(promptSaveLayout),
                key: "s"
            ))
        }

        if !currentProfiles.isEmpty {
            menu.addItem(.separator())
            menu.addItem(sectionHeader(L.s("СОХРАНЁННЫЕ РАСПОЛОЖЕНИЯ", "SAVED LAYOUTS", "已保存的布局")))
            for profile in currentProfiles {
                addProfileItems(profile, canRestore: isAccessible)
            }
            let preview = NSMenuItem(title: L.s("Предпросмотр и выбор окон…", "Preview and Select Windows…", "预览并选择窗口…"),
                                     action: nil, keyEquivalent: "")
            preview.image = symbol("rectangle.inset.filled.and.person.filled")
            let previews = NSMenu()
            previews.autoenablesItems = false
            for profile in currentProfiles {
                let item = action(profile.name, symbol: "display", sel: #selector(previewProfile(_:)))
                item.representedObject = profile.id.uuidString
                previews.addItem(item)
            }
            preview.submenu = previews
            menu.addItem(preview)
        }

        if !isAccessible {
            menu.addItem(.separator())
            menu.addItem(action(L.s("Проверить доступ…", "Check Access…", "检查权限…"),
                                symbol: "checkmark.shield", sel: #selector(showDiagnostics)))
        } else if let report = LayoutManager.shared.lastOperationReport {
            menu.addItem(.separator())
            menu.addItem(action("\(report.summary)…", symbol: "info.circle", sel: #selector(showDiagnostics)))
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
            let warn = NSMenuItem(
                title: L.s("⚠︎ Stage Manager активен — автовосстановление пропускается",
                           "⚠︎ Stage Manager active — auto-restore skipped",
                           "⚠︎ Stage Manager 已开启 — 自动还原已跳过"),
                action: nil, keyEquivalent: ""
            )
            warn.isEnabled = false
            warn.image = symbol("exclamationmark.triangle")
            menu.addItem(warn)
        }

        // Hotkeys hint (disabled, informative)
        let hint = NSMenuItem(
            title: L.s("Хоткеи: ⌘⇧⌥S — сохранить, ⌘⇧⌥R — восстановить",
                       "Hotkeys: ⌘⇧⌥S save · ⌘⇧⌥R restore",
                       "快捷键：⌘⇧⌥S 保存 · ⌘⇧⌥R 还原"),
            action: nil, keyEquivalent: ""
        )
        hint.isEnabled = false
        hint.image = symbol("keyboard")
        menu.addItem(hint)

        let login = action(
            L.s("Запускать при входе", "Launch at Login", "登录时启动"),
            symbol: "arrow.up.circle",
            sel: #selector(toggleLaunchAtLogin)
        )
        login.state = isLoginEnabled ? .on : .off
        menu.addItem(login)

        menu.addItem(makeSyncMenuItem())

        // Privacy toggle — opt-in, hides window titles in saved/synced layouts.
        let privacy = action(
            L.s("Не сохранять заголовки окон",
                "Don't save window titles",
                "不保存窗口标题"),
            symbol: "eye.slash",
            sel: #selector(togglePrivacyHideTitles)
        )
        privacy.state = UserDefaults.standard.bool(forKey: LayoutManager.privacyHideTitlesPrefKey) ? .on : .off
        privacy.toolTip = L.s(
            "Окна одного приложения будут различаться по порядку, а не по тайтлу.",
            "Windows of the same app will be matched by order instead of title.",
            "同一应用的窗口将按顺序而非标题匹配。"
        )
        menu.addItem(privacy)

        // Excluded apps submenu (only when we have AX — otherwise useless)
        if isAccessible {
            menu.addItem(makeExcludedAppsMenu())
        }

        // Language submenu
        menu.addItem(makeLanguageMenu())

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

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 50))

        let title = NSTextField(labelWithString: DisplayConfiguration.friendlyName())
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.frame = NSRect(x: 14, y: 28, width: 252, height: 17)
        view.addSubview(title)

        let sub = NSTextField(labelWithString: headerSubtitle(isAccessible: isAccessible, count: profileCount))
        sub.font = .systemFont(ofSize: 11)
        sub.textColor = isAccessible ? .secondaryLabelColor : .systemOrange
        sub.frame = NSRect(x: 14, y: 8, width: 252, height: 15)
        view.addSubview(sub)

        item.view = view
        return item
    }

    private func headerSubtitle(isAccessible: Bool, count: Int) -> String {
        if !isAccessible {
            return L.s("⚠️  Нужен Универсальный доступ",
                       "⚠️  Accessibility access required",
                       "⚠️  需要辅助功能权限")
        }
        if count == 0 {
            return L.s("Нет сохранённых расположений",
                       "No layouts saved for this setup",
                       "此配置尚无保存的布局")
        }
        let hint = L.s("· ⌥ удалить · ⌘ переименовать",
                       "· ⌥ delete · ⌘ rename",
                       "· ⌥ 删除 · ⌘ 重命名")
        return "\(L.layoutsCount(count)) \(hint)"
    }

    private func sectionHeader(_ text: String) -> NSMenuItem {
        let item = NSMenuItem()
        item.isEnabled = false
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .tertiaryLabelColor
        label.frame = NSRect(x: 14, y: 2, width: 252, height: 14)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 18))
        view.addSubview(label)
        item.view = view
        return item
    }

    // MARK: - Profile items

    private func addProfileItems(_ profile: LayoutProfile, canRestore: Bool) {
        let age = L.timeAgo(Int(Date().timeIntervalSince(profile.capturedAt)))

        let restore = NSMenuItem(title: profile.name, action: #selector(restoreProfile(_:)), keyEquivalent: "")
        restore.target = self
        restore.representedObject = profile.id.uuidString
        restore.image = symbol("arrow.counterclockwise.circle.fill")
        restore.attributedTitle = layoutTitleAttributed(name: profile.name, age: age)
        restore.isEnabled = canRestore
        menu.addItem(restore)

        let deleteWord = L.s("Удалить", "Delete", "删除")
        let del = NSMenuItem(title: "\(deleteWord) «\(profile.name)»",
                             action: #selector(deleteProfile(_:)), keyEquivalent: "")
        del.target = self
        del.representedObject = profile.id.uuidString
        del.keyEquivalentModifierMask = .option
        del.isAlternate = true
        del.image = symbol("trash.fill")
        menu.addItem(del)

        let renameWord = L.s("Переименовать", "Rename", "重命名")
        let ren = NSMenuItem(title: "\(renameWord) «\(profile.name)»…",
                             action: #selector(renameProfile(_:)), keyEquivalent: "")
        ren.target = self
        ren.representedObject = profile.id.uuidString
        ren.keyEquivalentModifierMask = .command
        ren.isAlternate = true
        ren.image = symbol("pencil")
        menu.addItem(ren)
    }

    private func layoutTitleAttributed(name: String, age: String) -> NSAttributedString {
        let padding = String(repeating: " ", count: max(0, 28 - name.count))
        let full = "\(name)\(padding)\(age)"
        let attr = NSMutableAttributedString(string: full)
        attr.addAttributes([
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor
        ], range: NSRange(location: 0, length: name.count))
        attr.addAttributes([
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor
        ], range: NSRange(location: name.count, length: full.count - name.count))
        return attr
    }

    // MARK: - Excluded apps submenu

    private func makeExcludedAppsMenu() -> NSMenuItem {
        let parent = NSMenuItem(
            title: L.s("Исключённые приложения", "Excluded Apps", "排除的应用"),
            action: nil, keyEquivalent: ""
        )
        parent.image = symbol("hand.raised")

        let sub = NSMenu()
        sub.autoenablesItems = false

        let excluded = Set(UserDefaults.standard.stringArray(forKey: "excludedApps") ?? [])
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }

        if apps.isEmpty {
            let empty = NSMenuItem(title: L.s("Нет запущенных", "None running", "暂无运行的应用"),
                                   action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        } else {
            for app in apps {
                guard let name = app.localizedName, let bid = app.bundleIdentifier else { continue }
                let it = NSMenuItem(title: name, action: #selector(toggleExcludedApp(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = bid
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

        parent.submenu = sub
        return parent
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

    // MARK: - Language submenu

    private func makeLanguageMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: L.s("Язык", "Language", "语言"),
                                action: nil, keyEquivalent: "")
        parent.image = symbol("globe")

        let sub = NSMenu()
        let current = L.userPreference
        for lang in L.Lang.allCases {
            let item = NSMenuItem(title: lang.displayName,
                                  action: #selector(setLanguage(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = lang.rawValue
            item.state = (lang == current) ? .on : .off
            sub.addItem(item)
        }
        parent.submenu = sub
        return parent
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = L.Lang(rawValue: raw) else { return }
        L.userPreference = lang
        refreshMenu()
        // Update tooltip after language change
        if let button = statusItem.button {
            button.toolTip = L.s("WindowLayout — расположения окон",
                                 "WindowLayout — window arrangements",
                                 "WindowLayout — 窗口布局")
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

    // MARK: - Launch at Login

    private var isLoginEnabled: Bool { SMAppService.mainApp.status == .enabled }

    @objc private func toggleLaunchAtLogin() {
        do {
            if isLoginEnabled { try SMAppService.mainApp.unregister() }
            else              { try SMAppService.mainApp.register() }
        } catch { }
        refreshMenu()
    }

    // MARK: - Actions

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

            // Warn if Stage Manager is active — capturing parked sidebar positions would
            // save garbage. User can still proceed (their explicit choice).
            if WindowEnvironment.isStageManagerActive {
                let warn = NSAlert()
                warn.messageText = L.s("Stage Manager активен",
                                       "Stage Manager is active",
                                       "Stage Manager 已开启")
                warn.informativeText = L.s(
                    "Окна неактивных приложений сейчас в боковой панели Stage Manager. Сохранённое расположение запомнит их именно там, и при восстановлении окна окажутся в той же боковой парковке. Выключи Stage Manager перед сохранением.",
                    "Inactive apps' windows are currently parked in Stage Manager's sidebar. The saved layout will record those parked positions, and restoring will put windows back in the sidebar. Turn off Stage Manager first.",
                    "非活动应用的窗口当前位于 Stage Manager 侧边栏中。保存的布局将记录这些位置,还原时窗口会回到侧边栏。请先关闭 Stage Manager。"
                )
                warn.alertStyle = .warning
                warn.addButton(withTitle: L.s("Всё равно сохранить", "Save Anyway", "仍然保存"))
                warn.addButton(withTitle: L.s("Отмена", "Cancel", "取消"))
                if warn.runModal() != .alertFirstButtonReturn { return }
            }

            LayoutManager.shared.saveCurrentLayout(name: finalName)
            showManualOperationFeedback()
        }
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

    @objc private func deleteProfile(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString) else { return }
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
            : L.s("macOS не подтвердила доступ для этой копии. Если переключатель уже включён, закрой WindowLayout, замени в настройках только его запись на эту копию и запусти её снова.",
                  "macOS did not confirm access for this copy. If the switch is already on, quit WindowLayout, replace only its entry in Settings with this copy, and reopen it.",
                  "macOS 尚未确认当前副本的权限。如果开关已开启，请退出 WindowLayout，在系统设置中仅用此副本替换它的条目，然后重新打开。")
            + "\n\n" + L.s("Запущенная копия (путь не копируется):", "Running copy (path is not copied):",
                            "正在运行的副本（路径不会复制）：") + "\n" + Bundle.main.bundleURL.path
        alert.accessoryView = scroll
        let close = alert.addButton(withTitle: L.s("Закрыть", "Close", "关闭"))
        close.keyEquivalent = "\u{1b}"
        let copy = alert.addButton(withTitle: L.s("Скопировать диагностику", "Copy Diagnostics", "复制诊断信息"))
        copy.keyEquivalent = ""
        if !trusted {
            alert.addButton(withTitle: L.s("Открыть настройки", "Open Settings", "打开设置"))
        }

        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertSecondButtonReturn:
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if !pasteboard.setString(text, forType: .string) { NSSound.beep() }
        case .alertThirdButtonReturn where !trusted:
            openAccessibilitySettings()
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

    @objc private func togglePrivacyHideTitles() {
        let key = LayoutManager.privacyHideTitlesPrefKey
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
        refreshMenu()
    }

    // MARK: - iCloud sync menu

    private func makeSyncMenuItem() -> NSMenuItem {
        let sync = iCloudSync.shared
        let count = LayoutManager.shared.allProfiles.filter { $0.deletedAt == nil && $0.isAutoSnapshot != true }.count

        let title: String
        if !sync.isAvailable {
            title = L.s("Синхронизация iCloud (iCloud Drive выключен)",
                        "Sync via iCloud (iCloud Drive disabled)",
                        "iCloud 同步(iCloud Drive 未启用)")
        } else if sync.enabled, LayoutManager.shared.lastSyncError != nil {
            title = L.s("Синхронизация iCloud · ошибка", "Sync via iCloud · error", "iCloud 同步 · 错误")
        } else if sync.enabled, let date = sync.lastSyncedAt {
            let age = L.timeAgo(Int(Date().timeIntervalSince(date)))
            title = L.s("Синхронизация iCloud · \(count) · \(age)",
                        "Sync via iCloud · \(count) layouts · \(age)",
                        "iCloud 同步 · \(count) 个 · \(age)")
        } else if sync.enabled {
            title = L.s("Синхронизация iCloud · ожидает первого сохранения",
                        "Sync via iCloud · waiting for first save",
                        "iCloud 同步 · 等待首次保存")
        } else {
            title = L.s("Синхронизация iCloud",
                        "Sync via iCloud",
                        "iCloud 同步")
        }
        let item = action(title, symbol: "icloud", sel: #selector(toggleSync))
        item.state = sync.enabled ? .on : .off
        item.isEnabled = sync.enabled || sync.isAvailable
        item.toolTip = LayoutManager.shared.lastSyncError?.localizedDescription

        if sync.enabled {
            let sub = NSMenu()
            sub.addItem(action(L.s("Выключить синхронизацию", "Turn Off Sync", "关闭同步"),
                               symbol: "icloud.slash", sel: #selector(disableSync)))
            if sync.isAvailable {
                sub.addItem(action(L.s("Показать в Finder", "Reveal in Finder", "在 Finder 中显示"),
                                   symbol: "folder", sel: #selector(revealSyncFolder)))
            }
            item.submenu = sub
        }
        return item
    }

    @objc private func disableSync() {
        iCloudSync.shared.enabled = false
        refreshMenu()
    }

    @objc private func toggleSync() {
        let wasEnabled = iCloudSync.shared.enabled
        iCloudSync.shared.enabled.toggle()
        if iCloudSync.shared.enabled {
            // Push current profiles so the iCloud copy reflects current state.
            LayoutManager.shared.kickPush()
            // If folder was just created, reveal it so the user can see it exists.
            if !wasEnabled, let folder = iCloudSync.shared.syncFolderURL,
               FileManager.default.fileExists(atPath: folder.path) {
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            }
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

    @objc private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @objc private func showWelcome() {
        (NSApp.delegate as? AppDelegate)?.showOnboarding()
    }
}
