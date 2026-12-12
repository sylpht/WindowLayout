import AppKit

/// A read-only view of a saved revision until Restore Selected is pressed.
final class PreviewWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private var selection: PreviewSelection
    private let table = NSTableView()
    private let diagram: PreviewDiagramView
    private let countLabel = NSTextField(labelWithString: "")
    private let restoreButton = NSButton()
    private let canRestore: () -> Bool
    private let onRestore: (PreviewSelection) -> Void
    var onClose: (() -> Void)?
    private var appNames: [String: String] = [:]

    init(profile: LayoutProfile, canRestore: @escaping () -> Bool,
         onRestore: @escaping (PreviewSelection) -> Void) {
        selection = PreviewSelection(profile: profile)
        diagram = PreviewDiagramView(profile: profile)
        self.canRestore = canRestore
        self.onRestore = onRestore
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 650),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        diagram.onToggleWindow = { [weak self] index in
            guard let self else { return }
            self.selection.setSelected(!self.selection.selectedIndices.contains(index), at: index)
            self.table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            self.table.scrollRowToVisible(index)
            self.table.reloadData()
            self.refreshSelection()
        }
        window.title = L.s("Предпросмотр", "Preview", "预览") + " — " + profile.name
        window.minSize = NSSize(width: 650, height: 570)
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
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        let note = NSTextField(wrappingLabelWithString: L.s(
            "Сохранённое расположение. Выбери окна для восстановления; остальные останутся на месте.",
            "Saved arrangement. Choose windows to restore; other windows will stay in place.",
            "已保存的布局。选择要还原的窗口；其他窗口保持原位。"))
        note.textColor = .secondaryLabelColor

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        table.rowHeight = 28
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(L.s("Сохранённые окна", "Saved windows", "已保存的窗口"))
        for (id, title, width) in [
            ("checked", L.s("Выбор", "Select", "选择"), 48.0),
            ("window", L.s("Окно", "Window", "窗口"), 480.0),
            ("display", L.s("Дисплей", "Display", "显示器"), 190.0)
        ] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = id == "window" ? 220 : width
            column.resizingMask = id == "window" ? [.autoresizingMask, .userResizingMask] : []
            if id != "window" { column.maxWidth = width }
            table.addTableColumn(column)
        }
        scroll.documentView = table

        let all = NSButton(title: L.s("Выбрать все", "Select All", "全选"), target: self, action: #selector(selectAllWindows))
        let none = NSButton(title: L.s("Снять выбор", "Select None", "取消全选"), target: self, action: #selector(selectNoWindows))
        all.bezelStyle = .rounded
        none.bezelStyle = .rounded
        let selectionBar = NSStackView(views: [all, none, countLabel])
        selectionBar.spacing = 12
        countLabel.textColor = .secondaryLabelColor

        let limitation = NSTextField(wrappingLabelWithString: L.s(
            "Окна с одинаковыми или скрытыми заголовками сопоставляются по порядку. Доступность окон и дисплеев проверяется при восстановлении.",
            "Windows with identical or hidden titles are matched in order. Window and display availability is checked when restoring.",
            "标题相同或隐藏的窗口按顺序匹配。还原时会检查窗口和显示器是否可用。"))
        limitation.font = .systemFont(ofSize: 11)
        limitation.textColor = .secondaryLabelColor

        let cancel = NSButton(title: L.s("Закрыть", "Close", "关闭"), target: self, action: #selector(cancelPreview))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        restoreButton.target = self
        restoreButton.action = #selector(restoreSelected)
        restoreButton.bezelStyle = .rounded
        restoreButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, restoreButton])
        buttons.spacing = 12

        for view in [heading, note, diagram, scroll, selectionBar, limitation, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let diagramHeight = diagram.heightAnchor.constraint(equalToConstant: 210)
        diagramHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            heading.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            note.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            note.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            note.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 6),
            diagram.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            diagram.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            diagram.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 12),
            diagramHeight,
            diagram.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
            scroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: diagram.bottomAnchor, constant: 12),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 100),
            selectionBar.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            selectionBar.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            limitation.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            limitation.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            limitation.topAnchor.constraint(equalTo: selectionBar.bottomAnchor, constant: 10),
            buttons.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            buttons.topAnchor.constraint(equalTo: limitation.bottomAnchor, constant: 12),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18)
        ])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { selection.profile.windows.count }

    private func windowLabel(_ row: Int) -> String {
        let snapshot = selection.profile.windows[row]
        let name: String
        if let cached = appNames[snapshot.bundleID] { name = cached }
        else {
            name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: snapshot.bundleID)?
                .deletingPathExtension().lastPathComponent ?? snapshot.bundleID
            appNames[snapshot.bundleID] = name
        }
        let title = snapshot.windowTitle.isEmpty
            ? L.s("Заголовок не сохранён", "Title not saved", "未保存标题") : snapshot.windowTitle
        return "\(row + 1). \(name) — \(title)"
    }

    private func displayLabel(_ row: Int) -> String {
        guard let index = PreviewLayout(profile: selection.profile).screenIndex(for: selection.profile.windows[row]) else {
            return L.s("Не определён", "Unknown", "未知")
        }
        let builtin = selection.profile.displayIdentities?.indices.contains(index) == true
            && selection.profile.displayIdentities?[index]?.isBuiltin == true
        return builtin ? L.s("\(index + 1) · Встроенный", "\(index + 1) · Built-in", "\(index + 1) · 内置")
            : L.s("Дисплей \(index + 1)", "Display \(index + 1)", "显示器 \(index + 1)")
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
        let label = NSTextField(labelWithString: id == "window" ? windowLabel(row) : displayLabel(row))
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = label.stringValue
        return label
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
        restoreButton.title = L.s("Восстановить выбранные (\(count))", "Restore Selected (\(count))", "还原所选 (\(count))")
        restoreButton.isEnabled = count > 0 && canRestore()
        restoreButton.toolTip = canRestore() ? nil : L.s(
            "Для восстановления разреши Универсальный доступ в настройках macOS.",
            "Enable Accessibility in macOS Settings to restore windows.", "请在 macOS 设置中开启辅助功能权限以还原窗口。")
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshSelection() }
    func windowWillClose(_ notification: Notification) { onClose?() }
}

private final class PreviewDiagramView: NSView {
    private let layout: PreviewLayout
    var onToggleWindow: ((Int) -> Void)?
    var selectedIndices: IndexSet = [] { didSet { needsDisplay = true } }
    var focusedIndex: Int? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(profile: LayoutProfile) {
        layout = PreviewLayout(profile: profile)
        super.init(frame: .zero)
        // The native table provides the complete keyboard/VoiceOver equivalent.
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = layout.windowIndex(at: point, in: bounds.insetBy(dx: 16, dy: 16), focusedIndex: focusedIndex) {
            onToggleWindow?(index)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let canvas = bounds.insetBy(dx: 16, dy: 16)
        guard layout.screens.contains(where: PreviewLayout.valid) else {
            drawLabel(L.s("Геометрия дисплеев не сохранена", "Display geometry was not saved", "未保存显示器布局"), in: canvas)
            return
        }
        for (index, screen) in layout.screens.enumerated() {
            guard let rect = layout.projected(screen, into: canvas) else { continue }
            NSColor.separatorColor.setStroke()
            NSColor.windowBackgroundColor.setFill()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 2
            path.fill()
            path.stroke()
            drawLabel(L.s("Дисплей \(index + 1)", "Display \(index + 1)", "显示器 \(index + 1)"),
                      in: rect.insetBy(dx: 5, dy: 3))
        }
        // Focus is painted last, allowing an overlapping saved window to be seen.
        let indices = layout.drawingOrder(focusedIndex: focusedIndex)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: canvas).addClip()
        for index in indices {
            guard layout.profile.windows.indices.contains(index),
                  let rect = layout.projected(layout.profile.windows[index].frame, into: canvas) else { continue }
            let selected = selectedIndices.contains(index)
            let color = selected ? NSColor.controlAccentColor : NSColor.secondaryLabelColor
            color.withAlphaComponent(selected ? 0.22 : 0.07).setFill()
            color.withAlphaComponent(selected ? 0.9 : 0.4).setStroke()
            let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
            path.lineWidth = focusedIndex == index ? 3 : 1
            path.fill()
            path.stroke()
            drawLabel("\(index + 1)", in: rect.insetBy(dx: 4, dy: 3))
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawLabel(_ text: String, in rect: CGRect) {
        guard rect.width > 8, rect.height > 8 else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(18, rect.height)),
                               withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
    }
}
