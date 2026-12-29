#if !CLIPBOARD_HISTORY_TEST
import AppKit

// MARK: - Таблица с поддержкой Enter для копирования

private final class ClipboardHistoryTableView: NSTableView {
    var onReturnPressed: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            onReturnPressed?()
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - Окно истории буфера обмена

@MainActor
final class ClipboardHistoryWindowController: NSWindowController, NSWindowDelegate, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = ClipboardHistoryWindowController()

    private let store: ClipboardHistoryStore
    private var filteredEntries: [ClipboardHistoryEntry] = []

    private let searchField = NSSearchField()
    private let tableView = ClipboardHistoryTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = makeLabel("", font: Theme.text(13), color: Theme.textMuted, align: .center)
    private let countLabel = makeLabel("", font: Theme.text(11.5), color: Theme.textMuted)
    private lazy var clearButton = makePillButton("Очистить всё", symbol: "trash", style: .danger, height: 44,
                                                target: self, action: #selector(clearAllClicked))
    private lazy var exclusionsButton = makePillButton("Исключения…", symbol: "app.badge.checkmark", style: .plain, height: 44,
                                                     target: self, action: #selector(editExclusionsClicked))
    private lazy var closeButton = makePillButton("Закрыть", symbol: "xmark", style: .plain, height: 44,
                                                target: self, action: #selector(closeClicked))

    private let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    private var lockObserver: NSObjectProtocol?

    init(store: ClipboardHistoryStore = .shared) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 520),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "История буфера обмена"
        window.minSize = NSSize(width: 440, height: 360)
        window.isReleasedWhenClosed = false
        window.setAccessibilityLabel("Окно истории буфера обмена")
        super.init(window: window)
        window.delegate = self

        buildUI(in: window)
        bindStore()

        lockObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("noraWillLock"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.close()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let lockObserver {
            NotificationCenter.default.removeObserver(lockObserver)
        }
    }

    func showPanel() {
        guard !AppLock.shared.isLocked else { return }
        reloadData()
        window?.center()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(searchField)
    }

    // MARK: - Построение интерфейса

    private func buildUI(in window: NSWindow) {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.wantsLayer = true
        root.layer?.backgroundColor = DesignSystem.canvas.resolve(Theme.isLight).cgColor

        let titleLabel = makeLabel("История буфера обмена", font: Theme.rounded(18, .bold))
        let subtitleLabel = makeNote("Нажмите на запись или Enter, чтобы скопировать обратно. Пароли и скрытые данные не сохраняются.")
        subtitleLabel.font = Theme.text(11.5)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "Поиск по тексту или приложению…"
        searchField.delegate = self
        searchField.setAccessibilityLabel("Поиск по истории буфера обмена")
        searchField.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ClipboardEntryColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.rowHeight = 64
        tableView.intercellSpacing = NSSize(width: 0, height: 6)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.setAccessibilityLabel("Список записей буфера обмена")
        tableView.onReturnPressed = { [weak self] in
            self?.copySelectedRow()
        }

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        emptyLabel.maximumNumberOfLines = 3
        emptyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        clearButton.setAccessibilityLabel("Очистить всю историю буфера обмена")
        exclusionsButton.setAccessibilityLabel("Настроить исключения приложений")
        closeButton.setAccessibilityLabel("Закрыть окно истории буфера обмена")
        closeButton.keyEquivalent = "\u{1b}"

        let footer = NSStackView.horizontal(spacing: 10)
        footer.alignment = .centerY
        footer.addArrangedSubview(countLabel)
        footer.addArrangedSubview(NSView())
        footer.addArrangedSubview(exclusionsButton)
        footer.addArrangedSubview(clearButton)
        footer.addArrangedSubview(closeButton)

        root.addSubview(titleLabel)
        root.addSubview(subtitleLabel)
        root.addSubview(searchField)
        root.addSubview(scrollView)
        root.addSubview(emptyLabel)
        root.addSubview(footer)

        window.contentView = root

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            subtitleLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            searchField.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.trailingAnchor, constant: -24),

            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
        ])
    }

    private func bindStore() {
        store.onChange = { [weak self] in
            Task { @MainActor [weak self] in
                self?.reloadData()
            }
        }
    }

    // MARK: - Данные и фильтрация

    func reloadData() {
        let query = searchField.stringValue
        filteredEntries = store.search(query)
        tableView.reloadData()

        let hasEntries = !filteredEntries.isEmpty
        emptyLabel.isHidden = hasEntries
        if !hasEntries {
            if !store.settings.enabled {
                emptyLabel.stringValue = "История буфера обмена выключена. Включите её в Настройках → Защита."
            } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emptyLabel.stringValue = "Ничего не найдено по запросу «\(query)»."
            } else {
                emptyLabel.stringValue = "История буфера обмена пока пуста."
            }
        }

        let total = store.entries.count
        countLabel.stringValue = total == 0 ? "Нет записей" : "Записей: \(total)"
        clearButton.isEnabled = total > 0
    }

    func controlTextDidChange(_ obj: Notification) {
        reloadData()
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredEntries.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard filteredEntries.indices.contains(row) else { return nil }
        let entry = filteredEntries[row]

        let cell = NSView()
        cell.wantsLayer = true
        cell.layer?.cornerRadius = DesignSystem.Radius.control
        cell.layer?.cornerCurve = .continuous
        cell.layer?.backgroundColor = Theme.card.cgColor

        let previewLabel = makeLabel(entry.preview, font: Theme.text(13, .medium))
        previewLabel.maximumNumberOfLines = 1
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let appTitle = entry.sourceApp ?? "Неизвестное приложение"
        let timeText = timestampFormatter.string(from: entry.copiedAt)
        let metaLabel = makeLabel("\(appTitle) · \(timeText)", font: Theme.text(11), color: Theme.textMuted)
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textStack = NSStackView.vertical(spacing: 3, alignment: .leading)
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(previewLabel)
        textStack.addArrangedSubview(metaLabel)

        let deleteButton = NSButton(
            image: NSImage(compatSymbol: "trash", accessibilityDescription: "Удалить запись") ?? NSImage(),
            target: self,
            action: #selector(deleteRowClicked(_:))
        )
        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        deleteButton.isBordered = false
        deleteButton.contentTintColor = Theme.textMuted
        deleteButton.tag = row
        deleteButton.toolTip = "Удалить запись"
        deleteButton.setAccessibilityLabel("Удалить запись: \(entry.preview)")

        cell.addSubview(textStack)
        cell.addSubview(deleteButton)

        NSLayoutConstraint.activate([
            textStack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: deleteButton.leadingAnchor, constant: -8),

            deleteButton.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            deleteButton.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            deleteButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            deleteButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])

        return cell
    }

    // MARK: - Действия

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard row >= 0 else { return }
        copyEntry(at: row)
    }

    private func copySelectedRow() {
        let row = tableView.selectedRow
        guard row >= 0 else { return }
        copyEntry(at: row)
    }

    private func copyEntry(at row: Int) {
        guard !AppLock.shared.isLocked, filteredEntries.indices.contains(row) else { return }
        let entry = filteredEntries[row]
        ClipboardHistoryWatcher.shared.copyBack(entry)
        Monitor.shared.toast("Скопировано в буфер обмена")
    }

    @objc private func deleteRowClicked(_ sender: NSButton) {
        guard !AppLock.shared.isLocked else { return }
        let row = sender.tag
        guard filteredEntries.indices.contains(row) else { return }
        let entry = filteredEntries[row]
        store.remove(id: entry.id)
        reloadData()
    }

    @objc private func clearAllClicked() {
        guard !AppLock.shared.isLocked else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Очистить историю буфера обмена?"
        alert.informativeText = "Все сохранённые записи будут удалены без возможности восстановления."
        alert.addButton(withTitle: "Очистить")
        alert.addButton(withTitle: "Отмена")

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }
        store.clearAll()
        reloadData()
        Monitor.shared.toast("История буфера обмена очищена")
    }

    @objc private func editExclusionsClicked() {
        guard !AppLock.shared.isLocked else { return }

        let alert = NSAlert()
        alert.messageText = "Исключения приложений"
        alert.informativeText = "Укажите по одному названию приложения или Bundle ID на строку. "
            + "Менеджеры паролей (1Password, Bitwarden, Keychain Access, KeePassXC, LastPass) исключены всегда."
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")

        let editorScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 340, height: 140))
        editorScroll.hasVerticalScroller = true
        editorScroll.borderType = .bezelBorder

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 340, height: 140))
        textView.font = Theme.text(12.5)
        textView.isRichText = false
        textView.string = store.settings.excludedApps.joined(separator: "\n")
        textView.setAccessibilityLabel("Список исключённых приложений")
        editorScroll.documentView = textView

        alert.accessoryView = editorScroll

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }

        let lines = textView.string
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var updated = store.settings
        updated.excludedApps = lines
        store.settings = updated
        Monitor.shared.toast("Список исключений обновлён")
    }

    @objc private func closeClicked() {
        close()
    }
}
#endif
