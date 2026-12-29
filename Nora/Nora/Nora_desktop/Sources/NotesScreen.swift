import AppKit
import UniformTypeIdentifiers

final class NotesScreen: ScreenView, NSTextViewDelegate, NSMenuDelegate {
    private let pistachio = InterfaceLayout.active == .pistachio
    private let search = InterfaceLayout.active == .pistachio ? CenteredSearchField() : NSSearchField()
    private let folders = NSPopUpButton(frame: .zero, pullsDown: false)
    private let moveFolder = NSPopUpButton(frame: .zero, pullsDown: false)
    private let list = NSStackView.vertical(spacing: 5, alignment: .leading)
    private let editor: NSTextView = InterfaceLayout.active == .pistachio ? PistachioTextView() : NSTextView()
    private let stats = makeNote()
    private let empty = EmptyStateView(symbol: "note.text", title: "Заметка не выбрана",
                                       note: "Откройте заметку в списке или создайте новую.")
    private var documentControls: [NSControl] = []
    private weak var formatBar: NSView?
    private let inboxItem = NSMenuItem(title: "Во входящие", action: nil, keyEquivalent: "")
    private let todoItem = NSMenuItem(title: "Создать дело по заголовку", action: nil, keyEquivalent: "")
    private let pin = NSMenuItem(title: "Закрепить", action: nil, keyEquivalent: "")
    private let restore = NSMenuItem(title: "Восстановить", action: nil, keyEquivalent: "")
    private let delete = NSMenuItem(title: "В корзину", action: nil, keyEquivalent: "")
    private var formatting: [NSControl] = []
    private var selectedID: UUID?
    private var filter = "all"
    private var signature = 0
    private var loading = false
    private var rowButtons: [UUID: NSButton] = [:]
    private var demo: [NoteDocument]?

    init() {
        if ProcessInfo.processInfo.environment["NORA_SNAPSHOT_DEMO"] != nil {
            demo = [NoteDocument(text: "Планы на неделю\n☐ Подготовить проект\n☐ Позвонить в сервис\n#работа"),
                    NoteDocument(text: "Идеи\nСохранить интересные места и фотографии."),
                    NoteDocument(text: "Подготовить подробный план переезда офиса и согласовать его с командой\nОбсудить сроки, бюджет и ответственных.")]
        }
        super.init(title: "Заметки", subtitle: "Папки, записи и заметка дня", symbol: "note.text", useScaffold: true)
        configureScaffoldAction(title: "Новая заметка", symbol: "square.and.pencil") { [weak self] in
            self?.newNote()
        }
        fillsWindowHeight = true
        if pistachio { buildPistachio() }
        else { addColumns(left: buildList(), leftWidth: 250, right: buildEditor(), resizeKey: "notes") }
        let restore = demo == nil && !Monitor.isDemo
        if restore { filter = UserDefaults.standard.string(forKey: "nora_notes_filter") ?? "all" }
        reloadFolders()
        rebuildList()
        let saved = restore ? UserDefaults.standard.string(forKey: "nora_notes_selection") : nil
        open(visible.first(where: { $0.id.uuidString == saved })?.id ?? visible.first?.id)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
    private var documents: [NoteDocument] { demo ?? Monitor.shared.noteDocuments }
    private var current: NoteDocument? { documents.first { $0.id == selectedID } }
    private var query: String { search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var visible: [NoteDocument] {
        let smart = filter.hasPrefix("smart:") ? Monitor.shared.smartFolders.first { "smart:" + $0.id.uuidString == filter } : nil
        return documents.filter { document in
            if filter == "trash" { guard document.deleted != nil else { return false } }
            else {
                guard document.deleted == nil else { return false }
                if filter == "inbox" && document.inbox != true { return false }
                if let smart, !smart.matches(document) { return false }
                if filter == "pinned", !document.pinned { return false }
                if filter.hasPrefix("folder:"), document.folder != String(filter.dropFirst(7)) { return false }
            }
            return query.isEmpty || document.text.localizedCaseInsensitiveContains(query)
                || (document.folder?.localizedCaseInsensitiveContains(query) ?? false)
        }.sorted {
            if filter == "trash" { return ($0.deleted ?? $0.modified) > ($1.deleted ?? $1.modified) }
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.modified > $1.modified
        }
    }
    private func buildList() -> NSView {
        let panel = makePanel(radius: NoraUI.Radius.panel, fill: Theme.cardStrong)
        let column = NSStackView.vertical(spacing: DesignSystem.Spacing.small, alignment: .leading)
        panel.addSubview(column)
        let inset = DesignSystem.Spacing.medium
        column.pin(to: panel, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        let head = NSStackView.horizontal(spacing: NoraUI.Space.control)
        head.alignment = .centerY
        let templates = NSPopUpButton(frame: .zero, pullsDown: true)
        templates.translatesAutoresizingMaskIntoConstraints = false
        templates.addItem(withTitle: "")
        templates.item(at: 0)?.image = NSImage(compatSymbol: "doc.on.doc", accessibilityDescription: nil)
        templates.imagePosition = .imageOnly
        templates.toolTip = "Новая заметка из шаблона"
        templates.setAccessibilityLabel("Новая заметка из шаблона")
        templates.widthAnchor.constraint(equalToConstant: max(DesignSystem.workspaceTarget, 36)).isActive = true
        sizeWorkspaceControl(templates)
        for template in NoteTemplates.all {
            let item = NSMenuItem(title: template.title, action: #selector(newNoteFromTemplate(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = template.id
            item.image = NSImage(compatSymbol: template.symbol, accessibilityDescription: nil)
            templates.menu?.addItem(item)
        }
        let dailyTemplate = NSMenuItem(title: "Заметка дня по шаблону", action: #selector(dailyNoteWithTemplate), keyEquivalent: "")
        dailyTemplate.target = self
        dailyTemplate.image = NSImage(compatSymbol: "calendar", accessibilityDescription: nil)
        templates.menu?.addItem(.separator())
        templates.menu?.addItem(dailyTemplate)
        let options = NSPopUpButton(frame: .zero, pullsDown: true)
        options.translatesAutoresizingMaskIntoConstraints = false
        options.addItem(withTitle: "")
        options.item(at: 0)?.image = NSImage(compatSymbol: "folder", accessibilityDescription: nil)
        options.imagePosition = .imageOnly
        options.toolTip = "Папки…"
        options.setAccessibilityLabel("Папки…")
        options.widthAnchor.constraint(equalToConstant: max(DesignSystem.workspaceTarget, 36)).isActive = true
        sizeWorkspaceControl(options)
        for (title, selector) in [("Создать папку…", #selector(newFolder)),
                                  ("Умная папка по тегу или словам…", #selector(newSmart)),
                                  ("Удалить выбранную папку…", #selector(removeFolder)),
                                  ("Конспект из PDF или текста…", #selector(importFile)),
                                  ("Конспект по ссылке…", #selector(importLink))] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            options.menu?.addItem(item)
        }
        folders.target = self
        folders.action = #selector(folderChanged)
        sizeWorkspaceControl(folders)
        folders.setAccessibilityLabel("Папка заметок")
        folders.cell?.lineBreakMode = .byTruncatingTail
        folders.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        head.addArrangedSubview(folders)
        head.addArrangedSubview(options)
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let today = makePillButton("Заметка дня", symbol: "calendar", height: DesignSystem.workspaceTarget,
                                   target: self, action: #selector(dailyNote))
        let creation = NSStackView.horizontal(spacing: NoraUI.Space.small)
        creation.addArrangedSubview(today)
        creation.addArrangedSubview(templates)
        column.addArrangedSubview(creation)
        configurePanelSearch(search, placeholder: "Поиск заметок и #тегов", target: self, action: #selector(searchChanged))
        column.addArrangedSubview(search)
        search.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let (scroll, _) = makePanelScroll(list)
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        return panel
    }
    private func buildEditor() -> NSView {
        let panel = makePanel(radius: NoraUI.Radius.panel)
        let column = NSStackView.vertical(spacing: 12, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
        let actions = NSStackView.horizontal(spacing: 8)
        moveFolder.target = self
        moveFolder.action = #selector(moveNote)
        sizeWorkspaceControl(moveFolder)
        moveFolder.setAccessibilityLabel("Переместить заметку в папку")
        moveFolder.cell?.lineBreakMode = .byTruncatingTail
        moveFolder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actions.addArrangedSubview(moveFolder)
        let actionSpace = NSView()
        actionSpace.setContentHuggingPriority(.init(1), for: .horizontal)
        actionSpace.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        actions.addArrangedSubview(actionSpace)
        let shareButton = makeCircleButton("square.and.arrow.up", diameter: 28, title: "Поделиться заметкой",
                                           style: .ghost, target: self, action: #selector(share(_:)))
        actions.addArrangedSubview(shareButton)
        let more = NSPopUpButton(frame: .zero, pullsDown: true)
        more.addItem(withTitle: "Действия с заметкой")
        more.item(at: 0)?.image = NSImage(compatSymbol: "ellipsis.circle", accessibilityDescription: nil)
        more.imagePosition = .imageOnly
        sizeWorkspaceControl(more)
        more.setAccessibilityLabel("Действия с заметкой")
        more.toolTip = "Действия с заметкой"
        more.menu?.autoenablesItems = false
        pin.action = #selector(togglePin)
        restore.action = #selector(restoreNote)
        delete.action = #selector(deleteNote)
        inboxItem.action = #selector(toggleInbox)
        todoItem.action = #selector(todoFromNote)
        for item in [pin, inboxItem, todoItem, restore, delete] {
            item.target = self
            more.menu?.addItem(item)
        }
        more.menu?.addItem(.separator())
        for (title, selector) in [("На телефон через QR-код…", #selector(toPhone)),
                                  ("Экспорт в Markdown…", #selector(exportMarkdownNote)),
                                  ("Экспорт в PDF…", #selector(exportPDFNote))] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            more.menu?.addItem(item)
        }
        documentControls = [shareButton, more]
        actions.addArrangedSubview(more)
        column.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let tools = NSStackView.horizontal(spacing: NoraUI.Space.medium)
        let styles = NSPopUpButton(frame: .zero, pullsDown: true)
        styles.addItem(withTitle: "")
        styles.item(at: 0)?.image = NSImage(compatSymbol: "textformat", accessibilityDescription: nil)
        styles.imagePosition = .imageOnly
        styles.toolTip = "Стиль абзаца"
        for (index, title) in ["Заголовок", "Подзаголовок", "Обычный текст", "Моноширинный"].enumerated() {
            let item = NSMenuItem(title: title, action: #selector(applyStyle(_:)), keyEquivalent: "")
            item.target = self; item.tag = index
            styles.menu?.addItem(item)
        }
        tools.addArrangedSubview(styles)
        formatting.append(styles)
        sizeWorkspaceControl(styles)
        styles.setAccessibilityLabel("Стиль заметки")
        styles.setContentHuggingPriority(.required, for: .horizontal)
        styles.setContentCompressionResistancePriority(.required, for: .horizontal)
        let textFormat = NSPopUpButton(frame: .zero, pullsDown: true)
        textFormat.addItem(withTitle: "")
        textFormat.item(at: 0)?.image = NSImage(compatSymbol: "bold", accessibilityDescription: nil)
        textFormat.imagePosition = .imageOnly
        textFormat.toolTip = "Начертание и списки"
        sizeWorkspaceControl(textFormat)
        textFormat.setAccessibilityLabel("Формат заметки")
        textFormat.setContentHuggingPriority(.required, for: .horizontal)
        for (title, selector) in [("Полужирный", #selector(bold)), ("Курсив", #selector(italic)),
                                  ("Подчёркивание", #selector(underline)), ("Маркированный список", #selector(bullets)),
                                  ("Нумерованный список", #selector(numbered))] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            textFormat.menu?.addItem(item)
        }
        tools.addArrangedSubview(textFormat)
        formatting.append(textFormat)
        for (symbol, title, selector) in [("checklist", "Чек-лист", #selector(checklist)),
                                         ("tablecells", "Таблица", #selector(table)),
                                         ("paperclip", "Вложение", #selector(attach))] {
            let control = makeCircleButton(symbol, diameter: 28, title: title, style: .ghost,
                                           target: self, action: selector)
            tools.addArrangedSubview(control)
            formatting.append(control)
        }
        tools.edgeInsets = NSEdgeInsets(top: NoraUI.Space.half, left: NoraUI.Space.small,
                                        bottom: NoraUI.Space.half, right: NoraUI.Space.small)
        let toolbar = DesignSystem.glassPanel(radius: NoraUI.Radius.toolbar, interactive: true,
                                              grouped: true, content: tools, role: .toolbar)
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        let scroll = editorScroll()
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        let toolbarShelf = NSView()
        toolbarShelf.translatesAutoresizingMaskIntoConstraints = false
        toolbarShelf.addSubview(toolbar)
        column.addArrangedSubview(toolbarShelf)
        NSLayoutConstraint.activate([
            toolbarShelf.widthAnchor.constraint(equalTo: column.widthAnchor),
            toolbar.centerXAnchor.constraint(equalTo: toolbarShelf.centerXAnchor),
            toolbar.topAnchor.constraint(equalTo: toolbarShelf.topAnchor),
            toolbar.bottomAnchor.constraint(equalTo: toolbarShelf.bottomAnchor),
        ])
        formatBar = toolbarShelf
        // Keep the empty state centered in the writing area at every window height.
        panel.addSubview(empty)
        NSLayoutConstraint.activate([
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            empty.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
        ])
        column.addArrangedSubview(stats)
        stats.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return panel
    }
    private func editorScroll() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        editor.isRichText = true
        editor.importsGraphics = true
        editor.allowsImageEditing = true
        editor.allowsUndo = true
        editor.isAutomaticLinkDetectionEnabled = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainerInset = NSSize(width: 16, height: 20)
        editor.drawsBackground = false
        editor.font = Theme.text(15)
        editor.textColor = Theme.text
        editor.insertionPointColor = Theme.accent
        editor.delegate = self
        editor.setAccessibilityLabel("Содержимое заметки")
        scroll.documentView = editor
        if pistachio {
            editor.font = Pistachio.font(17)
            editor.textColor = Pistachio.ink
            editor.insertionPointColor = Pistachio.green
            editor.textContainerInset = NSSize(width: 0, height: 37)
            scroll.scrollerStyle = .overlay
        }
        return scroll
    }
    private func reloadFolders() {
        folders.removeAllItems()
        for (title, key) in [("Все заметки", "all"), ("Входящие", "inbox"), ("Закреплённые", "pinned"), ("Корзина", "trash")]
            + Monitor.shared.smartFolders.map({ ("◇ " + $0.condition, "smart:" + $0.id.uuidString) })
            + Monitor.shared.noteFolders.map({ ($0, "folder:" + $0) }) {
            var display = title
            while folders.item(withTitle: display) != nil { display += " ·" }
            folders.addItem(withTitle: display)
            folders.lastItem?.representedObject = key
        }
        if let index = folders.itemArray.firstIndex(where: { $0.representedObject as? String == filter }) {
            folders.selectItem(at: index)
        } else { filter = "all"; folders.selectItem(at: 0) }
        moveFolder.removeAllItems()
        moveFolder.addItem(withTitle: "Без папки")
        moveFolder.lastItem?.representedObject = ""
        for folder in Monitor.shared.noteFolders {
            moveFolder.addItem(withTitle: folder)
            moveFolder.lastItem?.representedObject = folder
        }
        updateMoveFolderSelection()
    }
    private func updateMoveFolderSelection() {
        let folder = current?.folder ?? ""
        if let index = moveFolder.itemArray.firstIndex(where: { $0.representedObject as? String == folder }) {
            moveFolder.selectItem(at: index)
        }
    }

    private func fingerprint() -> Int {
        var hasher = Hasher()
        for document in documents {
            hasher.combine(document.id); hasher.combine(document.text); hasher.combine(document.modified)
            hasher.combine(document.inbox)
            hasher.combine(document.pinned); hasher.combine(document.folder); hasher.combine(document.deleted)
        }
        hasher.combine(Monitor.shared.smartFolders)
        hasher.combine(Monitor.shared.noteFolders)
        return hasher.finalize()
    }
    private func rebuildList() {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowButtons.removeAll()
        let notes = visible
        let calendar = Calendar.current
        var group = ""
        for note in notes {
            let date = note.deleted ?? note.modified
            let nextGroup = note.pinned && note.deleted == nil ? "Закреплённые"
                : pistachio ? (folders.titleOfSelectedItem ?? "Все заметки")
                : calendar.isDateInToday(date) ? "Сегодня"
                : calendar.isDateInYesterday(date) ? "Вчера" : "Ранее"
            if group != nextGroup {
                group = nextGroup
                if pistachio {
                    let heading = PistachioNoteGroup(group, pinned: note.pinned && note.deleted == nil)
                    list.addArrangedSubview(heading)
                    heading.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                } else {
                    list.addArrangedSubview(makeLabel(group, font: Theme.text(11, .semibold), color: Theme.textMuted))
                }
            }
            let row: NSButton = pistachio
                ? PistachioNoteRow(note.title, target: self, action: #selector(selectNote(_:)))
                : makePillButton("", style: .ghost, height: noteRowHeight(for: note), target: self, action: #selector(selectNote(_:)))
            row.identifier = NSUserInterfaceItemIdentifier(note.id.uuidString)
            let menu = NSMenu()
            menu.delegate = self
            let commands: [(String, Selector)] = note.deleted == nil
                ? [(note.pinned ? "Открепить" : "Закрепить", #selector(togglePin)), ("В корзину", #selector(deleteNote))]
                : [("Восстановить", #selector(restoreNote)), ("Удалить навсегда…", #selector(deleteNote))]
            for (title, selector) in commands {
                let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
                item.target = self
                item.representedObject = note.id
            }
            row.menu = menu
            row.setButtonType(.momentaryPushIn)
            row.alignment = .left
            row.font = Theme.text(12.5)
            row.cell?.wraps = true
            row.cell?.usesSingleLineMode = false
            row.cell?.lineBreakMode = .byWordWrapping
            updateNoteRow(row, note: note)
            row.translatesAutoresizingMaskIntoConstraints = false
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            rowButtons[note.id] = row
        }
        if notes.isEmpty {
            let message: NSTextField
            if !query.isEmpty { message = makeNote("Заметок по этому запросу нет") }
            else if filter == "trash" { message = makeNote("Корзина пуста") }
            else if filter == "pinned" { message = makeNote("Закреплённых заметок пока нет") }
            else { message = makeNote("В этой папке пока нет заметок") }
            list.addArrangedSubview(message)
            message.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        signature = fingerprint()
    }

    /// Вторая строка заметки: дата и начало текста. Одна и та же для отрисовки и расчёта высоты.
    private func detailText(for note: NoteDocument) -> String {
        let preview = note.text.components(separatedBy: .newlines).dropFirst().joined(separator: " ")
        let date = friendlyDate(note.deleted ?? note.modified)
        return preview.isEmpty ? date : date + "  " + String(preview.prefix(90))
    }

    /// Высота строки списка: длинный заголовок переносится, а не обрезается.
    /// Колонка списка фиксирована (250 pt), поэтому текст меряем по её ширине.
    private func noteRowHeight(for note: NoteDocument) -> CGFloat {
        let textWidth: CGFloat = 180
        func height(_ text: String, _ font: NSFont) -> CGFloat {
            let measured = NSAttributedString(string: text, attributes: [.font: font])
            return ceil(measured.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                                              options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        }
        let text = height(note.title, Theme.text(13, .semibold)) + height(detailText(for: note), Theme.text(11.5))
        return max(46, text + 14)
    }

    private func updateNoteRow(_ row: NSButton, note: NoteDocument) {
        let selected = selectedID == note.id
        if let row = row as? PistachioNoteRow { row.display(note, selected: selected); return }
        let date = friendlyDate(note.deleted ?? note.modified)
        let detail = detailText(for: note)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.firstLineHeadIndent = 8
        paragraph.headIndent = 8
        paragraph.tailIndent = -8
        let title = NSMutableAttributedString(string: note.title + "\n", attributes: [
            .font: Theme.text(13, .semibold), .foregroundColor: Theme.text, .paragraphStyle: paragraph,
        ])
        title.append(NSAttributedString(string: detail, attributes: [
            .font: Theme.text(11.5), .foregroundColor: Theme.textDim, .paragraphStyle: paragraph,
        ]))
        row.attributedTitle = title
        row.layer?.backgroundColor = (selected ? Theme.rowSelection : .clear).cgColor
        row.toolTip = note.title + " · " + date
        row.setAccessibilityLabel(note.title)
        row.setAccessibilityValue(selected ? "Выбрана" : nil)
    }
    static func searchDocuments(_ documents: [NoteDocument], for query: SearchContentQuery) -> [SearchHit] {
        let path = Localizer.shared.translate("Заметки")
        return documents.compactMap { note in
            guard note.deleted == nil, let match = query.match(in: note.text) else { return nil }
            return SearchHit(title: match.preview, path: path + " › " + note.title, symbol: "note.text",
                             target: .note(note.id, query: query.text), rank: match.rank + 1)
        }
    }

    func revealNote(id: UUID, query: String? = nil) {
        guard documents.contains(where: { $0.id == id && $0.deleted == nil }) else { return }
        filter = "all"
        search.stringValue = ""
        reloadFolders()
        rebuildList()
        open(id)
        window?.makeFirstResponder(editor)
        let text = editor.string
        if let query, let match = SearchContentQuery(query).range(in: text) {
            let range = NSRange(match, in: text)
            editor.setSelectedRange(range)
            editor.scrollRangeToVisible(range)
        } else if query == nil {
            let end = NSRange(location: (text as NSString).length, length: 0)
            editor.setSelectedRange(end)
            editor.scrollRangeToVisible(end)
        }
        if let row = rowButtons[id] { row.scrollToVisible(row.bounds) }
    }

    static func contentSearchCheck() -> Bool {
        let note = NoteDocument(text: "Заголовок\nПодробности\nпро встречу")
        let trash = NoteDocument(text: "Подробности про встречу", deleted: Date())
        let query = "подробности про встречу"
        let hits = searchDocuments([note, trash], for: SearchContentQuery(query))
        guard hits.count == 1, case .note(let id, _) = hits[0].target, id == note.id else { return false }
        let screen = NotesScreen()
        screen.demo = [note, trash]
        screen.revealNote(id: note.id, query: query)
        guard screen.selectedID == note.id,
              (screen.editor.string as NSString).substring(with: screen.editor.selectedRange()) == "Подробности\nпро встречу" else { return false }
        screen.revealNote(id: trash.id, query: query)
        return screen.selectedID == note.id
    }

    private func open(_ id: UUID?) {
        loading = true
        selectedID = id
        if demo == nil && !Monitor.isDemo {
            UserDefaults.standard.set(filter, forKey: "nora_notes_filter")
            UserDefaults.standard.set(id?.uuidString, forKey: "nora_notes_selection")
        }
        editor.undoManager?.removeAllActions()
        if let note = current {
            if let data = note.richText, let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil) {
                editor.textStorage?.setAttributedString(rich)
                editor.textStorage?.addAttribute(.foregroundColor, value: pistachio ? Pistachio.ink : Theme.text, range: NSRange(location: 0, length: rich.length))
            } else if pistachio {
                editor.textStorage?.setAttributedString(styledNote(note.text))
                if note.text.isEmpty { editor.typingAttributes = typedStyle(title: true) }
            } else {
                let text = NSMutableAttributedString(string: note.text, attributes: [.font: Theme.text(15), .foregroundColor: Theme.text])
                let first = (note.text as NSString).lineRange(for: NSRange(location: 0, length: 0))
                if text.length > 0 { text.addAttribute(.font, value: Theme.text(25, .semibold), range: first) }
                editor.textStorage?.setAttributedString(text)
            }
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            editor.scrollRangeToVisible(NSRange(location: 0, length: 0))
        } else { editor.string = "" }
        loading = false
        updateControls()
        for note in visible {
            if let button = rowButtons[note.id] { updateNoteRow(button, note: note) }
        }
    }
    private var readOnly: Bool { demo == nil && Monitor.shared.notesReadOnly }

    private func canChangeLibrary() -> Bool {
        guard readOnly else { return true }
        Monitor.shared.toast("Хранилище недоступно. Заметки открыты только для чтения.")
        return false
    }

    private func updateControls() {
        let editable = !readOnly && current != nil && current?.deleted == nil
        editor.isEditable = editable
        editor.isSelectable = current != nil
        inboxItem.isEnabled = editable
        inboxItem.title = current?.inbox == true ? "Разобрано · оставить в заметках" : "Во входящие"
        todoItem.isEnabled = editable && current?.text.isEmpty == false
        pin.isEnabled = editable
        pin.title = current?.pinned == true ? "Открепить" : "Закрепить"
        delete.isEnabled = !readOnly && current != nil
        restore.isEnabled = !readOnly
        delete.title = current?.deleted == nil ? "В корзину" : "Удалить навсегда…"
        restore.isHidden = current?.deleted == nil
        moveFolder.isEnabled = editable
        updateMoveFolderSelection()
        moveFolder.toolTip = current?.folder
        formatting.forEach { $0.isEnabled = editable }
        documentControls.forEach { $0.isEnabled = current != nil }
        formatBar?.isHidden = !editable
        empty.isHidden = current != nil
        stats.isHidden = current == nil && !readOnly
        if readOnly {
            stats.stringValue = "Только чтение"
            stats.toolTip = Monitor.shared.noteSaveError
            return
        }
        let text = editor.string
        if pistachio {
            stats.toolTip = "\(text.split(whereSeparator: { $0.isWhitespace }).count) слов · \(text.count) знаков"
            if current?.deleted != nil { stats.stringValue = "В корзине" }
            else if demo != nil || Monitor.isDemo { stats.stringValue = "Демо · без записи" }
            else if Monitor.shared.noteSaveError != nil { stats.stringValue = "Не удалось сохранить" }
            else if let date = current?.modified {
                stats.stringValue = Calendar.current.isDateInToday(date)
                    ? "Сохранено в " + PistachioDate.time(date) : "Сохранено " + PistachioDate.due(date)
            }
            return
        }
        stats.stringValue = "\(text.split(whereSeparator: { $0.isWhitespace }).count) слов · \(text.count) знаков"
            + (current?.deleted != nil ? " · В корзине" : (demo != nil || Monitor.isDemo ? " · Демо · без записи" : Monitor.shared.noteSaveError == nil ? " · Сохранено на этом Mac" : " · Не удалось сохранить"))
    }
    func textDidChange(_ notification: Notification) {
        guard !readOnly, !loading, let note = current, note.deleted == nil else { return }
        guard let rich = try? editor.attributedString().data(from: NSRange(location: 0, length: editor.textStorage?.length ?? 0),
                                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]) else {
            stats.stringValue = pistachio ? "Не удалось сохранить" : "Изменения не сохранены: не удалось записать форматирование."
            Monitor.shared.toast("Не удалось сохранить форматирование заметки.")
            return
        }
        if pistachio, editor.selectedRange().length == 0,
           editor.selectedRange().location == (editor.string as NSString).length,
           editor.string.last == "\n", editor.string.dropLast().firstIndex(of: "\n") == nil {
            editor.typingAttributes = typedStyle(title: false)
        }
        if demo != nil, let index = demo?.firstIndex(where: { $0.id == note.id }) {
            demo?[index].text = editor.string; demo?[index].richText = rich
        } else { Monitor.shared.updateNoteDocument(note.id, text: editor.string, richText: rich) }
        if let row = rowButtons[note.id], let current {
            updateNoteRow(row, note: current)
        }
        signature = fingerprint()
        updateControls()
    }
    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        guard fingerprint() != signature else { return }
        let old = selectedID
        let editedExternally = current?.text != editor.string
        reloadFolders()
        rebuildList()
        if !visible.contains(where: { $0.id == old }) { open(visible.first?.id) }
        else if editedExternally { open(old) }
        else { updateControls() }
    }
    func menuWillOpen(_ menu: NSMenu) {
        if let id = menu.items.first?.representedObject as? UUID, id != selectedID { open(id) }
    }
    @objc private func selectNote(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let id = UUID(uuidString: raw), id != selectedID else { return }
        open(id)
    }
    @objc private func searchChanged() { rebuildList(); if !visible.contains(where: { $0.id == selectedID }) { open(visible.first?.id) } }
    @objc private func folderChanged() {
        filter = folders.selectedItem?.representedObject as? String ?? "all"
        rebuildList(); open(visible.first?.id)
    }
    @objc func newNote() {
        guard canChangeLibrary() else { return }
        guard demo == nil else { return }
        Monitor.shared.addEmptyNote()
        guard let note = Monitor.shared.noteDocuments.first(where: { $0.deleted == nil }) else { return }
        if filter.hasPrefix("folder:") { Monitor.shared.setNoteFolder(note.id, folder: String(filter.dropFirst(7))) }
        else { filter = "all" }
        search.stringValue = ""
        reloadFolders(); rebuildList(); open(note.id)
        window?.makeFirstResponder(editor)
    }
    @objc private func newNoteFromTemplate(_ sender: NSMenuItem) {
        guard canChangeLibrary() else { return }
        guard demo == nil, let templateID = sender.representedObject as? String else { return }
        guard let id = Monitor.shared.addNote(text: NoteTemplates.text(for: templateID)) else { return }
        if filter.hasPrefix("folder:") { Monitor.shared.setNoteFolder(id, folder: String(filter.dropFirst(7))) }
        else { filter = "all" }
        search.stringValue = ""
        reloadFolders(); rebuildList(); open(id)
        window?.makeFirstResponder(editor)
    }
    @objc func dailyNote() {
        showDailyNote(template: false)
    }

    @objc private func dailyNoteWithTemplate() {
        showDailyNote(template: true)
    }

    private func showDailyNote(template: Bool) {
        guard demo == nil, let id = Monitor.shared.openDailyNote(template: template) else { return }
        revealNote(id: id)
    }

    static func dailyNoteCheck() -> Bool {
        let monitor = Monitor.shared
        let screen = NotesScreen()
        screen.dailyNoteWithTemplate()
        guard let id = screen.selectedID, let note = screen.current, note.dailyKey != nil,
              note.text.contains("Главное на сегодня"),
              screen.editor.selectedRange().location == (note.text as NSString).length else { return false }
        screen.dailyNote()
        guard screen.selectedID == id, screen.current?.text == note.text else { return false }
        guard monitor.answer(for: "Нора, открой заметку дня!") == "Открыла заметку дня.",
              monitor.handleTypedLocalCommand("Открой заметку дня по шаблону") else { return false }
        return monitor.noteDocuments.filter { $0.dailyKey != nil }.map(\.id) == [id]
    }

    @objc private func newFolder() {
        guard canChangeLibrary() else { return }
        let alert = NSAlert()
        alert.messageText = "Новая папка"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        field.placeholderString = "Название папки"
        alert.accessoryView = field
        alert.addButton(withTitle: "Создать"); alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else { Monitor.shared.toast("Введите название папки до 80 символов."); return }
        Monitor.shared.addNoteFolder(name)
        filter = "folder:" + name
        reloadFolders(); rebuildList(); open(visible.first?.id)
    }
    @objc private func importFile() { ReadingImport.file() }
    @objc private func importLink() { ReadingImport.link() }

    @objc private func newSmart() {
        guard canChangeLibrary() else { return }
        guard demo == nil else { return }
        let dialog = NSAlert()
        dialog.messageText = "Умная папка"
        dialog.informativeText = "Заметки с точным тегом или фразой попадут сюда автоматически. Оригиналы останутся на месте."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 32))
        field.placeholderString = "#проект или фраза"
        field.setAccessibilityLabel("Тег или фраза")
        dialog.accessoryView = field
        dialog.window.initialFirstResponder = field
        dialog.addButton(withTitle: "Создать")
        dialog.addButton(withTitle: "Отмена")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        guard let rule = SmartNoteFolder(field.stringValue),
              Monitor.shared.changeNoteLibrary({ $0.addSmart(rule) }) else {
            Monitor.shared.toast("Проверьте условие. Можно создать до 50 разных правил.")
            return
        }
        filter = "smart:" + rule.id.uuidString
        search.stringValue = ""
        reloadFolders()
        rebuildList()
        open(visible.first?.id)
    }

    @objc private func toggleInbox() {
        guard demo == nil, let note = current,
              Monitor.shared.changeNoteLibrary({ $0.setInbox(note.id, note.inbox != true) }) else { return }
        rebuildList()
        if !visible.contains(where: { $0.id == note.id }) { open(visible.first?.id) }
        else { updateControls() }
    }

    @objc private func todoFromNote() {
        guard demo == nil, let note = current, note.deleted == nil, !AppLock.shared.isLocked else { return }
        let result = Monitor.shared.savePlannedTask(note.title)
        Monitor.shared.toast(result)
    }

    @objc private func removeFolder() {
        guard canChangeLibrary() else { return }
        if filter.hasPrefix("smart:"), let id = UUID(uuidString: String(filter.dropFirst(6))) {
            guard Monitor.shared.changeNoteLibrary({ $0.removeSmart(id); return true }) else { return }
            filter = "all"
            reloadFolders()
            rebuildList()
            open(visible.first?.id)
            return
        }
        guard filter.hasPrefix("folder:") else { Monitor.shared.toast("Сначала выберите свою папку."); return }
        let name = String(filter.dropFirst(7))
        Monitor.shared.removeNoteFolder(name)
        filter = "all"
        reloadFolders(); rebuildList()
    }
    @objc private func moveNote() {
        guard canChangeLibrary() else { return }
        guard let id = selectedID else { return }
        let folder = moveFolder.selectedItem?.representedObject as? String ?? ""
        Monitor.shared.setNoteFolder(id, folder: folder.isEmpty ? nil : folder)
        rebuildList()
        if !visible.contains(where: { $0.id == id }) { open(visible.first?.id) }
    }
    @objc private func togglePin() {
        guard canChangeLibrary() else { return }
        guard let note = current else { return }
        Monitor.shared.setNotePinned(note.id, pinned: !note.pinned)
        rebuildList()
        if visible.contains(where: { $0.id == note.id }) { updateControls() }
        else { open(visible.first?.id) }
    }
    @objc private func deleteNote() {
        guard canChangeLibrary() else { return }
        guard let note = current, demo == nil else { return }
        if note.deleted != nil {
            let alert = NSAlert()
            alert.messageText = "Удалить заметку навсегда?"
            alert.informativeText = note.title + "\nВосстановить её из корзины будет нельзя."
            alert.addButton(withTitle: "Удалить"); alert.addButton(withTitle: "Отмена")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            Monitor.shared.permanentlyDeleteNote(note.id)
        } else if let index = Monitor.shared.noteDocuments.filter({ $0.deleted == nil }).firstIndex(where: { $0.id == note.id }) {
            Monitor.shared.removeNote(at: index)
        }
        rebuildList(); open(visible.first?.id)
    }
    @objc private func restoreNote() {
        guard canChangeLibrary() else { return }
        guard let id = selectedID else { return }
        Monitor.shared.restoreNote(id)
        rebuildList(); open(visible.first?.id)
    }
    @objc private func toPhone() {
        guard let current, current.deleted == nil else { return }
        let range = editor.selectedRange()
        let text = range.length > 0 ? (editor.string as NSString).substring(with: range) : current.text
        PhoneCard.shared.show("Заметка · QR-код", text)
    }

    @objc private func share(_ sender: NSButton) {
        guard current != nil else { return }
        NSSharingServicePicker(items: [editor.attributedString()]).show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    @objc private func exportMarkdownNote() {
        guard var note = current else { return }
        note.text = editor.string
        ExportKit.exportNote(note, attributed: nil, asPDF: false)
    }

    @objc private func exportPDFNote() {
        guard var note = current else { return }
        note.text = editor.string
        ExportKit.exportNote(note, attributed: editor.attributedString(), asPDF: true)
    }
    @objc private func bold() { toggleTrait(.boldFontMask) }
    @objc private func italic() { toggleTrait(.italicFontMask) }
    private func toggleTrait(_ trait: NSFontTraitMask) {
        guard editor.isEditable else { return }
        let range = editor.selectedRange()
        let manager = NSFontManager.shared
        let base = editor.typingAttributes[.font] as? NSFont ?? Theme.text(15)
        if range.length == 0 {
            editor.typingAttributes[.font] = manager.traits(of: base).contains(trait)
                ? manager.convert(base, toNotHaveTrait: trait) : manager.convert(base, toHaveTrait: trait)
        } else {
            let rich = NSMutableAttributedString(attributedString: editor.attributedString().attributedSubstring(from: range))
            let first = rich.attribute(.font, at: 0, effectiveRange: nil) as? NSFont ?? base
            let removing = manager.traits(of: first).contains(trait)
            rich.enumerateAttribute(.font, in: NSRange(location: 0, length: rich.length)) { value, span, _ in
                let font = value as? NSFont ?? base
                rich.addAttribute(.font, value: removing ? manager.convert(font, toNotHaveTrait: trait) : manager.convert(font, toHaveTrait: trait), range: span)
            }
            editor.insertText(rich, replacementRange: range)
            editor.setSelectedRange(range)
        }
        persistFormatting()
    }
    @objc private func underline() { editor.underline(nil); persistFormatting() }
    private func persistFormatting() {
        window?.makeFirstResponder(editor)
        textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    }
    @objc private func applyStyle(_ sender: NSMenuItem) {
        guard editor.isEditable else { return }
        let fonts = [Theme.text(25, .semibold), Theme.text(19, .semibold), Theme.text(15), Theme.mono(14)]
        let range = editor.selectedRange()
        if range.length == 0 { editor.typingAttributes[.font] = fonts[sender.tag] }
        else {
            let rich = NSMutableAttributedString(attributedString: editor.attributedString().attributedSubstring(from: range))
            rich.addAttribute(.font, value: fonts[sender.tag], range: NSRange(location: 0, length: rich.length))
            editor.insertText(rich, replacementRange: range)
            editor.setSelectedRange(range)
        }
        persistFormatting()
    }
    private func listPrefix(_ prefix: String, toggle: Bool = false) {
        guard editor.isEditable else { return }
        let text = editor.string as NSString
        let range = text.lineRange(for: editor.selectedRange())
        // Keep links, bold spans and attachments when adding a marker to several paragraphs.
        let original = editor.attributedString().attributedSubstring(from: range)
        let replacement = NSMutableAttributedString(string: "")
        let source = original.string as NSString
        var offset = 0, number = 1
        repeat {
            let span = source.lineRange(for: NSRange(location: offset, length: 0))
            let line = source.substring(with: span)
            let mark = prefix == "1. " ? "\(number). " : prefix
            var attributes = span.length == 0 ? editor.typingAttributes : original.attributes(at: offset, effectiveRange: nil)
            for key in [NSAttributedString.Key.link, .attachment, .underlineStyle] { attributes.removeValue(forKey: key) }
            let paragraph = NSMutableAttributedString(attributedString: original.attributedSubstring(from: span))
            if toggle && (line.hasPrefix("☐ ") || line.hasPrefix("☑ ")) {
                paragraph.replaceCharacters(in: NSRange(location: 0, length: 1), with: line.hasPrefix("☐ ") ? "☑" : "☐")
            } else if prefix == "▎ " && line.hasPrefix(prefix) {
                paragraph.deleteCharacters(in: NSRange(location: 0, length: 2))
            } else {
                paragraph.insert(NSAttributedString(string: mark, attributes: attributes), at: 0)
            }
            if pistachio { styleMarker(paragraph, range: NSRange(location: 0, length: paragraph.length)) }
            replacement.append(paragraph)
            number += 1
            offset = NSMaxRange(span)
        } while offset < source.length
        editor.insertText(replacement, replacementRange: range)
        let length = replacement.string.hasSuffix("\n") ? max(0, replacement.length - 1) : replacement.length
        let insertion = min(range.location + length, editor.attributedString().length)
        editor.setSelectedRange(NSRange(location: insertion, length: 0))
        window?.makeFirstResponder(editor)
    }
    @objc private func checklist() { listPrefix("☐ ", toggle: true) }
    @objc private func bullets() { listPrefix("• ") }
    @objc private func numbered() { listPrefix("1. ") }
    @objc private func table() {
        guard editor.isEditable else { return }
        let table = NSTextTable()
        table.numberOfColumns = 2
        let text = NSMutableAttributedString(string: "")
        for row in 0..<2 {
            for column in 0..<2 {
                let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setBorderColor(.separatorColor)
                block.setWidth(8, type: .absoluteValueType, for: .padding)
                let paragraph = NSMutableParagraphStyle()
                paragraph.textBlocks = [block]
                text.append(NSAttributedString(string: " \n", attributes: [.font: Theme.text(15), .paragraphStyle: paragraph]))
            }
        }
        editor.insertText(text, replacementRange: editor.selectedRange())
        persistFormatting()
    }
    @objc private func attach() {
        guard editor.isEditable else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "Изображения и файлы до 10 МБ каждый"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 10 * 1024 * 1024,
                  let wrapper = try? FileWrapper(url: url, options: .immediate) else {
                Monitor.shared.toast("Не удалось добавить файл: " + url.lastPathComponent); continue
            }
            let attachment = NSTextAttachment(fileWrapper: wrapper)
            editor.insertText(NSAttributedString(attachment: attachment), replacementRange: editor.selectedRange())
            editor.insertText("\n", replacementRange: editor.selectedRange())
        }
        persistFormatting()
    }
}

private extension NotesScreen {
    func buildPistachio() {
        preparePistachioPage()
        let more = PistachioButton("Действия с заметками", icon: "Ellipsis") { [weak self] button in
            self?.noteMenu(from: button).presentPistachio(from: button)
        }
        let add = PistachioButton("Новая заметка", icon: "Plus", kind: .primary) { [weak self] _ in self?.newNote() }
        addRow(PistachioHeader("Заметки", actions: [more, add]))
        list.spacing = 4
        configurePanelSearch(search, placeholder: "Поиск заметок", target: self, action: #selector(searchChanged))
        let commands: [(String, String, Selector)] = [
            ("Bold", "Полужирный", #selector(bold)), ("Italic", "Курсив", #selector(italic)),
            ("List", "Маркированный список", #selector(bullets)), ("Link2", "Вставить ссылку", #selector(insertLink)),
            ("TextQuote", "Цитата", #selector(quote))
        ]
        let toolbar = commands.map { symbol, label, action in
            let button = PistachioButton(label, icon: symbol)
            button.foreground = Pistachio.muted
            button.target = self
            button.action = action
            return button
        }
        formatting = toolbar
        addRow(PistachioNotesPanel(search: search, list: list, writing: editorScroll(), stats: stats, empty: empty, tools: toolbar))
    }

    func noteMenu(from anchor: NSButton) -> NSMenu {
        let menu = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let group = NSMenu(title: title)
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = group
            return group
        }
        let sections = submenu("Папки и корзина")
        for (i, section) in folders.itemArray.enumerated() {
            sections.pistachioAction(section.title, checked: i == folders.indexOfSelectedItem) { [weak self] in
                self?.folders.selectItem(at: i)
                self?.folderChanged()
            }
        }
        sections.addItem(.separator())
        sections.pistachioAction("Создать папку…") { [weak self] in self?.newFolder() }
        sections.pistachioAction("Умная папка по тегу или словам…") { [weak self] in self?.newSmart() }
        if filter.hasPrefix("smart:") || filter.hasPrefix("folder:") {
            sections.pistachioAction("Удалить выбранную папку…") { [weak self] in self?.removeFolder() }
        }
        let templates = submenu("Создать по шаблону")
        for template in NoteTemplates.all {
            let item = templates.addItem(withTitle: template.title, action: #selector(newNoteFromTemplate(_:)), keyEquivalent: "")
            item.representedObject = template.id
            item.target = self
        }
        templates.pistachioAction("Заметка дня по шаблону") { [weak self] in self?.dailyNoteWithTemplate() }
        menu.pistachioAction("Заметка дня") { [weak self] in self?.dailyNote() }
        menu.pistachioAction("Конспект из PDF или текста…") { [weak self] in self?.importFile() }
        menu.pistachioAction("Конспект по ссылке…") { [weak self] in self?.importLink() }
        guard let note = current else { return menu }
        menu.addItem(.separator())
        if note.deleted == nil {
            menu.pistachioAction(pin.title) { [weak self] in self?.togglePin() }
            menu.pistachioAction(inboxItem.title) { [weak self] in self?.toggleInbox() }
            if !note.text.isEmpty { menu.pistachioAction("Создать задачу по заголовку") { [weak self] in self?.todoFromNote() } }
            let destinations = submenu("Переместить в папку")
            for (i, folder) in moveFolder.itemArray.enumerated() {
                destinations.pistachioAction(folder.title, checked: i == moveFolder.indexOfSelectedItem) { [weak self] in
                    self?.moveFolder.selectItem(at: i)
                    self?.moveNote()
                }
            }
            let styles = submenu("Формат текста")
            for (i, value) in ["Заголовок", "Подзаголовок", "Обычный текст", "Моноширинный"].enumerated() {
                let option = styles.addItem(withTitle: value, action: #selector(applyStyle(_:)), keyEquivalent: "")
                option.tag = i
                option.target = self
            }
            styles.pistachioAction("Подчеркнуть") { [weak self] in self?.underline() }
            styles.pistachioAction("Нумерованный список") { [weak self] in self?.numbered() }
            styles.pistachioAction("Чек-лист") { [weak self] in self?.checklist() }
            styles.pistachioAction("Таблица") { [weak self] in self?.table() }
            menu.pistachioAction("Прикрепить файл…") { [weak self] in self?.attach() }
            menu.pistachioAction("На телефон через QR-код…") { [weak self] in self?.toPhone() }
        } else {
            menu.pistachioAction("Восстановить") { [weak self] in self?.restoreNote() }
        }
        menu.pistachioAction("Поделиться…") { [weak self, weak anchor] in if let anchor { self?.share(anchor) } }
        menu.pistachioAction("Экспорт в Markdown…") { [weak self] in self?.exportMarkdownNote() }
        menu.pistachioAction("Экспорт в PDF…") { [weak self] in self?.exportPDFNote() }
        menu.addItem(.separator())
        menu.pistachioAction(delete.title) { [weak self] in self?.deleteNote() }
        return menu
    }

    @objc func quote() { listPrefix("▎ ") }

    @objc func insertLink() {
        guard editor.isEditable else { return }
        guard let note = current, note.deleted == nil, !AppLock.shared.isLocked, let window else { return }
        let range = editor.selectedRange()
        let prompt = NSAlert()
        prompt.messageText = "Вставить ссылку"
        let urlField = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 27))
        urlField.placeholderString = "https://…"
        urlField.setAccessibilityLabel("Адрес страницы")
        prompt.accessoryView = urlField
        prompt.window.initialFirstResponder = urlField
        prompt.addButton(withTitle: "Вставить")
        prompt.addButton(withTitle: "Отмена")
        prompt.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn, !AppLock.shared.isLocked,
                  self.current == note, NSMaxRange(range) <= self.editor.attributedString().length else { return }
            let address = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.host?.isEmpty == false else {
                Monitor.shared.toast("Введите ссылку с https:// или http://")
                return
            }
            let rich = range.length > 0
                ? NSMutableAttributedString(attributedString: self.editor.attributedString().attributedSubstring(from: range))
                : NSMutableAttributedString(string: address, attributes: self.editor.typingAttributes)
            let span = NSRange(location: 0, length: rich.length)
            rich.addAttribute(.link, value: url, range: span)
            self.editor.insertText(rich, replacementRange: range)
            self.editor.typingAttributes.removeValue(forKey: .link)
            self.persistFormatting()
        }
    }

    func typedStyle(title: Bool) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        paragraph.paragraphSpacing = title ? 10 : 4
        return [.font: Pistachio.font(title ? 32 : 17, title ? .bold : .regular),
                .foregroundColor: Pistachio.ink, .paragraphStyle: paragraph]
    }

    func styleMarker(_ text: NSMutableAttributedString, range: NSRange) {
        guard range.length > 0 else { return }
        let line = (text.string as NSString).substring(with: range)
        let check = line.hasPrefix("☐ ") || line.hasPrefix("☑ ")
        guard check || line.hasPrefix("▎ ") else { return }
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = check ? 13 : 7
        style.lineSpacing = 4
        style.headIndent = check ? 31 : 23
        text.addAttribute(.paragraphStyle, value: style, range: range)
        if check {
            let mark = NSRange(location: range.location, length: 1)
            text.addAttribute(.font, value: NSFont.systemFont(ofSize: 20), range: mark)
            text.addAttribute(.kern, value: 5, range: mark)
        }
    }

    func styledNote(_ plain: String) -> NSAttributedString {
        let text = NSMutableAttributedString(string: plain, attributes: typedStyle(title: false))
        let value = plain as NSString
        guard value.length > 0 else { return text }
        let first = value.lineRange(for: NSRange(location: 0, length: 0))
        text.addAttributes(typedStyle(title: true), range: first)
        if NSMaxRange(first) < text.length {
            let second = value.lineRange(for: NSRange(location: NSMaxRange(first), length: 0))
            let line = value.substring(with: second)
            if !["☐", "☑", "•", "▎"].contains(where: line.hasPrefix), line.count < 90 {
                text.addAttribute(.foregroundColor, value: Pistachio.muted, range: second)
            }
        }
        var offset = NSMaxRange(first)
        while offset < text.length {
            let span = value.lineRange(for: NSRange(location: offset, length: 0))
            let line = value.substring(with: span).trimmingCharacters(in: .whitespacesAndNewlines)
            styleMarker(text, range: span)
            let next = NSMaxRange(span)
            if !line.isEmpty, line.count < 64, offset > 1, next + 1 < text.length,
               value.character(at: offset - 2) == 10, value.character(at: next) == 10,
               [0x2610, 0x2611, 0x258E].contains(value.character(at: next + 1)) {
                text.addAttribute(.font, value: Pistachio.font(20, .bold), range: span)
            }
            offset = next
        }
        return text
    }
}

extension NotesScreen {
    static func pistachioPreviewCheck() -> Bool {
        guard Monitor.isDemo, InterfaceLayout.active == .pistachio else { return false }
        let notes = NotesScreen()
        notes.newNote()
        guard notes.stats.stringValue == "Демо · без записи", let id = notes.current?.id, notes.editor.isEditable, notes.editor.string.isEmpty else { return false }
        let initial = "Макет 🟢\nПозвонить\nЦитата"
        notes.editor.textStorage?.setAttributedString(notes.styledNote(initial))
        notes.textDidChange(Notification(name: NSText.didChangeNotification, object: notes.editor))
        func select(_ word: String) {
            notes.editor.setSelectedRange((notes.editor.string as NSString).range(of: word))
        }
        select("Позвонить")
        notes.checklist()
        guard notes.current?.text.contains("☐ Позвонить") == true else { return false }
        select("Позвонить")
        notes.checklist()
        select("Цитата")
        notes.quote()
        guard let rich = notes.current?.richText, !rich.isEmpty else { return false }
        notes.open(nil)
        notes.open(id)
        guard notes.editor.string == "Макет 🟢\n☑ Позвонить\n▎ Цитата" else { return false }
        notes.togglePin()
        notes.search.stringValue = "Позвонить"
        notes.searchChanged()
        guard notes.selectedID == id, notes.current?.pinned == true, notes.visible.first?.id == id else { return false }
        notes.deleteNote()
        guard !notes.visible.contains(where: { $0.id == id }) else { return false }
        notes.filter = "trash"
        notes.rebuildList()
        notes.open(id)
        guard notes.current?.deleted != nil, !notes.editor.isEditable else { return false }
        notes.restoreNote()
        notes.filter = "all"
        notes.rebuildList()
        notes.open(id)
        return notes.current?.deleted == nil && notes.editor.isEditable && notes.current?.richText == rich
            && notes.editor.string.contains("☑ Позвонить")
    }
}
