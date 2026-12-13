import AppKit

final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private var permissionTimer: Timer?
    private var isAccessibilityTrusted: () -> Bool = AXIsProcessTrusted
    private var onRequestSave: () -> Void = {}
    private var displayedTrust: Bool?
    private let statusIcon = NSImageView()
    private let statusTitle = NSTextField(labelWithString: "")
    private let statusHint = NSTextField(wrappingLabelWithString: "")
    private let grant = NSButton()
    private let save = NSButton()
    private let dismiss = NSButton()
    private let demo = LayoutDemoView()
    private let help = NSPopover()

    convenience init(isAccessibilityTrusted: @escaping () -> Bool = AXIsProcessTrusted,
                     onRequestSave: (() -> Void)? = nil) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 576, height: 454),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L.s("Приветствие", "Welcome", "欢迎")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        self.init(window: window)
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.onRequestSave = onRequestSave ?? {
            (NSApp.delegate as? AppDelegate)?.statusBarController?.requestSaveLayoutFromWelcome()
        }
        window.delegate = self
        setupContent()
        refreshPermissionState()
        // A user may grant or revoke access without pressing our button.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refreshPermissionState()
        }
    }

    deinit { permissionTimer?.invalidate() }

    func windowWillClose(_ notification: Notification) {
        permissionTimer?.invalidate()
        permissionTimer = nil
        help.close()
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshPermissionState() }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        refreshPermissionState()
        demo.showExample()
    }

    private func setupContent() {
        guard let content = window?.contentView else { return }
        let icon = NSImageView()
        icon.image = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) } ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let brand = NSTextField(labelWithString: "WindowLayout")
        brand.font = .systemFont(ofSize: 16, weight: .semibold)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        let metadata = NSTextField(labelWithString: "v\(version) · " + L.s("сборка \(build)", "build \(build)", "构建 \(build)"))
        metadata.font = .systemFont(ofSize: 11)
        metadata.textColor = .secondaryLabelColor

        let language = NSPopUpButton()
        language.addItems(withTitles: L.Lang.allCases.map(\.displayName))
        language.selectItem(at: L.Lang.allCases.firstIndex(of: L.userPreference) ?? 0)
        language.setAccessibilityLabel(L.s("Язык", "Language", "语言"))
        language.target = self
        language.action = #selector(changeLanguage(_:))
        let tips = NSButton(title: "", target: self, action: #selector(showHelp(_:)))
        tips.bezelStyle = .helpButton
        tips.setAccessibilityLabel(L.s("Помощь", "Help", "帮助"))

        let title = NSTextField(labelWithString: L.s(
            "Окна на своих местах", "Your windows, back in place", "让窗口回到原位"))
        title.font = .systemFont(ofSize: 22, weight: .bold)
        let intro = NSTextField(wrappingLabelWithString: L.s(
            "Расставь окна и сохрани их расположение. Чтобы вернуть окна на место, выбери сохранённый вариант в меню WindowLayout.",
            "Arrange your open windows and save the layout. To put them back in place, choose the saved layout from the WindowLayout menu.",
            "排列已打开的窗口并保存布局。下次从 WindowLayout 菜单选择该布局，即可让窗口回到原位。"))
        intro.alignment = .center
        intro.textColor = .secondaryLabelColor
        intro.font = .systemFont(ofSize: 13)

        statusTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        statusHint.font = .systemFont(ofSize: 12)
        statusHint.textColor = .secondaryLabelColor
        let status = NSStackView(views: [statusTitle, statusHint])
        status.orientation = .vertical
        status.alignment = .leading
        status.spacing = 3
        let divider = NSBox()
        divider.boxType = .separator

        grant.title = L.s("Настроить доступ…", "Set Up Access…", "设置权限…")
        grant.action = #selector(grantPermission)
        save.title = L.s("Сохранить расположение…", "Save a Layout…", "保存布局…")
        save.action = #selector(requestSave)
        dismiss.action = #selector(cancelOperation(_:))
        dismiss.keyEquivalent = "\u{1b}"
        for button in [grant, save, dismiss] {
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.target = self
        }
        let actions = NSStackView(views: [dismiss, grant, save])
        actions.spacing = 10
        actions.detachesHiddenViews = true
        for view in [icon, brand, metadata, language, tips, demo, title, intro, divider, statusIcon, status, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            icon.topAnchor.constraint(equalTo: content.topAnchor, constant: 2),
            icon.widthAnchor.constraint(equalToConstant: 44),
            icon.heightAnchor.constraint(equalToConstant: 44),
            brand.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            brand.topAnchor.constraint(equalTo: icon.topAnchor, constant: 3),
            metadata.leadingAnchor.constraint(equalTo: brand.leadingAnchor),
            metadata.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 2),
            tips.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -26),
            tips.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            language.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            language.trailingAnchor.constraint(equalTo: tips.leadingAnchor, constant: -10),
            demo.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 26),
            demo.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -26),
            demo.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 14),
            demo.heightAnchor.constraint(equalToConstant: 166),
            title.topAnchor.constraint(equalTo: demo.bottomAnchor, constant: 16),
            title.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            intro.leadingAnchor.constraint(equalTo: demo.leadingAnchor, constant: 12),
            intro.trailingAnchor.constraint(equalTo: demo.trailingAnchor, constant: -12),
            intro.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            divider.topAnchor.constraint(equalTo: demo.bottomAnchor, constant: 95),
            divider.leadingAnchor.constraint(equalTo: demo.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: demo.trailingAnchor),
            statusIcon.leadingAnchor.constraint(equalTo: demo.leadingAnchor),
            statusIcon.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            statusIcon.widthAnchor.constraint(equalToConstant: 24),
            statusIcon.heightAnchor.constraint(equalToConstant: 24),
            status.leadingAnchor.constraint(equalTo: statusIcon.trailingAnchor, constant: 12),
            status.trailingAnchor.constraint(equalTo: demo.trailingAnchor),
            status.centerYAnchor.constraint(equalTo: divider.centerYAnchor, constant: 35),
            statusHint.widthAnchor.constraint(equalTo: status.widthAnchor),
            actions.trailingAnchor.constraint(equalTo: demo.trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20)
        ])
    }

    private func refreshPermissionState() {
        let trusted = isAccessibilityTrusted()
        guard displayedTrust != trusted else { return }
        displayedTrust = trusted
        statusTitle.stringValue = trusted
            ? L.s("Универсальный доступ разрешён", "Accessibility is enabled", "已获得辅助功能权限")
            : L.s("Нужен Универсальный доступ", "Accessibility access needed", "需要辅助功能权限")
        statusHint.stringValue = trusted
            ? L.s("Сохранить расположение можно и позже через значок в строке меню.",
                  "You can also save a layout later from the menu bar icon.",
                  "也可以稍后从菜单栏图标保存布局。")
            : L.s("Чтобы двигать окна, включи WindowLayout в настройках macOS и вернись сюда.",
                  "To move windows, enable WindowLayout in macOS Settings and return here.",
                  "请在 macOS 设置中启用 WindowLayout 后返回此处，以便移动窗口。")
        statusIcon.image = NSImage(systemSymbolName: trusted ? "checkmark.shield.fill" : "lock.shield.fill",
                                   accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .medium))
        statusIcon.contentTintColor = trusted ? .systemGreen : .systemOrange
        dismiss.title = trusted ? L.s("Закрыть", "Close", "关闭") : L.s("Позже", "Later", "稍后")
        grant.isHidden = trusted
        save.isHidden = !trusted
        (trusted ? grant : save).keyEquivalent = ""
        (trusted ? save : grant).keyEquivalent = "\r"
    }

    @objc private func grantPermission() {
        refreshPermissionState()
        guard displayedTrust == false else { return }
        (NSApp.delegate as? AppDelegate)?.showAccessGuide()
    }

    @objc private func requestSave() {
        refreshPermissionState()
        guard displayedTrust == true else { return }
        window?.close()
        onRequestSave()
    }

    @objc override func cancelOperation(_ sender: Any?) { window?.close() }

    @objc private func changeLanguage(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard L.Lang.allCases.indices.contains(idx) else { return }
        L.userPreference = L.Lang.allCases[idx]
        let delegate = NSApp.delegate as? AppDelegate
        delegate?.statusBarController?.refreshMenu()
        delegate?.refreshAccessWindows()
        window?.close()
        DispatchQueue.main.async { delegate?.showOnboarding() }
    }

    @objc private func showHelp(_ sender: NSButton) {
        if help.isShown { help.close(); return }
        let note = NSTextField(wrappingLabelWithString: L.s(
            "⌘⇧⌥S сохраняет окна, ⌘⇧⌥R возвращает их.\n\nДля выбора отдельных окон открой предпросмотр в меню WindowLayout.\n\nStage Manager приостанавливает автовосстановление.",
            "⌘⇧⌥S saves your layout. ⌘⇧⌥R restores it.\n\nTo select individual windows, open the preview in the WindowLayout menu.\n\nStage Manager pauses automatic restore.",
            "按 ⌘⇧⌥S 保存布局，按 ⌘⇧⌥R 还原。\n\n在 WindowLayout 菜单中打开预览，即可选择单个窗口。\n\n台前调度会暂停自动还原。"))
        let controller = NSViewController()
        controller.view = NSView()
        controller.view.addSubview(note)
        note.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            note.widthAnchor.constraint(equalToConstant: 274),
            note.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 16),
            note.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -16),
            note.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 16),
            note.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor, constant: -16)
        ])
        controller.preferredContentSize = controller.view.fittingSize
        help.contentViewController = controller
        help.behavior = .transient
        help.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }
}

/// Local illustration only. No real windows, screen contents or AX objects are involved.
private final class LayoutDemoView: NSView {
    private let tiles = [Tile(symbol: "safari.fill", color: .systemBlue),
                         Tile(symbol: "note.text", color: .systemOrange),
                         Tile(symbol: "envelope.fill", color: .systemIndigo)]
    private let replay = NSButton()
    private var arranged = true

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for tile in tiles { addSubview(tile) }
        setAccessibilityLabel(L.s("Пример восстановления трёх окон", "Example of restoring three windows", "还原三个窗口的示例"))
        replay.bezelStyle = .rounded
        replay.controlSize = .small
        replay.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        replay.imagePosition = .imageLeading
        replay.target = self
        replay.action = #selector(replayExample)
        replay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(replay)
        NSLayoutConstraint.activate([
            replay.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            replay.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            replay.widthAnchor.constraint(lessThanOrEqualToConstant: 112),
            replay.heightAnchor.constraint(equalToConstant: 26)
        ])
        updateReplayLabel()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var desktop: CGRect {
        CGRect(x: bounds.midX - 122, y: bounds.midY - 68, width: 244, height: 136)
    }

    private func positions(arranged: Bool) -> [CGRect] {
        let frames = arranged
            ? [CGRect(x: 8, y: 8, width: 138, height: 110),
               CGRect(x: 152, y: 66, width: 84, height: 52),
               CGRect(x: 152, y: 8, width: 84, height: 52)]
            : [CGRect(x: 28, y: 20, width: 138, height: 98),
               CGRect(x: 105, y: 50, width: 84, height: 52),
               CGRect(x: 80, y: 10, width: 84, height: 52)]
        return frames.map { $0.offsetBy(dx: desktop.minX, dy: desktop.minY) }
    }

    override func layout() {
        super.layout()
        for (tile, frame) in zip(tiles, positions(arranged: arranged)) { tile.frame = frame }
    }

    private func updateReplayLabel() {
        let label = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? (arranged ? L.s("До", "Show before", "显示还原前") : L.s("После", "Show after", "显示还原后"))
            : L.s("Повторить пример", "Replay example", "重播示例")
        replay.title = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? label : L.s("Повторить", "Replay", "重播")
        replay.toolTip = label
        replay.setAccessibilityLabel(label)
    }

    @objc private func replayExample() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            arranged.toggle()
            needsLayout = true
            updateReplayLabel()
        } else {
            showExample()
        }
    }

    func showExample() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        layoutSubtreeIfNeeded()
        arranged = true
        for (tile, frame) in zip(tiles, positions(arranged: false)) { tile.frame = frame }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.95
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.58, 0, 0.24, 1)
            for (tile, frame) in zip(tiles, positions(arranged: true)) { tile.animator().frame = frame }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let backdrop = NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14)
        NSGradient(starting: NSColor.systemBlue.withAlphaComponent(0.13),
                   ending: NSColor.systemIndigo.withAlphaComponent(0.07))?.draw(in: backdrop, angle: -32)
        let screen = NSBezierPath(roundedRect: desktop, xRadius: 9, yRadius: 9)
        NSColor.systemBlue.withAlphaComponent(0.20).setFill()
        screen.fill()
        NSColor.labelColor.withAlphaComponent(0.5).setStroke()
        screen.lineWidth = 2
        screen.stroke()
        NSColor.secondaryLabelColor.setFill()
        NSBezierPath(roundedRect: CGRect(x: desktop.midX - 133, y: desktop.minY - 4, width: 266, height: 4),
                     xRadius: 2, yRadius: 2).fill()
    }

    private final class Tile: NSView {
        let icon = NSImageView()

        init(symbol: String, color: NSColor) {
            super.init(frame: .zero)
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 20, weight: .medium))
            icon.contentTintColor = color
            addSubview(icon)
            wantsLayer = true
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = 0.14
            layer?.shadowRadius = 3
            layer?.shadowOffset = CGSize(width: 0, height: -1)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layout() {
            super.layout()
            icon.frame = NSRect(x: bounds.midX - 14, y: bounds.midY - 18, width: 28, height: 28)
        }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.controlBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
            for (i, color) in [NSColor.systemRed, .systemOrange, .systemGreen].enumerated() {
                color.setFill()
                NSBezierPath(ovalIn: CGRect(x: 6 + i * 6, y: Int(bounds.height) - 9, width: 4, height: 4)).fill()
            }
        }
    }
}
