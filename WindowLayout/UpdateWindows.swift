import AppKit
import ApplicationServices

/// Each symbol is paired with a text label that conveys the same information.
@MainActor
private func updateIcon(_ name: String? = nil, size: CGFloat, tint: NSColor) -> NSImageView {
    let view = NSImageView()
    view.setAccessibilityElement(false)
    view.symbolConfiguration = .init(pointSize: size, weight: .medium)
    view.contentTintColor = tint
    if let name { view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil) }
    let side = ceil(size * 1.4)
    NSLayoutConstraint.activate([
        view.widthAnchor.constraint(equalToConstant: side),
        view.heightAnchor.constraint(equalToConstant: side)
    ])
    return view
}

@MainActor
final class UpdateProgressWindow {
    enum Step: Int {
        case downloading, verifying, replacing, launching, handingOff

        var title: String {
            switch self {
            case .downloading: L.s("Скачиваю обновление…", "Downloading the update…", "正在下载更新…")
            case .verifying: L.s("Проверяю подпись…", "Verifying the signature…", "正在验证签名…")
            case .replacing: L.s("Заменяю приложение…", "Replacing the application…", "正在替换应用…")
            case .launching: L.s("Проверяю запуск…", "Checking that the app opens…", "正在检查应用启动情况…")
            case .handingOff: L.s("Готовлю перезапуск…", "Preparing to restart…", "正在准备重新启动…")
            }
        }

        var symbol: String {
            switch self {
            case .downloading: "arrow.down.circle"
            case .verifying: "checkmark.shield"
            case .replacing: "arrow.triangle.2.circlepath"
            case .launching: "macwindow"
            case .handingOff: "arrow.clockwise.circle"
            }
        }
    }

    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 370, height: 80),
                                styleMask: [.titled], backing: .buffered, defer: false)
    private let label = NSTextField(labelWithString: "")
    private let icon = updateIcon(size: 26, tint: .controlAccentColor)
    private let progress = NSProgressIndicator()
    private var lastStep: Step?
    private var finished = false

    init() {
        panel.title = L.s("Обновление WindowLayout", "WindowLayout Update", "WindowLayout 更新")
        panel.isReleasedWhenClosed = false
        // Download, local replacement and rollback follow different paths.
        // Only show the current operation, without estimating a total or ETA.
        progress.style = .bar
        progress.controlSize = .small
        progress.isIndeterminate = true
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.setAccessibilityElement(false)
        let detail = NSStackView(views: [label, progress])
        detail.orientation = .vertical
        detail.alignment = .leading
        detail.spacing = 8
        let row = NSStackView(views: [icon, detail])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 14
        if let content = panel.contentView {
            row.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
                row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
                row.centerYAnchor.constraint(equalTo: content.centerYAnchor),
                progress.widthAnchor.constraint(equalTo: detail.widthAnchor)
            ])
        }
    }

    private func configure(_ step: Step) {
        icon.image = NSImage(systemSymbolName: step.symbol, accessibilityDescription: nil)
        label.stringValue = step.title
        progress.setAccessibilityLabel(step.title)
    }

    func show(_ step: Step) {
        guard !finished, step.rawValue >= (lastStep?.rawValue ?? 0) else { return }
        if lastStep != step {
            lastStep = step
            configure(step)
            if panel.isVisible { NSAccessibility.post(element: progress, notification: .titleChanged) }
        }
        guard !panel.isVisible else { return }
        panel.center()
        progress.startAnimation(nil)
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
        progress.stopAnimation(nil)
        panel.orderOut(nil)
    }
}

@MainActor
final class UpdateCompletionWindow: NSWindowController, NSWindowDelegate {
    let guide: AccessGuide
    private let onRollback: () -> Void
    private let onTrash: () -> Void
    private let previousVersion: String
    private let installedVersion: String
    private let summary = NSTextField(labelWithString: "")
    private lazy var moreButton = NSButton(
        title: "", target: self, action: #selector(showMore(_:))
    )

    convenience init(recovery: UpdateInstaller.Recovery, onRollback: @escaping (UpdateInstaller.Recovery) -> Void,
                     onTrash: @escaping (UpdateInstaller.Recovery) -> Void,
                     isAccessibilityTrusted: @escaping () -> Bool = AXIsProcessTrusted) {
        self.init(previousVersion: recovery.previousVersion, installedVersion: recovery.installedVersion,
                  onRollback: { onRollback(recovery) }, onTrash: { onTrash(recovery) },
                  isAccessibilityTrusted: isAccessibilityTrusted, bundleURL: Bundle.main.bundleURL)
    }

    init(previousVersion: String, installedVersion: String, onRollback: @escaping () -> Void,
         onTrash: @escaping () -> Void, isAccessibilityTrusted: @escaping () -> Bool, bundleURL: URL,
         recovery: AccessRecovery? = nil) {
        self.previousVersion = previousVersion
        self.installedVersion = installedVersion
        self.onRollback = onRollback
        self.onTrash = onTrash
        guide = AccessGuide(isAccessibilityTrusted: isAccessibilityTrusted, bundleURL: bundleURL, expanded: false,
                            recovery: recovery)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 532, height: 220),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "WindowLayout"
        panel.isReleasedWhenClosed = false
        // Keep the guide available alongside System Settings and Finder.
        panel.hidesOnDeactivate = false
        super.init(window: panel)
        panel.delegate = self

        summary.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        summary.textColor = .secondaryLabelColor
        summary.toolTip = "\(previousVersion) → \(installedVersion)"
        moreButton.isBordered = false
        moreButton.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        moreButton.imagePosition = .imageOnly
        moreButton.contentTintColor = .secondaryLabelColor
        refreshHeader()
        let header = NSStackView(views: [updateIcon("checkmark.circle.fill", size: 13, tint: .systemGreen),
                                        summary, NSView(), moreButton])
        header.alignment = .centerY
        header.spacing = 6
        guide.install(in: panel, header: header, more: moreButton)
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        refreshAccess()
        if window?.isVisible == false { window?.center() }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        guide.highlightStep()
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshAccess() }

    private func refreshHeader() {
        summary.stringValue = moreButton.isHidden
            ? L.s("Резервная копия перемещена в Корзину.", "The backup was moved to the Trash.", "备份已移到废纸篓。")
            : L.s("WindowLayout обновлён", "WindowLayout updated", "WindowLayout 已更新") + " · \(installedVersion)"
        let backup = L.s("Предыдущая версия и откат", "Previous version and rollback", "上一版本与回退")
        moreButton.toolTip = backup
        moreButton.setAccessibilityLabel(backup)
    }

    func refreshAccess() {
        refreshHeader()
        guide.refreshAccess()
    }

    func setBusy(_ busy: Bool) {
        moreButton.isEnabled = !busy
        guide.setBusy(busy)
        window?.standardWindowButton(.closeButton)?.isEnabled = !busy
    }

    func showBackupInTrash() {
        summary.toolTip = nil
        moreButton.isHidden = true
        refreshHeader()
    }

    @objc private func showMore(_ sender: NSButton) {
        let menu = NSMenu()
        let version = L.s("Резервная копия", "Backup", "备份") + " · \(previousVersion)"
        menu.addItem(withTitle: version, action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        menu.addItem(withTitle: L.s("Вернуть прежнюю сборку…", "Restore Previous Build…", "恢复旧版本…"),
                     action: #selector(restorePrevious), keyEquivalent: "").target = self
        menu.addItem(withTitle: L.s("Переместить резервную копию в Корзину…",
                                      "Move Backup to Trash…", "将备份移到废纸篓…"),
                     action: #selector(moveBackupToTrash), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: .zero, in: sender)
    }

    @objc private func restorePrevious() { onRollback() }
    @objc private func moveBackupToTrash() { onTrash() }
}
