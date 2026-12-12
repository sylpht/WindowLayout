import AppKit
import ApplicationServices

@MainActor
final class UpdateProgressWindow {
    enum Step: Int {
        case downloading, verifying, replacing, launching, handingOff

        var title: String {
            switch self {
            case .downloading: L.s("Скачиваю обновление…", "Downloading the update…", "正在下载更新…")
            case .verifying: L.s("Проверяю подпись…", "Verifying the signature…", "正在验证签名…")
            case .replacing: L.s("Заменяю приложение…", "Replacing the application…", "正在替换应用…")
            case .launching: L.s("Проверяю запуск…", "Checking the new launch…", "正在检查启动…")
            case .handingOff: L.s("Передаю установку…", "Handing off the installation…", "正在交接安装…")
            }
        }
    }

    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 370, height: 80),
                                styleMask: [.titled], backing: .buffered, defer: false)
    private let label = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private var lastStep: Step?
    private var finished = false

    init() {
        panel.title = L.s("Обновление WindowLayout", "WindowLayout Update", "WindowLayout 更新")
        panel.isReleasedWhenClosed = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        label.font = .systemFont(ofSize: 14, weight: .medium)
        let row = NSStackView(views: [spinner, label])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        if let content = panel.contentView {
            row.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
                row.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
                row.centerYAnchor.constraint(equalTo: content.centerYAnchor)
            ])
        }
    }

    func show(_ step: Step) {
        guard !finished, step.rawValue >= (lastStep?.rawValue ?? 0) else { return }
        lastStep = step
        label.stringValue = step.title
        guard !panel.isVisible else { return }
        panel.center()
        spinner.startAnimation(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func showReplacementStage(_ stage: UpdateInstaller.ReplacementStage) {
        switch stage {
        case .verifying: show(.verifying)
        case .replacing: show(.replacing)
        case .launching: show(.launching)
        }
    }

    func close() {
        finished = true
        spinner.stopAnimation(nil)
        panel.orderOut(nil)
    }
}

@MainActor
final class UpdateCompletionWindow: NSWindowController, NSWindowDelegate {
    let recovery: UpdateInstaller.Recovery
    private let onRollback: (UpdateInstaller.Recovery) -> Void
    private let onTrash: (UpdateInstaller.Recovery) -> Void
    private let isAccessibilityTrusted: () -> Bool
    private let status = NSTextField(labelWithString: "")
    private let backupStatus = NSTextField(labelWithString: "")
    private let accessIcon = NSImageView()
    private lazy var settingsButton = NSButton(
        title: L.s("Открыть настройки", "Open Settings", "打开设置"),
        target: self, action: #selector(openSettings)
    )
    private lazy var moreButton = NSButton(
        title: L.s("Ещё…", "More…", "更多…"), target: self, action: #selector(showMore(_:))
    )
    private lazy var doneButton = NSButton(
        title: L.s("Готово", "Done", "完成"), target: self, action: #selector(closeWindow)
    )

    init(recovery: UpdateInstaller.Recovery, onRollback: @escaping (UpdateInstaller.Recovery) -> Void,
         onTrash: @escaping (UpdateInstaller.Recovery) -> Void,
         isAccessibilityTrusted: @escaping () -> Bool = AXIsProcessTrusted) {
        self.recovery = recovery
        self.onRollback = onRollback
        self.onTrash = onTrash
        self.isAccessibilityTrusted = isAccessibilityTrusted
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 246),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "WindowLayout"
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        panel.delegate = self

        let heading = NSTextField(labelWithString: L.s("Обновление завершено", "Update Complete", "更新完成"))
        heading.font = .systemFont(ofSize: 20, weight: .semibold)
        let version = NSTextField(labelWithString: "\(recovery.previousVersion) → \(recovery.installedVersion)")
        version.textColor = .secondaryLabelColor
        backupStatus.stringValue = L.s("Предыдущая сборка сохранена для отката.",
                                       "The previous build is available for rollback.", "旧版本已保留，可用于回退。")
        backupStatus.textColor = .secondaryLabelColor
        accessIcon.setAccessibilityElement(false)
        accessIcon.imageScaling = .scaleProportionallyDown
        let permission = NSStackView(views: [accessIcon, status])
        permission.orientation = .horizontal
        permission.alignment = .centerY
        permission.spacing = 8

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [moreButton, spacer, settingsButton, doneButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8
        doneButton.keyEquivalent = "\r"
        doneButton.bezelStyle = .rounded
        settingsButton.bezelStyle = .rounded
        moreButton.bezelStyle = .rounded
        moreButton.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        moreButton.imagePosition = .imageLeading

        let separator = NSBox()
        separator.boxType = .separator
        let stack = NSStackView(views: [heading, version, separator, permission, backupStatus, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        guard let content = panel.contentView else { return }
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
            accessIcon.widthAnchor.constraint(equalToConstant: 18),
            accessIcon.heightAnchor.constraint(equalToConstant: 18)
        ])
        refreshAccess()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        refreshAccess()
        if window?.isVisible == false { window?.center() }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshAccess() }

    func refreshAccess() {
        let trusted = isAccessibilityTrusted()
        status.stringValue = trusted
            ? L.s("Универсальный доступ разрешён", "Accessibility access granted", "已授予辅助功能权限")
            : L.s("Нужен Универсальный доступ", "Accessibility access needed", "需要辅助功能权限")
        accessIcon.image = NSImage(systemSymbolName: trusted ? "checkmark.shield.fill" : "exclamationmark.shield",
                                   accessibilityDescription: nil)
        accessIcon.contentTintColor = trusted ? .systemGreen : .systemOrange
        settingsButton.isHidden = trusted
    }

    func setBusy(_ busy: Bool) {
        moreButton.isEnabled = !busy
        doneButton.isEnabled = !busy
        window?.standardWindowButton(.closeButton)?.isEnabled = !busy
    }

    func showBackupInTrash() {
        backupStatus.stringValue = L.s("Резервная копия перемещена в Корзину.",
                                       "The backup was moved to the Trash.", "备份已移到废纸篓。")
        moreButton.isHidden = true
    }

    @objc private func openSettings() {
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func showMore(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: L.s("Вернуть прежнюю сборку…", "Restore Previous Build…", "恢复旧版本…"),
                     action: #selector(restorePrevious), keyEquivalent: "").target = self
        menu.addItem(withTitle: L.s("Переместить резервную копию в Корзину…",
                                      "Move Backup to Trash…", "将备份移到废纸篓…"),
                     action: #selector(moveBackupToTrash), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: .zero, in: sender)
    }

    @objc private func restorePrevious() { onRollback(recovery) }
    @objc private func moveBackupToTrash() { onTrash(recovery) }
    @objc private func closeWindow() { close() }
}
