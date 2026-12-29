import AppKit

/// Окно управления текстовыми шаблонами: список, редактор, живое предпросмотр-рендеринг и вставка в буфер.
final class TextTemplatesWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate {

    @MainActor private static var current: TextTemplatesWindowController?

    @MainActor
    static func show() {
        guard !AppLock.shared.isLocked else { return }
        if current == nil { current = TextTemplatesWindowController() }
        current?.reloadTemplates(selectFirstIfNeeded: true)
        current?.showWindow(nil)
        current?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private let store: TextTemplateStore
    private var visibleTemplates: [TextTemplate] = []
    private var selectedID: UUID?

    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let nameField = NSTextField()
    private let detailsField = NSTextField()
    private let bodyTextView = NSTextView()
    private let previewTextView = NSTextView()
    private let warningLabel = makeLabel("", font: Theme.text(11.5), color: Theme.textMuted)
    private let statusLabel = makeLabel("", font: Theme.text(12), color: Theme.textMuted)
    private var deleteButton: NSButton?
    private var insertButton: NSButton?

    @MainActor
    convenience init() {
        self.init(store: .shared)
    }

    init(store: TextTemplateStore) {
        self.store = store

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Текстовые шаблоны"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 660, height: 460)

        super.init(window: window)
        window.delegate = self
        window.center()

        buildUI(in: window)
        reloadTemplates(selectFirstIfNeeded: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildUI(in window: NSWindow) {
        let background = NSVisualEffectView()
        background.material = .sidebar
        background.blendingMode = .behindWindow
        background.state = .active
        window.contentView = background

        let root = NSStackView.vertical(spacing: 12, alignment: .leading)
        root.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(root)
        root.pin(to: background, insets: NSEdgeInsets(top: 40, left: 20, bottom: 18, right: 20))

        let header = makeLabel("Текстовые шаблоны", font: Theme.rounded(24, .bold))
        let subtitle = makeFlowLabel(
            "Быстрые заготовки текста с подстановкой даты, времени и буфера обмена. "
            + "Подстановки выполняются локально и за один проход.",
            font: Theme.text(12.5),
            color: Theme.textDim
        )
        root.addArrangedSubview(header)
        root.addArrangedSubview(subtitle)
        subtitle.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let split = NSStackView.horizontal(spacing: 16)
        split.alignment = .top
        root.addArrangedSubview(split)
        split.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Левая колонка: поиск и список шаблонов
        let leftColumn = NSStackView.vertical(spacing: 8, alignment: .leading)
        leftColumn.translatesAutoresizingMaskIntoConstraints = false
        leftColumn.widthAnchor.constraint(equalToConstant: 240).isActive = true

        searchField.placeholderString = "Поиск шаблона..."
        searchField.target = self
        searchField.action = #selector(searchChanged)
        leftColumn.addArrangedSubview(searchField)
        searchField.widthAnchor.constraint(equalTo: leftColumn.widthAnchor).isActive = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("TemplateColumn"))
        column.title = "Шаблоны"
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 42
        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsEmptySelection = true

        let tableScroll = NSScrollView()
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .bezelBorder
        tableScroll.documentView = tableView
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        leftColumn.addArrangedSubview(tableScroll)
        tableScroll.widthAnchor.constraint(equalTo: leftColumn.widthAnchor).isActive = true
        tableScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 330).isActive = true

        let listButtons = NSStackView.horizontal(spacing: 8)
        let newBtn = makePillButton("Новый", symbol: "plus", style: .plain, height: 28, target: self, action: #selector(newTemplate))
        let delBtn = makePillButton("Удалить", symbol: "trash", style: .danger, height: 28, target: self, action: #selector(deleteSelected))
        deleteButton = delBtn
        listButtons.addArrangedSubview(newBtn)
        listButtons.addArrangedSubview(delBtn)
        leftColumn.addArrangedSubview(listButtons)

        split.addArrangedSubview(leftColumn)

        // Правая колонка: редактор и предпросмотр
        let rightColumn = NSStackView.vertical(spacing: 8, alignment: .leading)
        rightColumn.translatesAutoresizingMaskIntoConstraints = false

        rightColumn.addArrangedSubview(makeCapsLabel("Название"))
        nameField.placeholderString = "Например, Ответ клиенту"
        nameField.target = self
        nameField.action = #selector(fieldChanged)
        rightColumn.addArrangedSubview(nameField)
        nameField.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true

        rightColumn.addArrangedSubview(makeCapsLabel("Описание"))
        detailsField.placeholderString = "Краткое пояснение (необязательно)"
        rightColumn.addArrangedSubview(detailsField)
        detailsField.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true

        rightColumn.addArrangedSubview(makeCapsLabel("Текст шаблона"))
        let hints = makeFlowLabel(
            "Подстановки: {дата} · {дата:длинная} · {время} · {буфер}",
            font: Theme.text(11.5),
            color: Theme.textMuted
        )
        rightColumn.addArrangedSubview(hints)
        hints.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true

        bodyTextView.isRichText = false
        bodyTextView.isAutomaticQuoteSubstitutionEnabled = false
        bodyTextView.isAutomaticDashSubstitutionEnabled = false
        bodyTextView.font = Theme.text(13)
        bodyTextView.delegate = self

        let bodyScroll = NSScrollView()
        bodyScroll.hasVerticalScroller = true
        bodyScroll.borderType = .bezelBorder
        bodyScroll.documentView = bodyTextView
        bodyScroll.translatesAutoresizingMaskIntoConstraints = false
        rightColumn.addArrangedSubview(bodyScroll)
        bodyScroll.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true
        bodyScroll.heightAnchor.constraint(equalToConstant: 120).isActive = true

        warningLabel.isHidden = true
        rightColumn.addArrangedSubview(warningLabel)
        warningLabel.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true

        rightColumn.addArrangedSubview(makeCapsLabel("Предпросмотр"))
        previewTextView.isEditable = false
        previewTextView.isRichText = false
        previewTextView.font = Theme.text(12.5)
        previewTextView.backgroundColor = .clear

        let previewScroll = NSScrollView()
        previewScroll.hasVerticalScroller = true
        previewScroll.borderType = .bezelBorder
        previewScroll.documentView = previewTextView
        previewScroll.translatesAutoresizingMaskIntoConstraints = false
        rightColumn.addArrangedSubview(previewScroll)
        previewScroll.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true
        previewScroll.heightAnchor.constraint(equalToConstant: 100).isActive = true

        let actions = NSStackView.horizontal(spacing: 10)
        actions.alignment = .centerY
        let saveBtn = makePillButton("Сохранить", symbol: "checkmark", style: .plain, height: 30, target: self, action: #selector(saveTemplate))
        let insertBtn = makePillButton("Вставить / скопировать", symbol: "doc.on.doc", style: .accent, height: 30, target: self, action: #selector(insertTemplate))
        insertButton = insertBtn
        actions.addArrangedSubview(saveBtn)
        actions.addArrangedSubview(insertBtn)
        actions.addArrangedSubview(NSView())
        rightColumn.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true

        statusLabel.isHidden = true
        rightColumn.addArrangedSubview(statusLabel)
        statusLabel.widthAnchor.constraint(equalTo: rightColumn.widthAnchor).isActive = true

        split.addArrangedSubview(rightColumn)
        rightColumn.widthAnchor.constraint(greaterThanOrEqualToConstant: 360).isActive = true
    }

    private func reloadTemplates(selectFirstIfNeeded: Bool) {
        let query = searchField.stringValue
        visibleTemplates = store.search(query)
        tableView.reloadData()

        if let selectedID, let row = visibleTemplates.firstIndex(where: { $0.id == selectedID }) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else if selectFirstIfNeeded, !visibleTemplates.isEmpty {
            selectedID = visibleTemplates[0].id
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            populateForm(from: visibleTemplates[0])
        } else if selectedID == nil {
            populateForm(from: nil)
        }
        updateButtons()
    }

    private func populateForm(from template: TextTemplate?) {
        nameField.stringValue = template?.name ?? ""
        detailsField.stringValue = template?.details ?? ""
        bodyTextView.string = template?.body ?? ""
        updatePreview()
        updateButtons()
    }

    private func updatePreview() {
        let body = bodyTextView.string
        let clipboard = NSPasteboard.general.string(forType: .string)
        previewTextView.string = TextTemplateRenderer.render(body, clipboard: clipboard)

        let unknown = TextTemplateRenderer.unknownPlaceholders(in: body)
        if unknown.isEmpty {
            warningLabel.isHidden = true
        } else {
            warningLabel.stringValue = "Неизвестные подстановки останутся без изменений: " + unknown.joined(separator: ", ")
            warningLabel.isHidden = false
        }
    }

    private func updateButtons() {
        deleteButton?.isEnabled = selectedID != nil
        let hasText = !bodyTextView.string.isEmpty || !nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        insertButton?.isEnabled = hasText
    }

    private func showStatus(_ message: String) {
        statusLabel.stringValue = message
        statusLabel.isHidden = message.isEmpty
    }

    // MARK: - Actions

    @objc private func searchChanged() {
        reloadTemplates(selectFirstIfNeeded: false)
    }

    @objc private func fieldChanged() {
        updateButtons()
    }

    @objc private func newTemplate() {
        selectedID = nil
        tableView.deselectAll(nil)
        populateForm(from: nil)
        showStatus("")
        window?.makeFirstResponder(nameField)
    }

    @objc private func saveTemplate() {
        guard !AppLock.shared.isLocked else { return }
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let details = detailsField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = bodyTextView.string

        guard !name.isEmpty else {
            showStatus("Укажите название шаблона")
            return
        }

        do {
            if let id = selectedID {
                let updated = TextTemplate(id: id, name: name, body: body, details: details)
                if try store.update(updated) {
                    showStatus("Шаблон «\(name)» обновлён")
                } else {
                    let created = try store.add(updated)
                    selectedID = created.id
                    showStatus("Шаблон «\(name)» сохранён")
                }
            } else {
                let created = try store.add(TextTemplate(name: name, body: body, details: details))
                selectedID = created.id
                showStatus("Шаблон «\(name)» добавлен")
            }
            reloadTemplates(selectFirstIfNeeded: false)
        } catch {
            showStatus("Не удалось сохранить шаблон: \(error.localizedDescription)")
        }
    }

    @objc private func deleteSelected() {
        guard !AppLock.shared.isLocked, let id = selectedID else { return }
        do {
            if try store.remove(id: id) {
                selectedID = nil
                reloadTemplates(selectFirstIfNeeded: true)
                showStatus("Шаблон удалён")
            }
        } catch {
            showStatus("Не удалось удалить шаблон: \(error.localizedDescription)")
        }
    }

    @MainActor
    @objc private func insertTemplate() {
        guard !AppLock.shared.isLocked else { return }
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = TextTemplate(
            id: selectedID ?? UUID(),
            name: name.isEmpty ? "Шаблон" : name,
            body: bodyTextView.string,
            details: detailsField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let status = store.insert(template)
        showStatus(status)
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        visibleTemplates.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < visibleTemplates.count else { return nil }
        let item = visibleTemplates[row]
        let identifier = NSUserInterfaceItemIdentifier("TemplateRow")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let titleLabel = makeLabel("", font: Theme.text(13, .medium))
            let detailLabel = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
            let stack = NSStackView.vertical(spacing: 2, alignment: .leading)
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(titleLabel)
            stack.addArrangedSubview(detailLabel)
            cell.addSubview(stack)
            stack.pin(to: cell, insets: NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8))
            cell.textField = titleLabel
        }

        if let stack = cell.subviews.first as? NSStackView,
           let titleLabel = stack.arrangedSubviews.first as? NSTextField,
           let detailLabel = stack.arrangedSubviews.last as? NSTextField {
            titleLabel.stringValue = item.name
            detailLabel.stringValue = item.details.isEmpty ? item.body.replacingOccurrences(of: "\n", with: " ") : item.details
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0, row < visibleTemplates.count else { return }
        let template = visibleTemplates[row]
        selectedID = template.id
        populateForm(from: template)
        showStatus("")
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        updatePreview()
        updateButtons()
    }
}
