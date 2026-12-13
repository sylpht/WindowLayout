import AppKit

/// A read-only view of a saved revision until Restore Selected is pressed.
final class PreviewWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private var selection: PreviewSelection
    private let table = PreviewTable()
    private let diagram: PreviewDiagramView
    private let countLabel = NSTextField(labelWithString: "")
    private let restoreButton = NSButton()
    private let canRestore: () -> Bool
    private let onRestore: (PreviewSelection) -> Void
    var onClose: (() -> Void)?
    private var apps: [String: (name: String, icon: NSImage?)] = [:]
    private let hint = NSTextField(wrappingLabelWithString: "")

    init(profile: LayoutProfile, canRestore: @escaping () -> Bool,
         onRestore: @escaping (PreviewSelection) -> Void) {
        selection = PreviewSelection(profile: profile)
        diagram = PreviewDiagramView(profile: profile)
        self.canRestore = canRestore
        self.onRestore = onRestore
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 650),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        diagram.iconForWindow = { [weak self] in self?.app(at: $0).icon }
        diagram.labelForWindow = { [weak self] in self?.windowLabel($0) }
        diagram.onToggleWindow = { [weak self] in self?.toggleRow($0) }
        table.onToggleRow = { [weak self] in self?.toggleRow($0) }
        window.title = L.s("Предпросмотр", "Preview", "预览") + " — " + profile.name
        window.contentMinSize = NSSize(width: 620, height: 500)
        window.isReleasedWhenClosed = false
        window.delegate = self
        buildContent()
        refreshSelection()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildContent() {
        guard let content = window?.contentView else { return }
        let heading = NSTextField(labelWithString: selection.profile.name)
        heading.font = .systemFont(ofSize: 20, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heading.toolTip = heading.stringValue
        let note = NSTextField(wrappingLabelWithString: L.s(
            "Отметь на схеме или в списке окна, которые хочешь вернуть на место.",
            "Choose the windows to restore on the map or in the list.",
            "在示意图或列表中选择要还原的窗口。"))
        note.textColor = .secondaryLabelColor

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 10
        scroll.layer?.masksToBounds = true
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 36
        table.allowsColumnReordering = false
        table.allowsMultipleSelection = false
        table.autoresizingMask = [.width]
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(L.s("Сохранённые окна", "Saved windows", "已保存的窗口"))
        for (id, title, width) in [
            ("checked", L.s("Выбор", "Select", "选择"), 32.0),
            ("window", L.s("Окно", "Window", "窗口"), 540.0),
            ("display", L.s("Дисплей", "Display", "显示器"), 158.0)
        ] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = id == "window" ? 220 : width
            column.resizingMask = id == "window" ? [.autoresizingMask] : []
            if id != "window" { column.maxWidth = width }
            table.addTableColumn(column)
        }
        scroll.documentView = table

        let all = NSButton(title: L.s("Выбрать все", "Select All", "全选"), target: self, action: #selector(selectAllWindows))
        let none = NSButton(title: L.s("Снять выбор", "Select None", "取消全选"), target: self, action: #selector(selectNoWindows))
        for button in [all, none] {
            button.bezelStyle = .rounded
            button.controlSize = .small
        }
        let selectionBar = NSStackView(views: [all, none])
        selectionBar.spacing = 8
        countLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        hint.font = .systemFont(ofSize: 11)

        let cancel = NSButton(title: L.s("Закрыть", "Close", "关闭"), target: self, action: #selector(cancelPreview))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        restoreButton.target = self
        restoreButton.action = #selector(restoreSelected)
        restoreButton.bezelStyle = .rounded
        restoreButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, restoreButton])
        buttons.spacing = 12

        for view in [heading, note, diagram, countLabel, selectionBar, scroll, hint, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let diagramHeight = diagram.heightAnchor.constraint(equalTo: content.heightAnchor, multiplier: 0.38)
        diagramHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            heading.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            note.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            note.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            note.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 4),
            diagram.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            diagram.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            diagram.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 12),
            diagramHeight,
            diagram.heightAnchor.constraint(greaterThanOrEqualToConstant: 130),
            selectionBar.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            selectionBar.topAnchor.constraint(equalTo: diagram.bottomAnchor, constant: 12),
            countLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            countLabel.centerYAnchor.constraint(equalTo: selectionBar.centerYAnchor),
            countLabel.trailingAnchor.constraint(lessThanOrEqualTo: selectionBar.leadingAnchor, constant: -8),
            scroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: selectionBar.bottomAnchor, constant: 8),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 110),
            hint.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            hint.trailingAnchor.constraint(equalTo: buttons.leadingAnchor, constant: -16),
            hint.centerYAnchor.constraint(equalTo: buttons.centerYAnchor),
            hint.topAnchor.constraint(greaterThanOrEqualTo: scroll.bottomAnchor, constant: 8),
            hint.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -8),
            buttons.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            buttons.topAnchor.constraint(greaterThanOrEqualTo: scroll.bottomAnchor, constant: 16),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)
        ])
        // Keep the list flexible as localized footer text wraps.
        let footerGap = buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 16)
        footerGap.priority = .defaultHigh
        footerGap.isActive = true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { selection.profile.windows.count }

    private func app(at row: Int) -> (name: String, icon: NSImage?) {
        let id = selection.profile.windows[row].bundleID
        if let cached = apps[id] { return cached }
        let workspace = NSWorkspace.shared
        let url = workspace.urlForApplication(withBundleIdentifier: id)
        let icon = url.map { workspace.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor]))
        let item = (url?.deletingPathExtension().lastPathComponent ?? id, icon)
        apps[id] = item
        return item
    }

    private func windowTitle(_ row: Int) -> String {
        let title = selection.profile.windows[row].windowTitle
        return title.isEmpty ? L.s("Заголовок не сохранён", "Title not saved", "未保存标题") : title
    }

    private func windowLabel(_ row: Int) -> String {
        "\(row + 1). \(app(at: row).name) — \(windowTitle(row))"
    }

    private func displayLabel(_ row: Int) -> String {
        let layout = PreviewLayout(profile: selection.profile)
        guard let index = layout.screenIndex(for: selection.profile.windows[row]) else {
            return L.s("Не определён", "Unknown", "未知")
        }
        return layout.displayName(index)
    }

    private func rowView(_ views: [NSView], label: String) -> NSView {
        let cell = NSTableCellView()
        let stack = NSStackView(views: views)
        stack.spacing = 8
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        cell.toolTip = label
        return cell
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard selection.profile.windows.indices.contains(row), let id = tableColumn?.identifier.rawValue else { return nil }
        if id == "checked" {
            let checkbox = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleWindow(_:)))
            checkbox.tag = row
            checkbox.state = selection.selectedIndices.contains(row) ? .on : .off
            checkbox.setAccessibilityLabel(windowLabel(row) + ", " + displayLabel(row))
            return checkbox
        }
        if id == "display" {
            let label = NSTextField(labelWithString: displayLabel(row))
            label.font = .systemFont(ofSize: 12)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            return rowView([label], label: label.stringValue)
        }
        let number = NSTextField(labelWithString: String(row + 1))
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        number.alignment = .right
        number.textColor = .secondaryLabelColor
        number.widthAnchor.constraint(greaterThanOrEqualToConstant: 20).isActive = true
        let app = app(at: row)
        let icon = NSImageView()
        icon.image = app.icon
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let name = NSTextField(labelWithString: app.name)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        let title = NSTextField(labelWithString: windowTitle(row))
        title.lineBreakMode = .byTruncatingTail
        title.textColor = .secondaryLabelColor
        name.setContentCompressionResistancePriority(.init(300), for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return rowView([number, icon, name, title], label: windowLabel(row))
    }

    private func toggleRow(_ index: Int) {
        guard selection.profile.windows.indices.contains(index) else { return }
        selection.setSelected(!selection.selectedIndices.contains(index), at: index)
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
        table.reloadData(forRowIndexes: IndexSet(integer: index), columnIndexes: IndexSet(integer: 0))
        refreshSelection()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        diagram.focusedIndex = table.selectedRow >= 0 ? table.selectedRow : nil
    }

    @objc private func toggleWindow(_ sender: NSButton) {
        selection.setSelected(sender.state == .on, at: sender.tag)
        refreshSelection()
    }

    @objc private func selectAllWindows() { selection.selectAll(true); table.reloadData(); refreshSelection() }
    @objc private func selectNoWindows() { selection.selectAll(false); table.reloadData(); refreshSelection() }
    @objc private func cancelPreview() { close() }

    @objc private func restoreSelected() {
        guard !selection.selectedIndices.isEmpty, canRestore() else { refreshSelection(); return }
        let request = selection
        close()
        onRestore(request)
    }

    private func refreshSelection() {
        let count = selection.selectedIndices.count, total = selection.profile.windows.count
        diagram.selectedIndices = selection.selectedIndices
        countLabel.stringValue = L.s("Выбрано: \(count) из \(total)", "Selected: \(count) of \(total)", "已选择：\(count)/\(total)")
        restoreButton.title = L.s("Восстановить (\(count))", "Restore (\(count))", "还原 (\(count))")
        let allowed = canRestore()
        restoreButton.isEnabled = count > 0 && allowed
        hint.textColor = allowed ? .secondaryLabelColor : .labelColor
        hint.stringValue = allowed ? L.s(
            "Одинаковые или скрытые заголовки сопоставляются по порядку. Окна и дисплеи проверяются при восстановлении.",
            "Identical or hidden titles match in order. Windows and displays are checked on restore.",
            "相同或隐藏标题按顺序匹配。还原时将检查窗口和显示器是否可用。")
            : L.s("Для восстановления разреши Универсальный доступ в настройках macOS.",
                  "Enable Accessibility in macOS Settings to restore windows.", "请在 macOS 设置中开启辅助功能权限以还原窗口。")
        restoreButton.toolTip = allowed ? nil : hint.stringValue
    }

    func refreshAccess() { refreshSelection() }
    func windowDidBecomeKey(_ notification: Notification) { refreshAccess() }
    func windowWillClose(_ notification: Notification) { onClose?() }
}

private final class PreviewTable: NSTableView {
    var onToggleRow: ((Int) -> Void)?

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        super.resize(withOldSuperviewSize: oldSize)
        if let width = enclosingScrollView?.contentSize.width, width > 0, width != oldSize.width {
            sizeToFit()
        }
    }

    override func keyDown(with event: NSEvent) {
        if selectedRow >= 0, event.charactersIgnoringModifiers == " ",
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if !event.isARepeat { onToggleRow?(selectedRow) }
            return
        }
        super.keyDown(with: event)
    }
}

private extension PreviewLayout {
    func displayName(_ index: Int) -> String {
        guard let identities = profile.displayIdentities, identities.indices.contains(index),
              let identity = identities[index] else {
            return L.s("Дисплей \(index + 1)", "Display \(index + 1)", "显示器 \(index + 1)")
        }
        let type = identity.isBuiltin
            ? L.s("Встроенный", "Built-in", "内置")
            : L.s("Внешний", "External", "外接")
        return "\(index + 1) · \(type)"
    }
}

private final class PreviewDiagramView: NSView {
    private let layout: PreviewLayout
    var onToggleWindow: ((Int) -> Void)?
    var iconForWindow: ((Int) -> NSImage?)?
    var labelForWindow: ((Int) -> String?)?
    var selectedIndices: IndexSet = [] { didSet { needsDisplay = true } }
    var focusedIndex: Int? { didSet { needsDisplay = true } }
    private var hoveredIndex: Int? {
        didSet {
            guard oldValue != hoveredIndex else { return }
            toolTip = hoveredIndex.flatMap { labelForWindow?($0) }
            needsDisplay = true
        }
    }
    override var isFlipped: Bool { true }
    private var canvas: CGRect { bounds.insetBy(dx: 10, dy: 10) }

    init(profile: LayoutProfile) {
        layout = PreviewLayout(profile: profile)
        super.init(frame: .zero)
        // The native table provides the keyboard and VoiceOver equivalent.
        setAccessibilityElement(false)
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func hit(_ event: NSEvent) -> Int? {
        layout.windowIndex(at: convert(event.locationInWindow, from: nil), in: canvas, focusedIndex: focusedIndex)
    }

    override func mouseEntered(with event: NSEvent) { hoveredIndex = hit(event) }
    override func mouseMoved(with event: NSEvent) { hoveredIndex = hit(event) }
    override func mouseExited(with event: NSEvent) { hoveredIndex = nil }

    override func mouseDown(with event: NSEvent) {
        if let index = hit(event) { onToggleWindow?(index) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12)
        let base = NSColor.controlBackgroundColor
        let tint = base.blended(withFraction: 0.07, of: .systemBlue) ?? base
        NSGradient(starting: tint, ending: base)?.draw(in: background, angle: 90)
        let displays = layout.displays(in: canvas)
        guard !displays.isEmpty else {
            let text = L.s("Геометрия дисплеев не сохранена", "Display geometry was not saved", "未保存显示器布局")
            drawLabel(text, in: canvas, color: .secondaryLabelColor)
            return
        }
        let order = layout.drawingOrder(focusedIndex: focusedIndex)
        for display in displays {
            let frame = display.frame
            let screen = NSBezierPath(roundedRect: frame, xRadius: 8, yRadius: 8)
            NSColor.windowBackgroundColor.setFill()
            screen.fill()
            NSColor.separatorColor.setStroke()
            screen.stroke()
            if let title = display.title {
                drawLabel(layout.displayName(display.index), in: title, color: .secondaryLabelColor)
            }
            for index in order {
                if let tile = display.tile(for: layout.profile.windows[index].frame) {
                    drawWindow(index, in: tile)
                }
            }
        }
    }

    private func drawWindow(_ index: Int, in rect: CGRect) {
        let selected = selectedIndices.contains(index)
        let active = hoveredIndex == index || focusedIndex == index
        let accent = NSColor.controlAccentColor
        let radius = min(6, min(rect.height, rect.width) / 4)
        let tile = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        // Start with an opaque surface so the badges of covered windows never bleed through.
        let base = NSColor.controlBackgroundColor
        let tint: CGFloat = selected ? (active ? 0.30 : 0.16) : (active ? 0.12 : 0)
        (base.blended(withFraction: tint, of: accent) ?? base).setFill()
        tile.fill()
        (selected || active ? accent : .secondaryLabelColor).withAlphaComponent(active ? 1 : 0.68).setStroke()
        tile.lineWidth = active ? 2 : 1
        if !selected { tile.setLineDash([4, 3], count: 2, phase: 0) }
        tile.stroke()

        let number = String(index + 1)
        let badgeWidth = max(16, CGFloat(number.count) * 8 + 6)
        guard rect.width >= badgeWidth + 4, rect.height >= 18 else { return }
        let iconSize = min(32, rect.height - 6, rect.width - badgeWidth - 12)
        let showIcon = iconSize >= 16
        let groupWidth = badgeWidth + (showIcon ? iconSize + 4 : 0)
        let badge = NSRect(x: (rect.midX - groupWidth / 2).rounded(), y: (rect.midY - 7).rounded(),
                           width: badgeWidth, height: 14)
        let badgeColor: NSColor = selected ? .systemBlue : .systemGray
        (badgeColor.blended(withFraction: 0.18, of: .black) ?? badgeColor).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 7, yRadius: 7).fill()
        drawLabel(number, in: badge, color: .white)
        if showIcon, let image = iconForWindow?(index) {
            let icon = NSRect(x: badge.maxX + 4, y: (rect.midY - iconSize / 2).rounded(),
                              width: iconSize, height: iconSize)
            image.draw(in: icon, from: .zero, operation: .sourceOver,
                       fraction: selected || active ? 1 : 0.55, respectFlipped: true, hints: nil)
        }
    }

    private func drawLabel(_ text: String, in rect: CGRect, color: NSColor) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: color, .paragraphStyle: style
        ]
        let height = min(rect.height, (text as NSString).size(withAttributes: attributes).height)
        let box = CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
        (text as NSString).draw(in: box, withAttributes: attributes)
    }
}
