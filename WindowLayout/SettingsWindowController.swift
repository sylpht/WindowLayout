import AppKit

/// A passive snapshot keeps drawing controls separate from writes to preferences,
/// login items and iCloud. Re-read the state when returning from System Settings.
struct SettingsSnapshot {
    var trusted: Bool
    var launchAtLogin: Bool
    var needsLoginApproval: Bool
    var hideTitles: Bool
    var excludedCount: Int
    var syncEnabled: Bool
    var syncAvailable: Bool
    var syncDetail: String
    var syncError: String?
    var language: L.Lang
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    enum Action {
        case launchAtLogin(Bool), hideTitles(Bool), sync(Bool), language(L.Lang)
        case revealFolder, diagnostics, reviewLogin, openProfile(URL)
    }

    private let read: () -> SettingsSnapshot
    private let send: (Action) -> Void
    private let exclusions: () -> NSMenu
    private var language: L.Lang?
    private let access = NSButton()
    private let login = NSSwitch()
    private let approval = NSButton()
    private let privacy = NSSwitch()
    private let exclude = NSButton()
    private let sync = NSSwitch()
    private let folder = NSButton()
    private let syncInfo = NSTextField(labelWithString: "")
    private let picker = NSPopUpButton()

    init(read: @escaping () -> SettingsSnapshot, send: @escaping (Action) -> Void,
         exclusions: @escaping () -> NSMenu) {
        self.read = read
        self.send = send
        self.exclusions = exclusions
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 536, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.delegate = self
        refresh()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }
    override func cancelOperation(_ sender: Any?) { close() }

    func refresh() {
        let state = read()
        if language != state.language {
            language = state.language
            buildContent()
        }
        picker.selectItem(at: L.Lang.allCases.firstIndex(of: state.language) ?? 0)
        login.state = state.launchAtLogin ? .on : .off
        approval.isHidden = !state.needsLoginApproval
        privacy.state = state.hideTitles ? .on : .off
        exclude.title = state.excludedCount == 0
            ? L.s("Выбрать…", "Choose…", "选择…")
            : L.s("Выбрано \(state.excludedCount)…", "\(state.excludedCount) selected…", "已选择 \(state.excludedCount) 项…")
        sync.state = state.syncEnabled ? .on : .off
        // An offline user must still be able to turn an existing sync off.
        sync.isEnabled = state.syncAvailable || state.syncEnabled
        folder.isHidden = !(state.syncAvailable && state.syncEnabled)
        syncInfo.stringValue = state.syncDetail
        syncInfo.toolTip = state.syncError ?? state.syncDetail
        syncInfo.textColor = state.syncError == nil ? .secondaryLabelColor : .systemOrange
        access.title = state.trusted
            ? L.s("Доступ разрешён", "Access granted", "已授权")
            : L.s("Проверить доступ…", "Check access…", "检查权限…")
        access.image = NSImage(systemSymbolName: state.trusted ? "checkmark.shield.fill" : "exclamationmark.triangle.fill",
                               accessibilityDescription: nil)
        access.contentTintColor = state.trusted ? .systemGreen : .systemOrange
        access.setAccessibilityLabel(access.title + ", " + L.s("Диагностика", "Diagnostics", "诊断"))
    }

    private func buildContent() {
        guard let window else { return }
        window.title = L.s("Настройки", "Settings", "设置")
        let root = NSView()
        // Reuse controls across a live language change. Keep only one set of targets.
        for view in [access, login, approval, privacy, exclude, sync, folder, syncInfo, picker] as [NSView] {
            view.removeFromSuperview()
        }
        window.contentView = root
        func label(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
                   _ color: NSColor = .labelColor) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = color
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return field
        }
        func stack(_ views: [NSView], vertical: Bool = false, gap: CGFloat = 10) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = vertical ? .vertical : .horizontal
            stack.alignment = vertical ? .leading : .centerY
            stack.spacing = gap
            return stack
        }
        func configure(_ control: NSControl, _ selector: Selector, _ name: String) {
            control.target = self
            control.action = selector
            control.setAccessibilityLabel(name)
            control.setContentCompressionResistancePriority(.required, for: .horizontal)
            if let button = control as? NSButton { button.bezelStyle = .rounded }
        }
        func row(_ symbol: String, _ title: String, _ controls: [NSView], detail: NSTextField? = nil) -> NSStackView {
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
            icon.contentTintColor = .controlAccentColor
            icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
            let titleLabel = label(title, 13, .medium)
            let text = stack([titleLabel] + (detail.map { [$0] } ?? []), vertical: true, gap: 2)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let result = stack([icon, text, NSView()] + controls, gap: 9)
            result.heightAnchor.constraint(equalToConstant: detail == nil ? 42 : 55).isActive = true
            return result
        }
        func section(_ title: String, _ rows: [NSView]) -> NSStackView {
            let group = NSBox()
            group.boxType = .custom
            group.titlePosition = .noTitle
            group.cornerRadius = 12
            group.borderWidth = 1
            group.borderColor = .separatorColor
            group.fillColor = .controlBackgroundColor
            group.contentViewMargins = .zero
            let container = NSView()
            group.contentView = container
            var items: [NSView] = []
            for row in rows {
                if !items.isEmpty {
                    let divider = NSBox()
                    divider.boxType = .separator
                    items.append(divider)
                }
                items.append(row)
            }
            let list = stack(items, vertical: true, gap: 0)
            list.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(list)
            NSLayoutConstraint.activate([
                list.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 13),
                list.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -13),
                list.topAnchor.constraint(equalTo: container.topAnchor, constant: 2),
                list.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2)
            ])
            for item in items { item.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }
            let section = stack([label(title, 13, .semibold), group], vertical: true, gap: 7)
            group.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
            return section
        }

        let icon = NSImageView()
        icon.image = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 46).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 46).isActive = true
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        let info = stack([label("WindowLayout", 18, .semibold),
                          label("\(version) · \(L.s("сборка", "build", "构建")) \(build)", 12, .regular, .secondaryLabelColor)],
                         vertical: true, gap: 1)
        configure(access, #selector(checkAccess), L.s("Диагностика доступа", "Accessibility diagnostics", "权限诊断"))
        access.imagePosition = .imageLeading
        access.toolTip = L.s("Диагностика…", "Diagnostics…", "诊断…")
        let header = stack([icon, info, NSView(), access])

        let launchTitle = L.s("Запускать при входе", "Launch at login", "登录时启动")
        configure(login, #selector(loginChanged), launchTitle)
        approval.title = L.s("Подтвердить в macOS…", "Review in macOS…", "前往系统设置…")
        configure(approval, #selector(reviewLogin), approval.title)
        let langTitle = L.s("Язык", "Language", "语言")
        configure(picker, #selector(languageChanged), langTitle)
        picker.removeAllItems()
        picker.addItems(withTitles: L.Lang.allCases.map(\.displayName))
        let general = section(L.s("Основные", "General", "通用"), [
            row("globe", langTitle, [picker]),
            row("power", launchTitle, [approval, login])
        ])

        let excludedTitle = L.s("Исключённые приложения", "Excluded apps", "排除的应用")
        configure(exclude, #selector(chooseApps), excludedTitle)
        let privacyTitle = L.s("Не сохранять заголовки окон", "Omit window titles", "不保存窗口标题")
        configure(privacy, #selector(privacyChanged), privacyTitle)
        let privacyInfo = label(L.s("Без заголовков окна различаются по порядку.",
                                    "Without titles, windows are matched by order.", "不保存标题时，窗口将按顺序匹配。"),
                                11, .regular, .secondaryLabelColor)
        let syncTitle = L.s("Синхронизация iCloud", "iCloud sync", "iCloud 同步")
        configure(sync, #selector(syncChanged), syncTitle)
        syncInfo.font = .systemFont(ofSize: 11)
        syncInfo.lineBreakMode = .byTruncatingTail
        syncInfo.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let revealTitle = L.s("Показать в Finder", "Reveal in Finder", "在 Finder 中显示")
        configure(folder, #selector(revealFolder), revealTitle)
        folder.image = NSImage(systemSymbolName: "folder", accessibilityDescription: revealTitle)
        folder.toolTip = revealTitle
        folder.isBordered = false
        let layouts = section(L.s("Расположения", "Layouts", "布局"), [
            row("icloud", syncTitle, [folder, sync], detail: syncInfo),
            row("eye.slash", privacyTitle, [privacy], detail: privacyInfo),
            row("hand.raised", excludedTitle, [exclude])
        ])
        let keys = stack([label(L.s("Сохранить", "Save", "保存"), 12, .regular, .secondaryLabelColor),
                          label("⌘⇧⌥S", 13, .medium), NSView(),
                          label(L.s("Восстановить последнее", "Restore latest", "还原最近布局"), 12, .regular, .secondaryLabelColor),
                          label("⌘⇧⌥R", 13, .medium)], gap: 6)
        let shortcuts = section(L.s("Сочетания клавиш", "Keyboard shortcuts", "键盘快捷键"), [keys])
        keys.heightAnchor.constraint(equalToConstant: 38).isActive = true
        let components = [header, general, layouts, shortcuts]
        let body = stack(components, vertical: true, gap: 14)
        body.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(body)

        let author = ProfileLink()
        let profileLabel = L.s("Профиль sylpht на GitHub", "sylpht’s GitHub profile", "sylpht 的 GitHub 个人主页")
        configure(author, #selector(openProfile), profileLabel)
        author.isBordered = false
        author.toolTip = profileLabel
        author.setAccessibilityRole(.link)
        author.attributedTitle = NSAttributedString(string: "sylpht", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ])
        let credit = stack([label("Designed by", 11, .regular, .secondaryLabelColor), author], gap: 1)
        credit.alignment = .firstBaseline
        credit.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(credit)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            body.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            body.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            credit.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            credit.topAnchor.constraint(equalTo: body.bottomAnchor, constant: 10)
        ])
        for component in components { component.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }
    }

    @objc private func checkAccess() { send(.diagnostics) }
    @objc private func openProfile() {
        if let url = URL(string: "https://github.com/sylpht") { send(.openProfile(url)) }
    }
    @objc private func reviewLogin() { send(.reviewLogin) }
    @objc private func loginChanged() { send(.launchAtLogin(login.state == .on)) }
    @objc private func privacyChanged() { send(.hideTitles(privacy.state == .on)) }
    @objc private func syncChanged() { send(.sync(sync.state == .on)) }
    @objc private func revealFolder() { send(.revealFolder) }
    @objc private func languageChanged() {
        guard L.Lang.allCases.indices.contains(picker.indexOfSelectedItem) else { return }
        send(.language(L.Lang.allCases[picker.indexOfSelectedItem]))
    }

    @objc private func chooseApps() {
        exclusions().popUp(positioning: nil, at: NSPoint(x: 0, y: exclude.bounds.minY - 4), in: exclude)
    }
}

private final class ProfileLink: NSButton {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
