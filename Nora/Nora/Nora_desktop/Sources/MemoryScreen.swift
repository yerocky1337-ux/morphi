import AppKit
import UniformTypeIdentifiers

// MARK: - Память

/// «Память» как картотека прибора: слева разделы со счётчиками и поиск,
/// справа записи строками — текст, раздел, источник и дата. Закрепление
/// и забывание — ссылками в строке, без «карточек» и значков-медальонов.
final class MemoryScreen: ScreenView, NSTextFieldDelegate {

    /// Что открыто справа: «all», раздел памяти, «brain» или «records».
    private var selection = UserDefaults.standard.string(forKey: "nora_memory_view") ?? "all"
    private var query = ""
    private var loaded = false
    private var signature = ""

    private var items: [String: (row: InstrumentRow, title: NSTextField, count: NSTextField)] = [:]
    private let search = NSTextField()
    private let sectionTitle = makeLabel("", font: Theme.rounded(24, .semibold), color: Instrument.ink)
    private let sectionNote = makeLabel("", font: Theme.text(12), color: Instrument.inkFaint)
    private let sectionCount = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
    private let archiveActions = NSStackView.horizontal(spacing: 8)
    private let exportButton = InstrumentButton("Экспорт", height: 30)
    private let composer = NSStackView.horizontal(spacing: 10)
    private let field = NSTextField()
    private let list = NSStackView.vertical(spacing: 8, alignment: .leading)
    private let composerWell = Instrument.plateView(fill: Instrument.well)
    private let emptyState = NSStackView.vertical(spacing: 10, alignment: .leading)
    private let emptyTitle = makeLabel("", font: Theme.text(13, .medium), color: Instrument.inkDim)
    private let emptyNote = makeLabel("", font: Theme.text(13), color: Instrument.inkFaint)

    init() {
        super.init(title: "Память", subtitle: "Ваши факты, знания Норы и её записи",
                   symbol: "brain")
        useInstrumentHeader()

        let side = buildSide()
        let main = buildMain()
        main.heightAnchor.constraint(greaterThanOrEqualToConstant: 460).isActive = true
        fillsWindowHeight = true
        addColumns(left: side, leftWidth: 252, right: main)
        render(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let panel = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 2, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 18, left: 12, bottom: 16, right: 12))

        let head = Instrument.sectionHeader("разделы")
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let reload = InstrumentLink("Обновить", font: Theme.text(11, .medium), color: Instrument.inkFaint)
        reload.onTap = { [weak self] in self?.reload() }
        head.addArrangedSubview(reload)
        column.setCustomSpacing(8, after: head)

        let well = Instrument.plateView(fill: Instrument.well)
        search.translatesAutoresizingMaskIntoConstraints = false
        search.placeholderString = "Поиск по памяти"
        search.font = Theme.text(13)
        search.textColor = Instrument.ink
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.delegate = self
        search.target = self
        search.action = #selector(searchChanged)
        well.addSubview(search)
        search.pin(to: well, insets: NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9))
        column.addArrangedSubview(well)
        well.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(8, after: well)

        func add(_ id: String, _ title: String) {
            let row = InstrumentRow(inset: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
            let label = makeLabel(title, font: Theme.text(13), color: Instrument.inkDim)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let count = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
            count.widthAnchor.constraint(equalToConstant: 26).isActive = true
            row.content.addArrangedSubview(label)
            row.content.addArrangedSubview(count)
            row.onTap = { [weak self] in self?.select(id) }
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            items[id] = (row, label, count)
        }
        add("all", "Мои факты")
        for category in MemoryCategory.allCases { add(category.rawValue, category.title) }

        column.setCustomSpacing(10, after: column.arrangedSubviews.last!)
        let divider = Instrument.ruleView(color: Instrument.ruleSoft)
        column.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(8, after: divider)
        add("brain", "Знания Норы")
        add("records", "Записи Норы")

        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(flex)

        let hint = NSStackView.vertical(spacing: 4, alignment: .leading)
        hint.addArrangedSubview(Instrument.capsLabel("скажите Норе", color: Instrument.inkFaint, size: 9))
        for line in ["«Запомни, что я люблю кофе»", "«Меня зовут Аня»", "«Что ты обо мне знаешь?»", "«Забудь про кофе»"] {
            hint.addArrangedSubview(makeLabel(line, font: Theme.text(12), color: Instrument.inkFaint))
        }
        column.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return panel
    }

    private func buildMain() -> NSView {
        let panel = Instrument.plateView()
        let content = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, _) = makePanelScroll(content, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        panel.addSubview(scroll)
        scroll.pin(to: panel)

        let head = NSStackView.horizontal(spacing: 12)
        head.alignment = .firstBaseline
        head.addArrangedSubview(sectionTitle)
        sectionTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        head.addArrangedSubview(NSView())
        head.addArrangedSubview(sectionCount)
        content.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(8, after: head)

        content.addArrangedSubview(sectionNote)
        sectionNote.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sectionNote.lineBreakMode = .byWordWrapping
        sectionNote.maximumNumberOfLines = 3
        sectionNote.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        let importButton = InstrumentButton("Импорт", height: 30)
        importButton.onTap = { [weak self] in self?.importArchive() }
        exportButton.onTap = { [weak self] in self?.exportArchive() }
        archiveActions.addArrangedSubview(importButton)
        archiveActions.addArrangedSubview(exportButton)
        content.addArrangedSubview(archiveActions)
        content.setCustomSpacing(12, after: sectionNote)
        content.setCustomSpacing(18, after: archiveActions)

        composer.alignment = .centerY
        composer.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        composer.addArrangedSubview(makeSymbol("plus.circle.fill", size: 19, color: Theme.accent))
        field.translatesAutoresizingMaskIntoConstraints = false
        field.placeholderString = "Что запомнить? Например: я люблю горы"
        field.font = Theme.text(14)
        field.textColor = Instrument.ink
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.target = self
        field.action = #selector(remember)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        composer.addArrangedSubview(field)
        let add = InstrumentButton("Запомнить", key: true, height: 32)
        add.onTap = { [weak self] in self?.remember() }
        composer.addArrangedSubview(add)
        composerWell.addSubview(composer)
        composer.pin(to: composerWell)
        content.addArrangedSubview(composerWell)
        composerWell.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(18, after: composerWell)

        content.addArrangedSubview(list)
        list.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        emptyState.edgeInsets = NSEdgeInsets(top: 28, left: 8, bottom: 28, right: 8)
        emptyState.addArrangedSubview(makeSymbol("brain", size: 30, color: Theme.accent))
        emptyState.addArrangedSubview(emptyTitle)
        emptyState.addArrangedSubview(emptyNote)
        for case let label as NSTextField in emptyState.arrangedSubviews {
            label.lineBreakMode = .byWordWrapping
            label.maximumNumberOfLines = 3
            label.widthAnchor.constraint(equalTo: emptyState.widthAnchor, constant: -16).isActive = true
        }
        content.addArrangedSubview(emptyState)
        emptyState.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let tail = NSView()
        tail.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        content.addArrangedSubview(tail)
        return panel
    }

    // MARK: Данные

    private var isPersonal: Bool { selection != "brain" && selection != "records" }

    private func memories(_ monitor: Monitor, for id: String) -> [MemoryItem] {
        let all = monitor.memoryItems.sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            return $0.created > $1.created
        }
        return id == "all" ? all : all.filter { $0.category == id }
    }

    private func readOnlyRows(_ monitor: Monitor, for id: String) -> [(title: String, value: String)] {
        id == "brain" ? monitor.memoryFacts
            : monitor.noraNotes.map { ($0, "Заметка") } + monitor.noraReminders.map { ($0, "Напоминание") }
    }

    private func count(_ monitor: Monitor, for id: String) -> Int {
        id == "brain" || id == "records" ? readOnlyRows(monitor, for: id).count : memories(monitor, for: id).count
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if !loaded {
            loaded = true
            monitor.refreshMemory()
        }
        if makeSignature(monitor) != signature { render(monitor) }
    }

    private func makeSignature(_ monitor: Monitor) -> String {
        var parts = [selection, query, String(monitor.memoryStorageUnreadable)]
        parts += monitor.memoryItems.map { "\($0.id)\($0.text)\($0.isPinned)" }
        parts += monitor.memoryFacts.map { "\($0.0)\($0.1)" }
        parts += monitor.noraNotes
        parts += monitor.noraReminders
        return parts.joined(separator: "|")
    }

    private func render(_ monitor: Monitor) {
        signature = makeSignature(monitor)
        if items[selection] == nil { selection = "all" }
        for (id, tile) in items {
            let on = id == selection
            tile.row.isSelected = on
            tile.title.textColor = on ? Instrument.ink : Instrument.inkDim
            tile.count.stringValue = "\(count(monitor, for: id))"
            tile.count.textColor = on ? Instrument.amber : Instrument.inkFaint
        }

        sectionTitle.stringValue = title(for: selection)
        sectionNote.stringValue = note(monitor)
        sectionCount.stringValue = "\(count(monitor, for: selection))"
        composerWell.isHidden = !isPersonal || monitor.memoryStorageUnreadable
        archiveActions.isHidden = !isPersonal || Monitor.isDemo
        exportButton.isHidden = monitor.memoryStorageUnreadable

        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        emptyState.isHidden = true
        if isPersonal { renderMemories(monitor) } else { renderReadOnly(monitor) }
    }

    private func title(for id: String) -> String {
        MemoryCategory(rawValue: id)?.title
            ?? ["all": "Мои факты", "brain": "Знания Норы", "records": "Записи Норы"][id] ?? ""
    }

    private func note(_ monitor: Monitor) -> String {
        switch selection {
        case "all":
            return "Факты, которые Нора использует в ответах. Их можно исправить, закрепить или удалить."
        case "brain": return "Знания, которые Нора использует в разговорах. Здесь их можно просматривать и искать."
        case "records": return "Заметки и напоминания, которые Нора ведёт сама"
        default: return "Нора сама раскладывает записи по разделам по смыслу фразы"
        }
    }

    private func renderMemories(_ monitor: Monitor) {
        if monitor.memoryStorageUnreadable {
            showEmpty(Monitor.memoryReadError, note: "Выберите «Импорт», чтобы восстановить записи из архива.")
            return
        }
        let visible = memories(monitor, for: selection).filter {
            query.isEmpty || $0.text.localizedCaseInsensitiveContains(query)
        }
        guard !visible.isEmpty else {
            showEmpty(monitor.memoryItems.isEmpty ? "нора пока ничего о вас не знает"
                                                 : (query.isEmpty ? "здесь пока пусто" : "ничего не нашлось"),
                      note: query.isEmpty ? "Расскажите о себе строкой выше или голосом: «Нора, запомни, что …»."
                                          : "По запросу «\(query)» записей нет.")
            return
        }
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "ru_RU")
        dates.dateFormat = "d MMM"

        for item in visible {
            let row = InstrumentRow(inset: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
            row.content.spacing = 14

            let text = makeFlowLabel(item.text, font: Theme.text(14),
                                     color: item.isPinned ? Instrument.ink : Instrument.inkDim, lines: 3)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let metaParts = [(MemoryCategory(rawValue: item.category)?.title ?? "разное").lowercased(),
                             item.source.lowercased(), dates.string(from: item.created)]
            let meta = makeLabel(metaParts.joined(separator: " · "), font: Theme.text(11),
                                 color: Instrument.inkFaint)
            let textColumn = NSStackView.vertical(spacing: 3, alignment: .leading)
            textColumn.addArrangedSubview(text)
            textColumn.addArrangedSubview(meta)
            textColumn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.widthAnchor.constraint(equalTo: textColumn.widthAnchor).isActive = true

            let pin = InstrumentLink(item.isPinned ? "Открепить" : "Закрепить",
                                     font: Theme.text(12, .medium),
                                     color: item.isPinned ? Instrument.amber : Instrument.inkFaint,
                                     alignment: .right)
            pin.onTap = { [weak self] in
                Monitor.shared.togglePinMemory(id: item.id)
                self?.render(Monitor.shared)
            }
            let edit = InstrumentLink("Изменить", font: Theme.text(12, .medium),
                                      color: Instrument.inkFaint, alignment: .right)
            edit.onTap = { [weak self] in self?.editMemory(item) }
            let forget = InstrumentLink("Забыть", font: Theme.text(12, .medium),
                                        color: Instrument.inkFaint, alignment: .right)
            forget.onTap = { [weak self] in
                Monitor.shared.forgetMemory(id: item.id)
                Monitor.shared.toast("Забыла")
                self?.render(Monitor.shared)
            }
            for link in [pin, edit, forget] { link.widthAnchor.constraint(equalToConstant: 64).isActive = true }

            let marker = makeLabel(item.isPinned ? "●" : "·", font: Theme.text(11.5),
                                   color: item.isPinned ? Instrument.amber : Instrument.inkFaint)
            marker.widthAnchor.constraint(equalToConstant: 10).isActive = true

            let actions = NSStackView.horizontal(spacing: 12)
            for link in [pin, edit, forget] { actions.addArrangedSubview(link) }
            let body = NSStackView.vertical(spacing: 12, alignment: .leading)
            body.addArrangedSubview(textColumn)
            textColumn.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            body.addArrangedSubview(actions)
            for view in [marker, body] as [NSView] { row.content.addArrangedSubview(view) }
            row.menuProvider = { [weak self] in self?.memoryMenu(item) }
            let card = Instrument.plateView(fill: Instrument.well)
            card.addSubview(row)
            row.pin(to: card)
            list.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
    }

    private func renderReadOnly(_ monitor: Monitor) {
        let entries: [(title: String, value: String, record: Monitor.NoraRecord?)]
        if selection == "records" {
            entries = monitor.noraRecords.map { ($0.text, $0.isReminder ? "Напоминание" : "Заметка", $0) }
        } else {
            entries = monitor.memoryFacts.map { ($0.0, $0.1, nil) }
        }
        let rows = entries.filter {
            query.isEmpty || ($0.title + " " + $0.value).localizedCaseInsensitiveContains(query)
        }
        guard !rows.isEmpty else {
            showEmpty(query.isEmpty ? "пока пусто" : "ничего не нашлось",
                      note: selection == "brain" ? "Нора ещё ничего не записала в общую память."
                                                 : "Записей и напоминаний Норы пока нет.")
            return
        }
        for entry in rows {
            let row = InstrumentRow(inset: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
            row.content.spacing = 14

            let kind = selection == "records" ? entry.value : "знание"
            let mark = makeLabel(selection == "records" ? (entry.value == "Напоминание" ? "!" : "·") : "·",
                                 font: Theme.text(13, .medium),
                                 color: selection == "records" && entry.value == "Напоминание"
                                     ? Instrument.amber : Instrument.inkFaint)
            mark.widthAnchor.constraint(equalToConstant: 10).isActive = true

            let title = makeFlowLabel(entry.title, font: Theme.text(14), color: Instrument.inkDim, lines: 3)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let textColumn = NSStackView.vertical(spacing: 3, alignment: .leading)
            textColumn.addArrangedSubview(title)
            let source = entry.value.isEmpty ? "без пометки" : entry.value
            textColumn.addArrangedSubview(makeLabel(source, font: Theme.text(11), color: Instrument.inkFaint))
            textColumn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            title.widthAnchor.constraint(equalTo: textColumn.widthAnchor).isActive = true

            var views: [NSView] = [mark, textColumn]
            if let record = entry.record {
                let edit = InstrumentLink("Изменить", font: Theme.text(12, .medium),
                                          color: Instrument.inkFaint, alignment: .right)
                edit.onTap = { [weak self] in self?.editRecord(record) }
                let remove = InstrumentLink("УДАЛИТЬ", font: Theme.text(11, .medium),
                                            color: Instrument.inkFaint, alignment: .right)
                remove.onTap = { [weak self] in self?.removeRecord(record) }
                edit.widthAnchor.constraint(equalToConstant: 64).isActive = true
                remove.widthAnchor.constraint(equalToConstant: 64).isActive = true
                views += [edit, remove]
            } else {
                let kindLabel = Instrument.capsLabel(kind, color: Instrument.inkFaint, size: 9)
                kindLabel.widthAnchor.constraint(equalToConstant: 64).isActive = true
                kindLabel.alignment = .right
                views.append(kindLabel)
            }
            for view in views { row.content.addArrangedSubview(view) }
            let card = Instrument.plateView(fill: Instrument.well)
            card.addSubview(row)
            row.pin(to: card)
            list.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
    }

    private func showEmpty(_ title: String, note: String) {
        emptyTitle.stringValue = title
        emptyTitle.font = Theme.text(19, .semibold)
        emptyTitle.textColor = Theme.text
        emptyNote.stringValue = note
        emptyState.isHidden = false
    }

    private func memoryMenu(_ item: MemoryItem) -> NSMenu {
        let menu = NSMenu()
        let copy = NSMenuItem(title: "Копировать", action: #selector(copyRecord(_:)), keyEquivalent: "")
        copy.target = self
        copy.representedObject = item.text
        menu.addItem(copy)
        let forget = NSMenuItem(title: "Забыть", action: #selector(forgetMenu(_:)), keyEquivalent: "")
        forget.target = self
        forget.representedObject = item.id
        menu.addItem(forget)
        return menu
    }

    // MARK: Действия

    private func select(_ id: String) {
        selection = id
        UserDefaults.standard.set(id, forKey: "nora_memory_view")
        DispatchQueue.main.async { [weak self] in self?.render(Monitor.shared) }
    }

    @objc private func searchChanged() {
        query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        render(Monitor.shared)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSTextField) === search else { return }
        searchChanged()
    }

    private func exportArchive() {
        let monitor = Monitor.shared
        guard !Monitor.isDemo, !monitor.memoryStorageUnreadable else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Память Норы.json"
        panel.message = "Сохраните личные записи памяти. Навыки хранятся отдельно."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(MemoryArchive(items: monitor.memoryItems))
            try PrivateSecretsFile.replace(data, at: url)
            monitor.toast("Архив памяти сохранён")
        } catch {
            monitor.toast("Не удалось сохранить архив памяти. \(error.localizedDescription)")
        }
    }

    private func importArchive() {
        guard !Monitor.isDemo else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Выберите архив, сохранённый из раздела «Память»."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let archive: MemoryArchive
        do {
            archive = try MemoryArchive.decode(Data(contentsOf: url))
        } catch {
            Monitor.shared.toast("Не удалось прочитать архив памяти. \(error.localizedDescription)")
            return
        }
        let monitor = Monitor.shared
        guard !archive.items.isEmpty else {
            monitor.toast("В архиве нет записей")
            return
        }

        let existing = monitor.memoryItems
        let unreadable = monitor.memoryStorageUnreadable
        let plan = archive.plan(into: existing, merge: true)
        let alert = NSAlert()
        alert.messageText = "Импорт памяти"
        var summary = ["Новых записей — \(plan.additions)."]
        if plan.duplicates > 0 {
            summary.append("Совпадений — \(plan.duplicates). При объединении сохраняются текущие записи и отметки о закреплении.")
        }
        if unreadable {
            summary.append("Нора сохранит копию исходных данных перед восстановлением.")
        }
        alert.informativeText = summary.joined(separator: "\n")
        alert.addButton(withTitle: plan.duplicates > 0 ? "Объединить дубли" : "Импортировать")
        if plan.duplicates > 0 { alert.addButton(withTitle: "Импортировать все") }
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
        let action = alert.runModal()
        let merge = action == .alertFirstButtonReturn
        guard merge || (plan.duplicates > 0 && action == .alertSecondButtonReturn) else { return }
        guard existing == monitor.memoryItems, unreadable == monitor.memoryStorageUnreadable else {
            monitor.toast("Память изменилась. Откройте архив ещё раз, чтобы обновить предпросмотр.")
            return
        }

        do {
            let result = try monitor.importMemory(archive, merge: merge)
            render(monitor)
            if let backup = result.backup {
                let restored = NSAlert()
                restored.messageText = "Память восстановлена"
                restored.informativeText = "Копия исходных данных хранится здесь.\n\(backup.path)"
                restored.addButton(withTitle: "Показать копию")
                restored.addButton(withTitle: "Закрыть")
                if restored.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting([backup])
                }
            } else {
                monitor.toast("Импорт завершён. Добавлено записей — \(result.added).")
            }
        } catch {
            monitor.toast("Импорт не удался. \(error.localizedDescription)")
        }
    }

    @objc private func remember() {
        if Monitor.shared.memoryStorageUnreadable {
            Monitor.shared.toast(Monitor.memoryReadError)
            return
        }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // Добавили в открытом разделе — запись туда и попадает; во «Всё обо мне» Нора выберет раздел сама.
        let chosen = MemoryCategory(rawValue: selection)
        let reply = Monitor.shared.remember(text, source: "вручную", category: chosen == .skills ? nil : chosen)
        field.stringValue = ""
        if chosen == nil || chosen == .skills,
           let item = Monitor.shared.memoryItems.first, let category = MemoryCategory(rawValue: item.category) {
            Monitor.shared.toast(reply + " Раздел: «\(category.title)».")
        } else {
            Monitor.shared.toast(reply)
        }
        render(Monitor.shared)
    }

    @objc private func copyRecord(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Monitor.shared.toast("Скопировано")
    }

    @objc private func forgetMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Monitor.shared.forgetMemory(id: id)
        Monitor.shared.toast("Забыла")
        render(Monitor.shared)
    }

    /// Правка записи — моноширинное поле в листе, без «форм» с подписями.
    private func editMemory(_ item: MemoryItem) {
        let alert = NSAlert()
        alert.messageText = "Поправить запись"
        let editor = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 48))
        editor.stringValue = item.text
        editor.font = Theme.text(14)
        editor.usesSingleLineMode = false
        editor.cell?.wraps = true
        alert.accessoryView = editor
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = editor
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Monitor.shared.updateMemory(id: item.id, text: editor.stringValue)
        render(Monitor.shared)
    }

    private func editRecord(_ record: Monitor.NoraRecord) {
        let alert = NSAlert()
        alert.messageText = record.isReminder ? "Изменить напоминание" : "Изменить заметку"
        let editor = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 64))
        editor.stringValue = record.text
        editor.font = Theme.text(14)
        editor.usesSingleLineMode = false
        editor.cell?.wraps = true
        alert.accessoryView = editor
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = editor
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Monitor.shared.toast(Monitor.shared.updateNoraRecord(record, text: editor.stringValue)
                             ? "Запись изменена" : "Не получилось: запись уже поменялась")
        render(Monitor.shared)
    }

    private func removeRecord(_ record: Monitor.NoraRecord) {
        let alert = NSAlert()
        alert.messageText = "Удалить «\(record.text.prefix(60))»?"
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Отмена")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Monitor.shared.toast(Monitor.shared.updateNoraRecord(record, text: nil) ? "Запись удалена" : "Не получилось удалить")
        render(Monitor.shared)
    }

    private func reload() {
        Monitor.shared.refreshMemory()
        Monitor.shared.refreshNoraData()
        render(Monitor.shared)
        Monitor.shared.toast("Память перечитана")
    }
}
