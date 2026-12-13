import AppKit
import ApplicationServices

/// One permission flow for the running copy, including updates made in Finder.
/// AX can report trust, but cannot tell us what the user sees in Settings.
@MainActor
final class AccessGuide {
    enum Phase { case ready, confirming, resetting, waiting, adding, addingFromSetup, failed, unavailable, busy }

    private let recovery: AccessRecovery
    private(set) var phase: Phase = .ready
    private var busy = false
    private var checkingUpdates = false
    private var showManual = false
    private weak var moreButton: NSButton?
    private var language: L.Lang?
    private var openedSettings = false
    private var isAdding: Bool { phase == .adding || phase == .addingFromSetup }
    private var copiedPath: Bool?
    let recoverButton = NSButton()
    let manualButton = NSButton()
    let confirmButton = NSButton()
    let cancelButton = NSButton()

    private let probe: () -> Bool
    private let bundleURL: URL
    private let openSettings: () -> Void
    private let reveal: (URL) -> Void
    private let copyPath: (String) -> Bool
    private let needsInstall: Bool
    private let illustration = AccessIllustration(frame: .zero)
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let intro = NSTextField(wrappingLabelWithString: "")
    let disclosure = NSButton()
    private let explanation = NSTextField(wrappingLabelWithString: "")
    private let details = NSStackView()
    private var standalone = false
    private let retry = NSTextField(labelWithString: "")
    private let path: NSTextField
    private let location = NSStackView()
    let missingButton = NSButton()
    let promptButton = NSButton()
    private let stack = NSStackView()
    private var steps: [NSButton] = []
    private(set) var trusted: Bool?
    private(set) var selectedStep = 0
    private(set) var isExpanded: Bool
    let settingsButton = NSButton()
    let copyAndOpenButton = NSButton()
    let finderButton = NSButton()
    let doneButton = NSButton()

    init(isAccessibilityTrusted: @escaping () -> Bool, bundleURL: URL, expanded: Bool,
         openSettings: (() -> Void)? = nil, reveal: ((URL) -> Void)? = nil,
         recovery: AccessRecovery? = nil, copyPath: ((String) -> Bool)? = nil) {
        self.recovery = recovery ?? .live(at: bundleURL)
        self.probe = isAccessibilityTrusted
        self.bundleURL = bundleURL
        self.openSettings = openSettings ?? {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        self.reveal = reveal ?? { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
        self.copyPath = copyPath ?? { Self.writePath($0, to: .general) }
        self.isExpanded = expanded
        self.needsInstall = bundleURL.pathComponents.contains("AppTranslocation")
            || (bundleURL.path.hasPrefix("/Volumes/")
                && (try? bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true)
        path = NSTextField(labelWithString: bundleURL.path)
    }

    func install(in window: NSWindow, header: NSView? = nil, more: NSButton? = nil) {
        guard let content = window.contentView else { return }
        moreButton = more
        standalone = header == nil
        let width: CGFloat = 444
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.widthAnchor.constraint(equalToConstant: width)
        ])
        func row(_ view: NSView) {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        if let header {
            row(header)
            let divider = NSBox()
            divider.boxType = .separator
            row(divider)
        }

        icon.symbolConfiguration = .init(pointSize: 18, weight: .medium)
        icon.setAccessibilityElement(false)
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        let status = NSStackView(views: [icon, title, NSView()])
        status.alignment = .centerY
        row(status)
        intro.preferredMaxLayoutWidth = width
        row(intro)
        stack.setCustomSpacing(18, after: intro)

        disclosure.isBordered = false
        disclosure.imagePosition = .imageLeading
        disclosure.font = .systemFont(ofSize: 13, weight: .semibold)
        disclosure.contentTintColor = .controlAccentColor
        disclosure.target = self
        disclosure.action = #selector(toggleDetails)
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 7
        explanation.preferredMaxLayoutWidth = width
        row(explanation)
        stack.setCustomSpacing(8, after: explanation)
        recoverButton.action = #selector(offerRecovery)
        manualButton.action = #selector(toggleManual)
        row(illustration)
        stack.setCustomSpacing(8, after: illustration)
        illustration.heightAnchor.constraint(equalToConstant: 110).isActive = true
        for index in instructions.indices {
            let button = NSButton(title: "", target: self, action: #selector(selectStep(_:)))
            button.tag = index
            button.isBordered = false
            button.alignment = .left
            button.imagePosition = .imageLeading
            button.font = .systemFont(ofSize: 13)
            details.addArrangedSubview(button)
            button.heightAnchor.constraint(equalToConstant: 22).isActive = true
            steps.append(button)
        }
        retry.font = .systemFont(ofSize: 12)
        retry.textColor = .secondaryLabelColor
        details.addArrangedSubview(retry)
        row(details)
        path.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        path.textColor = .secondaryLabelColor
        path.isSelectable = true
        path.lineBreakMode = .byTruncatingMiddle
        path.toolTip = bundleURL.path
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        missingButton.action = #selector(addFromSetup)
        promptButton.action = #selector(promptFromSetup)
        location.alignment = .centerY
        location.addArrangedSubview(path)
        for button in [missingButton, promptButton] {
            button.isBordered = false
            button.font = disclosure.font
            button.contentTintColor = .controlAccentColor
            button.target = self
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            location.addArrangedSubview(button)
        }
        row(location)

        settingsButton.action = #selector(requestAccess)
        copyAndOpenButton.action = #selector(copyAndOpen)
        finderButton.action = #selector(showCopy)
        doneButton.action = #selector(dismiss)
        cancelButton.action = #selector(cancelRecovery)
        confirmButton.hasDestructiveAction = true
        confirmButton.action = #selector(confirmRecovery)
        for button in [settingsButton, copyAndOpenButton, finderButton, doneButton, recoverButton, manualButton, confirmButton, cancelButton] {
            button.target = self
            button.bezelStyle = .rounded
        }
        settingsButton.bezelColor = .controlAccentColor
        copyAndOpenButton.bezelColor = .controlAccentColor
        recoverButton.bezelColor = .controlAccentColor
        let buttons = NSStackView(views: [disclosure, NSView(), doneButton, manualButton, finderButton,
                                         settingsButton, copyAndOpenButton, recoverButton, cancelButton, confirmButton])
        buttons.alignment = .centerY
        buttons.spacing = 8
        row(buttons)
        refreshAccess()
    }

    private var instructions: [String] {
        [
            L.s("В настройках выдели только WindowLayout и нажми «−».",
                "In Settings, select only WindowLayout and click −.", "在系统设置中仅选中 WindowLayout，然后点按“−”。"),
            L.s("Нажми «+» и выбери запущенную копию по пути ниже.",
                "Click + and choose the running copy at the path below.", "点按“+”，选择下方路径中的当前副本。"),
            L.s("Включи доступ и вернись в WindowLayout.",
                "Turn on access and return to WindowLayout.", "打开权限开关并返回 WindowLayout。")
        ]
    }

    private func localizeControls() {
        intro.stringValue = needsInstall
            ? L.s("Это временная копия. Скопируй WindowLayout в «Программы», закрой текущую копию через меню и запусти приложение из «Программ». Затем настрой доступ.",
                  "This copy is running from a temporary folder or disk image. Copy WindowLayout to Applications, quit this copy from the menu bar and open the installed app before granting access.",
                  "当前副本位于临时文件夹或磁盘映像中。请先将 WindowLayout 复制到“应用程序”，从菜单栏退出当前副本，再从“应用程序”打开并授权。")
            : L.s("Включи WindowLayout в настройках macOS, чтобы возвращать окна на свои места.",
                  "Enable WindowLayout in System Settings so it can move your windows back into place.",
                  "请在系统设置中开启 WindowLayout，以便将窗口恢复到原来的位置。")
        settingsButton.title = L.s("Открыть настройки", "Open Settings", "打开设置")
        copyAndOpenButton.title = L.s("Скопировать путь и открыть настройки", "Copy Path and Open Settings", "拷贝路径并打开设置")
        cancelButton.title = L.s("Отмена", "Cancel", "取消")
        confirmButton.title = L.s("Сбросить и запросить заново", "Reset and Request Again", "重置并重新请求")
        missingButton.title = L.s("Нет в списке?", "Not listed?", "列表中没有？")
        promptButton.title = L.s("Запросить доступ", "Request Access", "请求权限")
        for (index, text) in instructions.enumerated() {
            let button = steps[index]
            button.title = text
            button.setAccessibilityLabel("\(index + 1). \(text)")
            button.toolTip = L.s("Показать шаг на примере", "Show this step in the example", "在示例中显示此步骤")
        }
        retry.stringValue = L.s(
            "Если доступ не появится, перезапусти WindowLayout.",
            "If access is still missing, quit and reopen WindowLayout.",
            "如果仍未获得权限，请退出并重新打开 WindowLayout。")
    }

    func refreshAccess() {
        let granted = probe()
        let currentLanguage = L.userPreference
        guard trusted != granted || language != currentLanguage else { return }
        if language != currentLanguage {
            language = currentLanguage
            // Never reuse a pending confirmation after its wording changes.
            if phase == .confirming { phase = .ready }
            localizeControls()
        }
        trusted = granted
        if granted && phase != .resetting {
            phase = .ready
            isExpanded = false
            openedSettings = false
            copiedPath = nil
            selectedStep = 0
            showManual = false
        }
        updateDetails()
    }

    func setBusy(_ busy: Bool) {
        self.busy = busy
        if busy && phase == .confirming { phase = .ready }
        updateDetails()
    }

    /// A network check only conflicts with reset and backup operations.
    /// Leave navigation and the close button usable while the network is slow.
    func setCheckingUpdates(_ checking: Bool) {
        guard checkingUpdates != checking else { return }
        checkingUpdates = checking
        if checking && phase == .confirming { phase = .ready }
        updateDetails()
    }

    @objc private func offerRecovery() {
        refreshAccess()
        guard (phase == .ready || phase == .busy || phase == .unavailable), !busy, trusted == false,
              !recoverButton.isHidden, recoverButton.isEnabled else { return }
        phase = recovery.canReset() ? .confirming : .unavailable
        updateDetails()
    }

    @objc private func cancelRecovery() {
        guard phase == .confirming else { return }
        phase = .ready
        updateDetails()
    }

    @objc private func confirmRecovery() {
        refreshAccess()
        guard phase == .confirming, !busy, !checkingUpdates, trusted == false else { return }
        phase = .resetting
        showManual = false
        updateDetails()
        Task { @MainActor in
            let completed = await UpdateMenuController.shared.withAccessRecovery {
                guard !self.busy, self.recovery.canReset(), !self.probe() else {
                    self.phase = .unavailable
                    return false
                }
                return await self.recovery.reset()
            }
            if phase == .resetting {
                switch completed {
                case nil: phase = .busy
                case .some(true): phase = .waiting
                case .some(false):
                    phase = .failed
                    showManual = true
                }
            }
            // A grant can arrive while the confirmation is open or the command is running.
            // Exit status alone is never a reason to show a green check.
            trusted = nil
            refreshAccess()
            if phase == .waiting, trusted == false { recovery.prompt() }
        }
    }

    @objc private func addFromSetup() {
        refreshAccess()
        guard phase == .ready, trusted == false, openedSettings, !needsInstall,
              !missingButton.isHidden, missingButton.isEnabled else { return }
        phase = .addingFromSetup
        updateDetails()
    }

    /// macOS may omit the + button. Request a decision without forgetting an existing one.
    @objc private func promptFromSetup() {
        refreshAccess()
        guard phase == .addingFromSetup, trusted == false, !needsInstall,
              !promptButton.isHidden, promptButton.isEnabled else { return }
        // Leave the request step first so a queued second click cannot ask again.
        phase = .ready
        copiedPath = nil
        recovery.prompt()
        trusted = nil
        refreshAccess()
    }

    @objc private func toggleManual() {
        refreshAccess()
        guard !manualButton.isHidden, manualButton.isEnabled else { return }
        // After a reset the entry may be absent. Never start by removing it again.
        switch phase {
        case .waiting: phase = .adding
        case .adding, .addingFromSetup:
            phase = phase == .adding ? .waiting : .ready
            copiedPath = nil
        default: showManual.toggle()
        }
        updateDetails()
    }

    func highlightStep() {
        if !details.isHidden { illustration.display(step: selectedStep, animated: true) }
    }

    @objc private func selectStep(_ sender: NSButton) { showStep(sender.tag) }

    func showStep(_ index: Int) {
        guard trusted == false, !needsInstall, phase != .waiting, !isAdding,
              steps.indices.contains(index) else { return }
        selectedStep = index
        isExpanded = true
        showManual = true
        updateDetails()
    }

    @objc private func toggleDetails() {
        guard !disclosure.isHidden, disclosure.isEnabled else { return }
        if phase == .unavailable { phase = .ready }
        showManual = false
        isExpanded.toggle()
        updateDetails()
    }

    private var explanationText: String {
        switch phase {
        case .ready:
            if !isExpanded && openedSettings {
                return L.s("Если WindowLayout нет в списке и есть кнопка «+», добавь эту копию.",
                           "If WindowLayout is missing, use + to add this copy if available.", "若列表中没有 WindowLayout 且有“+”按钮，请点按它添加此副本。")
            }
            return L.s("macOS могла запомнить прежнюю версию. Запроси доступ заново или настрой его вручную.",
                       "macOS may remember an older version. Request access again or follow the manual steps.",
                       "macOS 可能仍记着旧版本。请重新请求权限或手动设置。")
        case .confirming:
            return L.s("Сброс затронет только Универсальный доступ для всех копий WindowLayout с идентификатором com.windowlayout.app в твоей учётной записи. Другие разрешения и расположения окон сохранятся.\n\nЗатем нужно будет снова выдать доступ в macOS.",
                       "This resets only Accessibility for all copies of WindowLayout with the identifier com.windowlayout.app in your account. Other permissions and saved layouts stay intact.\n\nYou’ll need to grant access again in macOS.",
                       "仅重置当前账户中标识符为 com.windowlayout.app 的所有 WindowLayout 副本的辅助功能权限。其他权限和已保存的布局不受影响。\n\n随后需在 macOS 中重新授权。")
        case .resetting:
            return L.s("Проверяем запущенную копию и сбрасываем её разрешение…",
                       "Checking the running copy and resetting its permission…", "正在检查当前副本并重置权限…")
        case .waiting:
            return L.s("Подтверди запрос macOS или включи WindowLayout в настройках.",
                       "Approve the macOS request or enable WindowLayout in Settings.",
                       "请批准 macOS 的请求，或在系统设置中开启 WindowLayout。")
        case .adding, .addingFromSetup:
            let firstStep: String
            switch copiedPath {
            case nil:
                firstStep = L.s("Сначала скопируй путь кнопкой внизу. ", "Copy the path with the button below. ", "先点按下方按钮拷贝路径。")
            case .some(false):
                firstStep = L.s("Выдели путь внизу и нажми ⌘C. ", "Select the path below and press ⌘C. ", "选中下方路径并按 ⌘C。")
            case .some(true):
                firstStep = ""
            }
            let instructions = firstStep + L.s(
                "В настройках нажми «+», затем ⇧⌘G. Вставь путь (⌘V) и нажми Return. Выбери «Открыть» и разреши доступ.",
                "In Settings, click + and press ⇧⌘G. Paste the path (⌘V) and press Return. Choose Open and allow access.",
                "在系统设置中点按“+”，然后按 ⇧⌘G。粘贴路径（⌘V）并按回车键。选择“打开”并允许访问。")
            if phase == .addingFromSetup {
                return L.s("Нет кнопки «+»? Нажми «Запросить доступ».",
                           "No + button? Choose Request Access.",
                           "没有“+”按钮？请点按“请求权限”。") + "\n\n" + instructions
            }
            return instructions + "\n\n" + L.s(
                "Если «+» нет, подтверди запрос WindowLayout в macOS.",
                "If there’s no + button, approve the WindowLayout request in macOS.",
                "如果没有“+”按钮，请在 macOS 中批准 WindowLayout 的请求。")
        case .failed:
            return L.s("Не удалось подтвердить сброс. Проверь доступ в настройках. Если переключатель уже включён, обнови запись вручную.",
                       "The reset couldn’t be confirmed. Check Settings. If the switch is already on, replace the entry manually.",
                       "无法确认重置是否成功。请检查系统设置。如果开关已开启，请手动替换权限条目。")
        case .unavailable:
            return L.s("Сброс недоступен. Закрой другие копии WindowLayout и запусти установленную версию из «Программ».",
                       "Reset unavailable. Quit other copies of WindowLayout and open the installed copy from Applications.",
                       "无法重置。请退出其他 WindowLayout 副本，并从“应用程序”打开已安装的版本。")
        case .busy:
            return L.s("Идёт обновление. Повтори попытку после его завершения.",
                       "An update is in progress. Try again when it finishes.", "更新正在进行中，请在完成后重试。")
        }
    }

    private func updateDetails() {
        let granted = trusted == true
        let confirming = phase == .confirming
        let resetting = phase == .resetting
        let normal = phase == .ready || phase == .busy
        let canOffer = UpdateInstaller.isStandardWindowLayoutLocation(bundleURL)
        let adding = isAdding
        let fallback = phase == .failed || phase == .unavailable
        let basic = !granted && normal && !isExpanded && !needsInstall
        let choosing = !granted && (normal || phase == .unavailable) && isExpanded && canOffer && !showManual
        let manual = !granted && !needsInstall && ((isExpanded && normal && !canOffer)
            || (showManual && (normal || fallback)))
        icon.image = NSImage(systemSymbolName: granted ? "checkmark.shield.fill" : "lock.shield.fill",
                            accessibilityDescription: nil)
        icon.contentTintColor = granted ? .systemGreen : .systemOrange
        if granted {
            title.stringValue = L.s("Универсальный доступ разрешён", "Accessibility access granted", "已授予辅助功能权限")
        } else if confirming {
            title.stringValue = L.s("Сбросить доступ WindowLayout?", "Reset WindowLayout access?", "重置 WindowLayout 权限？")
        } else if resetting {
            title.stringValue = L.s("Восстанавливаем доступ", "Restoring access", "正在恢复权限")
        } else if manual {
            title.stringValue = L.s("Настройка вручную", "Manual setup", "手动设置")
        } else if phase == .waiting {
            title.stringValue = L.s("Ждём разрешения", "Waiting for access", "等待授权")
        } else if adding {
            switch copiedPath {
            case .some(true): title.stringValue = L.s("Путь скопирован", "Path copied", "路径已拷贝")
            case .some(false): title.stringValue = L.s("Скопируй путь ниже вручную", "Copy the path below manually", "请手动拷贝下方路径")
            case nil: title.stringValue = L.s("Если WindowLayout нет в списке", "If WindowLayout isn’t listed", "如果列表中没有 WindowLayout")
            }
        } else if choosing {
            title.stringValue = L.s("Переключатель уже включён?", "Already switched on?", "开关已经打开？")
        } else {
            title.stringValue = L.s("Нужен Универсальный доступ", "Accessibility access needed", "需要辅助功能权限")
        }

        let canAddFromSetup = basic && phase == .ready && openedSettings && canOffer
        let showIntro = needsInstall || (basic && (!openedSettings || canAddFromSetup))
        intro.isHidden = granted || !showIntro
        explanation.stringValue = explanationText
        explanation.isHidden = granted || showIntro || (manual && phase != .failed)
        missingButton.isHidden = !canAddFromSetup
        promptButton.isHidden = granted || phase != .addingFromSetup
        location.isHidden = granted || !(needsInstall || manual || adding || confirming || (basic && (openedSettings || !canOffer)))
        illustration.isHidden = granted ? !standalone : !manual
        details.isHidden = !manual
        let back = L.s("Назад", "Back", "返回")
        disclosure.isHidden = !basic && !choosing && !(manual && normal && !canOffer)
        disclosure.title = basic ? L.s("Уже включено?", "Already enabled?", "已开启？") : back
        disclosure.image = basic ? nil : NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)
        disclosure.setAccessibilityExpanded(isExpanded)
        recoverButton.title = phase == .unavailable
            ? L.s("Проверить снова", "Check Again", "重新检查")
            : L.s("Восстановить доступ…", "Restore Access…", "恢复权限…")
        recoverButton.isHidden = !choosing
        manualButton.isHidden = !choosing && !fallback && !adding && phase != .waiting && !(manual && canOffer)
        if phase == .waiting {
            manualButton.title = missingButton.title
        } else {
            manualButton.title = (manual || adding) ? back : L.s("Вручную", "Manual Steps", "手动操作")
        }
        manualButton.setAccessibilityExpanded(showManual || adding)
        for button in [disclosure, doneButton, missingButton, promptButton, settingsButton, copyAndOpenButton, finderButton, recoverButton, manualButton] + steps {
            button.isEnabled = !busy && !resetting && !confirming
        }
        recoverButton.isEnabled = !busy && !resetting && !confirming && !checkingUpdates
        moreButton?.isEnabled = !busy && !resetting && !confirming && !checkingUpdates
        stack.window?.standardWindowButton(.closeButton)?.isEnabled = !busy && !resetting
        cancelButton.isHidden = !confirming
        confirmButton.isHidden = !confirming
        cancelButton.isEnabled = confirming && !busy
        confirmButton.isEnabled = confirming && !busy
        settingsButton.isHidden = granted || needsInstall || confirming || resetting || choosing || adding
        copyAndOpenButton.isHidden = !adding || granted
        finderButton.title = adding ? L.s("В Finder", "Finder", "访达") : L.s("Показать в Finder", "Show in Finder", "在访达中显示")
        finderButton.setAccessibilityLabel(L.s("Показать в Finder", "Show in Finder", "在访达中显示"))
        finderButton.isHidden = location.isHidden || confirming
        doneButton.isHidden = confirming || resetting || choosing || manual || adding || (basic && !finderButton.isHidden)
        doneButton.title = granted ? L.s("Готово", "Done", "完成") : L.s("Позже", "Later", "稍后")
        doneButton.keyEquivalent = doneButton.isHidden ? "" : (granted ? "\r" : "\u{1b}")
        settingsButton.keyEquivalent = settingsButton.isHidden ? "" : "\r"
        cancelButton.keyEquivalent = confirming ? "\u{1b}" : ""
        disclosure.keyEquivalent = (choosing || (manual && normal && !canOffer)) ? "\u{1b}" : ""
        manualButton.keyEquivalent = ((manual || adding) && !manualButton.isHidden) ? "\u{1b}" : ""
        for (index, button) in steps.enumerated() {
            let selected = index == selectedStep
            let symbol = "\(index + 1).circle" + (selected ? ".fill" : "")
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
            button.contentTintColor = selected ? .controlAccentColor : .labelColor
            button.setAccessibilitySelected(selected)
        }
        illustration.display(step: trusted == true ? 3 : selectedStep, animated: stack.window?.isVisible == true)
        guard let window = stack.window else { return }
        let fit = stack.fittingSize
        let size = NSSize(width: fit.width + 48, height: ceil(fit.height) + 40)
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        if let visible = window.screen?.visibleFrame, window.isVisible {
            frame.origin.y = max(visible.minY, frame.minY)
        }
        window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true)
    }

    @objc private func requestAccess() {
        refreshAccess()
        guard trusted == false, settingsButton.isEnabled, !settingsButton.isHidden else { return }
        if phase == .waiting {
            phase = .adding
            updateDetails()
        } else if !openedSettings {
            openedSettings = true
            updateDetails()
        }
        openSettings()
    }

    static func writePath(_ path: String, to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(path, forType: .string)
    }

    @objc private func copyAndOpen() {
        refreshAccess()
        guard isAdding, trusted == false, copyAndOpenButton.isEnabled,
              !copyAndOpenButton.isHidden else { return }
        copiedPath = copyPath(bundleURL.path)
        updateDetails()
        if copiedPath == true { openSettings() }
    }

    @objc private func showCopy() {
        refreshAccess()
        if trusted == false, finderButton.isEnabled, !finderButton.isHidden { reveal(bundleURL) }
    }

    @objc private func dismiss() { stack.window?.performClose(nil) }
}

@MainActor
final class AccessGuideWindowController: NSWindowController, NSWindowDelegate {
    let guide: AccessGuide

    init(isAccessibilityTrusted: @escaping () -> Bool = AXIsProcessTrusted,
         bundleURL: URL = Bundle.main.bundleURL, expanded: Bool = false,
         openSettings: (() -> Void)? = nil, reveal: ((URL) -> Void)? = nil,
         recovery: AccessRecovery? = nil, copyPath: ((String) -> Bool)? = nil) {
        guide = AccessGuide(isAccessibilityTrusted: isAccessibilityTrusted, bundleURL: bundleURL,
                            expanded: expanded, openSettings: openSettings, reveal: reveal, recovery: recovery,
                            copyPath: copyPath)
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 532, height: 210),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "WindowLayout"
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        panel.delegate = self
        guide.install(in: panel)
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        refreshAccess()
        if window?.isVisible == false { window?.center() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        guide.highlightStep()
    }

    func refreshAccess() { guide.refreshAccess() }
    func windowDidBecomeKey(_ notification: Notification) { refreshAccess() }
}
