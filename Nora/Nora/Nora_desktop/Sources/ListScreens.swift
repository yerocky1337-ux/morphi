import AppKit

// MARK: - Дела

/// «Дела» как журнал работ: слева списки со счётчиками, справа строки
/// с квадратными отметками, сроком и важностью. Ввод — одна строка в панели,
/// без выпадающих меню: срок и важность ставятся ссылками.
final class TodosScreen: ScreenView {

    private enum Filter: String, CaseIterable {
        case inbox, today, overdue, upcoming, important, done

        var title: String {
            switch self {
            case .inbox: return "Входящие"
            case .today: return "Сегодня"
            case .overdue: return "Просрочено"
            case .upcoming: return "Предстоящие"
            case .important: return "Важное"
            case .done: return "Выполнено"
            }
        }

        var symbol: String {
            switch self {
            case .inbox: return "tray"
            case .today: return "sun.max"
            case .overdue: return "clock.badge.exclamationmark"
            case .upcoming: return "calendar"
            case .important: return "flag"
            case .done: return "checkmark.circle"
            }
        }

        var emptyNote: String {
            switch self {
            case .inbox: return "Всё сделано. Запишите новое дело строкой выше."
            case .today: return "На сегодня дел нет."
            case .overdue: return "Просроченных дел нет."
            case .upcoming: return "Дел со сроком впереди нет."
            case .important: return "Важных дел нет."
            case .done: return "Здесь появятся закрытые дела."
            }
        }

        func matches(_ item: Monitor.TodoItem) -> Bool {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
            switch self {
            case .inbox: return !item.done
            case .today: return !item.done && (item.due.map { $0 >= today && $0 < tomorrow } ?? false)
            case .overdue: return !item.done && (item.due.map { $0 < today } ?? false)
            case .upcoming: return !item.done && (item.due.map { $0 >= tomorrow } ?? false)
            case .important: return !item.done && item.priority == 2
            case .done: return item.done
            }
        }
    }

    private var taskPage: PistachioTasks?
    private var filter = Filter(rawValue: UserDefaults.standard.string(forKey: "nora_todos_filter") ?? "") ?? .inbox
    private var sidebarItems: [Filter: (row: PlanningRow, title: NSTextField, count: NSTextField)] = [:]
    private let progress = InstrumentMeter()
    private let progressLabel = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint)

    private let headerTitle = makeLabel("", font: Theme.text(20, .semibold), color: Instrument.ink)
    private let headerCount = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)

    private let quickInput = InputRow(placeholder: "Новое дело")
    private let importantLink = InstrumentLink("Важно", font: Theme.text(11, .medium),
                                               color: Instrument.inkFaint, alignment: .right)
    private var important = false
    private var dueSelection = 0
    private var customDue: Date?
    private var dueLinks: [(link: InstrumentLink, value: Int)] = []
    private var dateLink: InstrumentLink?

    private let list = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let emptyState = EmptyStateView(symbol: "checklist", title: "Пока нет дел", note: "")
    private var selectedID = UserDefaults.standard.string(forKey: "nora_todos_selected")
    private var signature = ""

    init() {
        super.init(title: "Дела", subtitle: "Ваши планы и приоритеты", symbol: "checklist", useScaffold: true)
        if InterfaceLayout.active == .pistachio {
            preparePistachioPage()
            let page = PistachioTasks(frame: .zero)
            taskPage = page
            addRow(page.header())
            addRow(page)
            configureScaffoldAction(title: "Новая задача", symbol: "plus") { [weak page] in page?.create() }
            return
        }
        configureScaffoldAction(title: "Новое дело", symbol: "plus") { [weak self] in
            guard let self else { return }
            let field = self.quickInput.field
            field.scrollToVisible(field.bounds)
            self.window?.makeFirstResponder(field)
        }

        let main = buildMain()
        main.heightAnchor.constraint(greaterThanOrEqualToConstant: 460).isActive = true
        fillsWindowHeight = true
        addColumns(left: buildSidebar(), leftWidth: 236, right: main, resizeKey: "todos")
        applyFilterDefaults()
        render(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildSidebar() -> NSView {
        let plate = makePanel(radius: NoraUI.Radius.panel)
        let column = NSStackView.vertical(spacing: 2, alignment: .leading)
        plate.addSubview(column)
        column.pin(to: plate, insets: NSEdgeInsets(top: 18, left: 12, bottom: 16, right: 12))

        let head = makeLabel("Списки", font: DesignSystem.Text.heading.font)
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(6, after: head)

        for item in Filter.allCases {
            let row = PlanningRow(inset: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
            let title = makeLabel(item.title, font: Theme.text(13), color: Instrument.inkDim)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let count = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
            count.widthAnchor.constraint(equalToConstant: 28).isActive = true
            row.setAccessibilityLabel(item.title)
            let icon = makeSymbol(item.symbol, size: 12, color: Theme.textDim)
            icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
            icon.setAccessibilityElement(false)
            row.content.addArrangedSubview(icon)
            row.content.addArrangedSubview(title)
            row.content.addArrangedSubview(count)
            row.onTap = { [weak self] in self?.select(item) }
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            sidebarItems[item] = (row, title, count)
        }

        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(flex)

        let rule = Instrument.ruleView(color: Instrument.ruleSoft)
        column.addArrangedSubview(rule)
        rule.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(10, after: rule)
        column.addArrangedSubview(progressLabel)
        column.addArrangedSubview(progress)
        progress.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        progress.tint = Instrument.inkDim
        return plate
    }

    private func buildMain() -> NSView {
        let plate = makePanel(radius: NoraUI.Radius.panel)
        let column = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, _) = makePanelScroll(column, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        plate.addSubview(scroll)
        scroll.pin(to: plate)

        let head = NSStackView.horizontal(spacing: 10)
        head.alignment = .centerY
        headerTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        headerTitle.setContentHuggingPriority(.defaultLow, for: .horizontal)
        head.addArrangedSubview(headerTitle)
        head.addArrangedSubview(headerCount)
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(8, after: head)

        let composer = buildComposer()
        column.addArrangedSubview(composer)
        composer.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(NoraUI.Space.control, after: composer)

        column.addArrangedSubview(list)
        list.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        column.addArrangedSubview(emptyState)
        emptyState.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let tail = NSView()
        tail.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(tail)
        return plate
    }

    private func buildComposer() -> NSView {
        let well = makePanel(radius: NoraUI.Radius.card, fill: Theme.cardStrong)
        let content = NSStackView.vertical(spacing: 8, alignment: .leading)
        well.addSubview(content)
        content.pin(to: well, insets: NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))

        quickInput.onSubmit = { [weak self] in self?.addTodo($0) }
        content.addArrangedSubview(quickInput)
        quickInput.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let rule = Instrument.ruleView(color: Instrument.ruleSoft)
        content.addArrangedSubview(rule)
        rule.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let due = FlowLayoutView()
        due.spacing = 10
        var dueControls: [NSView] = [makeLabel("Срок", font: DesignSystem.Text.caption.font, color: Theme.textDim)]
        for (value, title) in [(0, "Без срока"), (1, "Сегодня"), (2, "Завтра"), (3, "Через неделю")] {
            let link = InstrumentLink(title, font: Theme.text(11, .medium), color: Instrument.inkFaint)
            link.onTap = { [weak self] in
                self?.dueSelection = value
                self?.refreshDueLinks()
            }
            dueControls.append(link)
            dueLinks.append((link, value))
        }
        let date = InstrumentLink("Выбрать дату", font: Theme.text(11, .medium), color: Instrument.inkFaint)
        date.onTap = { [weak self, weak due, weak date] in
            guard let self, let date else { return }
            DatePopover.show(relativeTo: date, initial: self.customDue ?? Date().addingTimeInterval(3600)) { picked in
                self.customDue = picked
                self.dueSelection = 4
                date.setTitle(friendlyDate(picked))
                due?.needsLayout = true
                self.refreshDueLinks()
            }
        }
        dateLink = date
        dueControls.append(date)

        importantLink.onTap = { [weak self] in
            guard let self else { return }
            self.important.toggle()
            self.refreshDueLinks()
        }
        dueControls.append(importantLink)
        due.setViews(dueControls)
        content.addArrangedSubview(due)
        due.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        refreshDueLinks()
        return well
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if let taskPage { taskPage.refresh(monitor); return }
        if makeSignature(monitor) != signature { render(monitor) }
    }

    private func makeSignature(_ monitor: Monitor) -> String {
        let now = Date()
        let rows = monitor.todos.map { item in
            "\(item.id)|\(item.text)|\(item.done)|\(item.priority)|\(item.due?.timeIntervalSince1970 ?? 0)|\(item.due.map { $0 < now } ?? false)"
        }
        return rows.joined(separator: "\n") + "|\(filter.rawValue)|\(Calendar.current.startOfDay(for: now))"
    }

    private func render(_ monitor: Monitor) {
        signature = makeSignature(monitor)
        let focusedID = (window?.firstResponder as? PlanningRow)?.identifier

        for (item, tile) in sidebarItems {
            let on = item == filter
            tile.row.isSelected = on
            tile.row.setAccessibilitySelected(on)
            tile.title.textColor = on ? Instrument.ink : Instrument.inkDim
            tile.count.stringValue = "\(monitor.todos.filter { item.matches($0) }.count)"
            tile.row.setAccessibilityValue(tile.count.stringValue)
            tile.count.textColor = on ? Instrument.amber : Instrument.inkFaint
        }
        let done = monitor.todos.filter { $0.done }.count
        progress.set(monitor.todos.isEmpty ? 0 : Double(done) / Double(monitor.todos.count))
        progress.tint = done == monitor.todos.count && !monitor.todos.isEmpty ? Instrument.green : Instrument.amber
        progressLabel.stringValue = monitor.todos.isEmpty ? "Дел пока нет" : "Сделано \(done) из \(monitor.todos.count)"

        headerTitle.attributedStringValue = NSAttributedString(string: filter.title, attributes: [
            .font: Theme.text(20, .semibold),
            .foregroundColor: Instrument.ink,
        ])
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let visible = monitor.todos.filter(filter.matches)
        headerCount.stringValue = tasksCount(visible.count)
        emptyState.isHidden = !visible.isEmpty
        emptyState.setText("Пока нет дел", note: filter.emptyNote)

        if filter == .inbox {
            let dated: [(Filter, String)] = [(.overdue, "Просрочено"), (.today, "Сегодня"), (.upcoming, "Дальше")]
            for (bucket, title) in dated {
                let rows = visible.filter(bucket.matches)
                if !rows.isEmpty {
                    addSectionHeader(title)
                    rows.forEach { addRow(item: $0) }
                }
            }
            let unscheduled = visible.filter { $0.due == nil }
            if !unscheduled.isEmpty {
                addSectionHeader("Без срока")
                unscheduled.forEach { addRow(item: $0) }
            }
        } else if filter == .upcoming {
            // Предстоящие — по дням, как в планировщиках.
            var lastDay: Date?
            let sorted = visible.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            for entry in sorted {
                let day = Calendar.current.startOfDay(for: entry.due ?? Date())
                if day != lastDay {
                    lastDay = day
                    addSectionHeader(friendlyDate(day, withTime: false))
                }
                addRow(item: entry)
            }
        } else {
            for entry in visible { addRow(item: entry) }
        }
        if let focusedID, let row = list.arrangedSubviews.first(where: { $0.identifier == focusedID }) {
            window?.makeFirstResponder(row)
        }
    }

    private func addSectionHeader(_ text: String) {
        let header = NSStackView.vertical(spacing: 5, alignment: .leading)
        header.edgeInsets = NSEdgeInsets(top: list.arrangedSubviews.isEmpty ? 2 : 14, left: 2, bottom: 4, right: 2)
        header.addArrangedSubview(makeLabel(text, font: DesignSystem.Text.heading.font, color: Theme.text))
        header.addArrangedSubview(Instrument.ruleView(color: Instrument.ruleSoft))
        list.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }

    func revealTodo(_ id: String) -> NSView? {
        if let taskPage { return taskPage.reveal(id) }
        guard let item = Monitor.shared.todos.first(where: { $0.id == id }) else { return nil }
        if !filter.matches(item) { select(item.done ? .done : .inbox) }
        selectTodo(id)
        render(Monitor.shared)
        return list.arrangedSubviews.first { $0.identifier?.rawValue == id }
    }

    private func addRow(item: Monitor.TodoItem) {
        let row = PlanningRow(inset: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        row.identifier = NSUserInterfaceItemIdentifier(item.id)
        row.setAccessibilityLabel(item.text)
        row.isSelected = selectedID == item.id
        row.setAccessibilitySelected(row.isSelected)
        row.onTap = { [weak self] in self?.selectTodo(item.id) }
        let check = InstrumentCheck(on: item.done, title: item.text)
        check.tint = Instrument.amber
        check.onTap = { [weak self] in self?.toggle(item.id) }

        let color = item.done ? Instrument.inkFaint : (item.priority == 2 ? Instrument.ink : Instrument.inkDim)
        let title = makeFlowLabel(item.text, font: Theme.text(14), color: color, lines: 3)
        title.toolTip = item.text
        if item.done {
            let styledTitle = NSMutableAttributedString(attributedString: title.attributedStringValue)
            styledTitle.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
                                     range: NSRange(location: 0, length: styledTitle.length))
            title.attributedStringValue = styledTitle
        }
        let text = NSStackView.vertical(spacing: 3, alignment: .leading)
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        text.addArrangedSubview(title)
        title.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true

        if !item.done {
            var details: [String] = []
            let due = item.due
            let late = due.map { $0 < Date() } ?? false
            if let badge = TodoBadgeFormatter.format(
                priority: item.priority,
                repeatRule: item.repeatRule,
                project: item.project
            ) {
                details.append(badge)
            }
            if late { details.append("просрочено") }
            if let due { details.append(friendlyDate(due)) }
            if !details.isEmpty {
                let meta = makeFlowLabel(details.joined(separator: " · "), font: Theme.text(11),
                                         color: late || item.priority == 2 ? Instrument.amber : Instrument.inkFaint, lines: 2)
                text.addArrangedSubview(meta)
                meta.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
            }
        }

        let remove = InstrumentLink("×", font: Theme.text(14), color: Instrument.inkFaint, alignment: .center)
        remove.toolTip = "Удалить дело «"+item.text+"»"
        remove.onTap = { [weak self] in
            self?.remove(item.id)
        }
        remove.widthAnchor.constraint(equalToConstant: DesignSystem.minimumTarget).isActive = true
        remove.heightAnchor.constraint(equalToConstant: DesignSystem.minimumTarget).isActive = true

        for view in [check, text, remove] as [NSView] { row.content.addArrangedSubview(view) }
        row.menuProvider = { [weak self] in self?.menu(for: item) }
        row.onDelete = { [weak self] in self?.remove(item.id) }
        row.onDoubleTap = { [weak self] in self?.toggle(item.id) }
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }

    private func tasksCount(_ n: Int) -> String {
        let word = n % 10 == 1 && n % 100 != 11 ? "дело"
            : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? "дела" : "дел")
        return "\(n) \(word)"
    }

    // MARK: Действия

    private func refreshDueLinks() {
        for entry in dueLinks {
            let on = entry.value == dueSelection
            entry.link.setAccessibilitySelected(on)
            entry.link.setColor(on ? Instrument.amber : Instrument.inkFaint)
        }
        let custom = dueSelection == 4
        dateLink?.setAccessibilitySelected(custom)
        importantLink.setAccessibilityValue(important ? "Включено" : "Выключено")
        dateLink?.setColor(custom ? Instrument.amber : Instrument.inkFaint)
        importantLink.setTitle(important ? "✓ Важно" : "Важно")
        importantLink.setColor(important ? Instrument.amber : Instrument.inkFaint)
    }

    private func select(_ item: Filter) {
        guard item != filter else { return }
        filter = item
        UserDefaults.standard.set(item.rawValue, forKey: "nora_todos_filter")
        applyFilterDefaults()
        render(Monitor.shared)
    }

    /// Новое дело в «Сегодня» сразу получает срок «сегодня», в «Важном» — высокую важность.
    private func applyFilterDefaults() {
        dueSelection = filter == .today ? 1 : (filter == .upcoming ? 2 : 0)
        important = filter == .important
        refreshDueLinks()
    }

    private func chosenDue() -> Date? {
        let calendar = Calendar.current
        switch dueSelection {
        case 1: return endOfDay(Date())
        case 2: return calendar.date(byAdding: .day, value: 1, to: Date()).map(endOfDay)
        case 3: return calendar.date(byAdding: .day, value: 7, to: Date()).map(endOfDay)
        case 4: return customDue
        default: return nil
        }
    }

    private func addTodo(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Monitor.shared.addTodo(text, due: chosenDue(), priority: important ? 2 : 0)
        Motion.press(quickInput)
        render(Monitor.shared)
        window?.makeFirstResponder(quickInput.field)
    }

    private func selectTodo(_ id: String) {
        selectedID = id
        UserDefaults.standard.set(id, forKey: "nora_todos_selected")
        for case let row as PlanningRow in list.arrangedSubviews {
            row.isSelected = row.identifier?.rawValue == id
            row.setAccessibilitySelected(row.isSelected)
        }
    }

    private func menu(for item: Monitor.TodoItem) -> NSMenu {
        let menu = NSMenu()
        let toggle = menu.addItem(withTitle: item.done ? "Вернуть в работу" : "Отметить выполненным",
                                  action: #selector(toggleFromMenu(_:)), keyEquivalent: "")
        let remove = menu.addItem(withTitle: "Удалить дело", action: #selector(removeFromMenu(_:)), keyEquivalent: "")
        for action in [toggle, remove] {
            action.target = self
            action.representedObject = item.id
        }
        return menu
    }

    @objc private func toggleFromMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { toggle(id) }
    }

    @objc private func removeFromMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { remove(id) }
    }

    private func remove(_ id: String) {
        guard let index = Monitor.shared.todos.firstIndex(where: { $0.id == id }) else { return }
        Monitor.shared.removeTodo(index)
        render(Monitor.shared)
    }

    private func toggle(_ id: String) {
        guard let index = Monitor.shared.todos.firstIndex(where: { $0.id == id }) else { return }
        Monitor.shared.toggleTodo(index, done: !Monitor.shared.todos[index].done)
        render(Monitor.shared)
    }
}

// MARK: - Покупки

/// «Покупки» как список на складе: шапка со счётчиком и поиском, строка
/// «новый товар», квадратные отметки и отдельная секция купленного.
final class ShoppingScreen: ScreenView {

    private enum Aisle: String, CaseIterable {
        case produce = "Овощи и фрукты"
        case dairy = "Молочные продукты и яйца"
        case bakery = "Хлеб и выпечка"
        case proteins = "Мясо и рыба"
        case pantry = "Бакалея"
        case drinks = "Напитки"
        case household = "Для дома"
        case other = "Другое"

        static func of(_ raw: String) -> Self {
            let name = raw.lowercased()
            let matches: [(Self, [String])] = [
                (.produce, ["яблок", "банан", "томат", "помидор", "огур", "морков", "картоф", "лук", "капуст", "перец", "апельсин", "лимон", "груш", "авокадо", "зелень"]),
                (.dairy, ["молок", "сыр", "кефир", "сметан", "йогурт", "творог", "сливк", "яйц"]),
                (.bakery, ["хлеб", "булк", "батон", "багет", "лаваш", "круассан"]),
                (.proteins, ["куриц", "филе", "индейк", "мясо", "рыб", "лосос", "тунец", "говядин", "свинин", "фарш"]),
                (.pantry, ["рис", "круп", "греч", "мука", "макарон", "сахар", "соль", "масло", "паст", "соус"]),
                (.drinks, ["вода", "чай", "кофе", "сок", "лимонад", "компот"]),
                (.household, ["мыло", "салфет", "бумага", "губк", "порошок", "шампун", "пакет", "моющ"]),
            ]
            let words = name.split { !$0.isLetter }
            return matches.first { _, prefixes in
                words.contains { word in prefixes.contains { word.hasPrefix($0) } }
            }?.0 ?? .other
        }
    }

    private static let quantityExpression = try? NSRegularExpression(
        pattern: #"(?i)^(.+?)\s+(×\s*\d+(?:[.,]\d+)?|\d+(?:[.,]\d+)?\s*(?:шт\.?|кг|г|мл|л|уп\.?))$"#
    )

    private static func splitQuantity(_ text: String) -> (name: String, quantity: String?) {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = quantityExpression?.firstMatch(in: text, range: range),
              let name = Range(match.range(at: 1), in: text), let amount = Range(match.range(at: 2), in: text)
        else { return (text, nil) }
        return (String(text[name]), String(text[amount]))
    }

    private let countLabel = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
    private let subtitleLabel = makeLabel("", font: Theme.text(12), color: Instrument.inkFaint)
    private let progress = InstrumentMeter()
    private let quickInput = InputRow(placeholder: "Добавьте товар, например молоко 2 л")
    private let search = NSSearchField()
    private let pendingList = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let boughtHeader = NSStackView.horizontal(spacing: 12)
    private let boughtTitle = Instrument.capsLabel("куплено", color: Instrument.inkFaint)
    private let boughtToggle = InstrumentLink("скрыть", font: Theme.text(11, .medium), color: Instrument.inkFaint)
    private let clearLink = InstrumentLink("убрать", font: Theme.text(11, .medium), color: Instrument.inkFaint)
    private let boughtList = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let emptyState = NSStackView.vertical(spacing: 10, alignment: .leading)
    private var query = ""
    private var showBought = UserDefaults.standard.object(forKey: "nora_shop_show_bought") as? Bool ?? true
    private var signature = ""

    init() {
        super.init(title: "Покупки", subtitle: "Всё необходимое в одном списке", symbol: "cart", useScaffold: true)
        configureScaffoldAction(title: "Новый товар", symbol: "plus") { [weak self] in
            guard let self else { return }
            let field = self.quickInput.field
            field.scrollToVisible(field.bounds)
            self.window?.makeFirstResponder(field)
        }

        let plate = makePanel(radius: NoraUI.Radius.panel)
        let column = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, _) = makePanelScroll(column, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        plate.addSubview(scroll)
        scroll.pin(to: plate)

        let head = NSStackView.horizontal(spacing: 10)
        head.alignment = .centerY
        head.addArrangedSubview(Instrument.capsLabel("список покупок"))
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Instrument.ruleSoft.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        line.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        line.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        head.addArrangedSubview(line)
        head.addArrangedSubview(countLabel)
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(8, after: head)
        let shared = makePillButton("Общие списки", symbol: "person.2", height: DesignSystem.workspaceTarget,
                                    target: self, action: #selector(openSharedShopping))
        column.addArrangedSubview(shared)
        column.setCustomSpacing(8, after: shared)

        let tools = NSStackView.horizontal(spacing: 14)
        tools.alignment = .centerY
        tools.addArrangedSubview(subtitleLabel)
        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        tools.addArrangedSubview(flex)
        configurePanelSearch(search, placeholder: "Поиск по списку", target: self, action: #selector(searchChanged))
        let searchWidth = search.widthAnchor.constraint(equalToConstant: 196)
        searchWidth.priority = .defaultHigh
        searchWidth.isActive = true
        tools.addArrangedSubview(search)
        column.addArrangedSubview(tools)
        tools.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(8, after: tools)

        progress.tint = Instrument.amber
        column.addArrangedSubview(progress)
        progress.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(12, after: progress)

        let strong = Instrument.ruleView(color: Instrument.ruleStrong)
        column.addArrangedSubview(strong)
        strong.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(10, after: strong)

        column.addArrangedSubview(buildComposer())
        column.setCustomSpacing(10, after: column.arrangedSubviews.last!)

        column.addArrangedSubview(pendingList)
        pendingList.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        emptyState.edgeInsets = NSEdgeInsets(top: 28, left: 8, bottom: 28, right: 8)
        emptyState.addArrangedSubview(makeSymbol("basket", size: 30, weight: .regular, color: Theme.accent))
        emptyState.addArrangedSubview(makeLabel("Список покупок пуст", font: Theme.text(19, .semibold), color: Theme.text))
        emptyState.addArrangedSubview(makeLabel("Голосом: «Нора, купить молоко». Или впишите в строку выше.",
                                                font: Theme.text(13), color: Instrument.inkFaint))
        for case let label as NSTextField in emptyState.arrangedSubviews {
            label.lineBreakMode = .byWordWrapping
            label.maximumNumberOfLines = 3
            label.widthAnchor.constraint(equalTo: emptyState.widthAnchor, constant: -16).isActive = true
        }
        column.addArrangedSubview(emptyState)
        emptyState.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        boughtHeader.alignment = .centerY
        boughtHeader.addArrangedSubview(boughtTitle)
        boughtToggle.onTap = { [weak self] in self?.toggleBought() }
        boughtHeader.addArrangedSubview(boughtToggle)
        let gap = NSView()
        gap.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        boughtHeader.addArrangedSubview(gap)
        clearLink.onTap = { [weak self] in self?.clearBought() }
        boughtHeader.addArrangedSubview(clearLink)
        column.addArrangedSubview(boughtHeader)
        boughtHeader.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(6, after: boughtHeader)
        column.addArrangedSubview(boughtList)
        boughtList.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let tail = NSView()
        tail.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(tail)

        fillsWindowHeight = true
        addRow(plate)
        render(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    @objc private func openSharedShopping() {
        guard !Monitor.isDemo else { return }
        let alert = NSAlert()
        alert.messageText = "Общие списки покупок"
        if TelegramRelaySettings.enabled,
           let bot = TelegramBridge.botName?.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")),
           bot.range(of: #"^[A-Za-z0-9_]{5,32}$"#, options: .regularExpression) != nil,
           let url = URL(string: "https://t.me/" + bot) {
            alert.informativeText = "Отправьте боту /shared_shopping. Он откроет ваши общие списки."
            alert.addButton(withTitle: "Открыть чат с ботом")
            alert.addButton(withTitle: "Отмена")
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
        } else {
            alert.informativeText = "Подключите шлюз Telegram с общими покупками, затем отправьте боту /shared_shopping."
            alert.addButton(withTitle: "Настройки Telegram")
            alert.addButton(withTitle: "Закрыть")
            if alert.runModal() == .alertFirstButtonReturn { SettingsWindow.shared.show(tab: "Telegram") }
        }
    }

    private func buildComposer() -> NSView {
        quickInput.onSubmit = { [weak self] in self?.addItem($0) }
        return quickInput
    }

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if makeSignature(monitor) != signature { render(monitor) }
    }

    private func makeSignature(_ monitor: Monitor) -> String {
        monitor.shopping.map { ($0.done ? "1" : "0") + $0.name }.joined(separator: "|")
            + "|\(query)|\(showBought)"
    }

    private func render(_ monitor: Monitor) {
        signature = makeSignature(monitor)
        let items = monitor.shopping
        let pending = items.enumerated().filter { !$0.element.done }
        let bought = items.enumerated().filter { $0.element.done }
        countLabel.stringValue = pending.isEmpty ? "всё куплено" : "осталось \(pending.count)"
        subtitleLabel.stringValue = items.isEmpty ? "пусто"
            : "куплено \(bought.count) из \(items.count)"
        progress.set(items.isEmpty ? 0 : Double(bought.count) / Double(items.count))
        progress.tint = pending.isEmpty && !items.isEmpty ? Instrument.green : Instrument.amber

        let matches: (Monitor.ShopItem) -> Bool = { [query] in
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
        }
        pendingList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let byAisle = Dictionary(grouping: pending.filter { matches($0.element) }) { Aisle.of($0.element.name) }
        for aisle in Aisle.allCases {
            guard let entries = byAisle[aisle], !entries.isEmpty else { continue }
            let heading = NSStackView.vertical(spacing: 0, alignment: .leading)
            heading.edgeInsets = NSEdgeInsets(top: 13, left: 8, bottom: 4, right: 8)
            heading.addArrangedSubview(makeLabel(aisle.rawValue, font: Theme.text(12, .semibold), color: Theme.textDim))
            pendingList.addArrangedSubview(heading)
            heading.widthAnchor.constraint(equalTo: pendingList.widthAnchor).isActive = true
            for entry in entries { addRow(to: pendingList, index: entry.offset, item: entry.element) }
        }
        pendingList.isHidden = pendingList.arrangedSubviews.isEmpty
        emptyState.isHidden = !items.isEmpty

        boughtList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if showBought {
            for entry in bought where matches(entry.element) {
                addRow(to: boughtList, index: entry.offset, item: entry.element)
            }
        }
        boughtTitle.attributedStringValue = NSAttributedString(string: "куплено · \(bought.count)", attributes: [
            .font: Theme.text(11.5, .medium), .foregroundColor: Instrument.inkFaint, .kern: 1.3,
        ])
        boughtHeader.isHidden = bought.isEmpty
        boughtToggle.setTitle(showBought ? "скрыть" : "показать")
        boughtList.isHidden = boughtList.arrangedSubviews.isEmpty
    }

    private func addRow(to stack: NSStackView, index: Int, item: Monitor.ShopItem) {
        let row = InstrumentRow(inset: NSEdgeInsets(top: 12, left: 10, bottom: 12, right: 10))
        let check = InstrumentCheck(on: item.done, title: item.name)
        check.tint = Instrument.amber
        check.onTap = { [weak self] in self?.setDone(index, !item.done) }
        let product = Self.splitQuantity(item.name)
        let title = makeLabel(product.name, font: Theme.text(14),
                              color: item.done ? Instrument.inkFaint : Instrument.inkDim)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if item.done {
            title.attributedStringValue = NSAttributedString(string: product.name, attributes: [
                .font: Theme.text(14), .foregroundColor: Instrument.inkFaint,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
            ])
        }
        let remove = InstrumentLink("×", font: Theme.text(14), color: Instrument.inkFaint, alignment: .center)
        remove.toolTip = "Удалить"
        remove.onTap = { [weak self] in
            Monitor.shared.removeShopItem(index)
            self?.render(Monitor.shared)
        }
        remove.widthAnchor.constraint(equalToConstant: DesignSystem.minimumTarget).isActive = true
        remove.heightAnchor.constraint(equalToConstant: DesignSystem.minimumTarget).isActive = true
        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)

        [check, title, flex].forEach(row.content.addArrangedSubview)
        if let quantity = product.quantity {
            row.content.addArrangedSubview(makeLabel(quantity, font: Theme.digits(12, .medium), color: Theme.textDim))
        }
        row.content.addArrangedSubview(remove)
        row.onDoubleTap = { [weak self] in self?.setDone(index, !item.done) }
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let holder = NSStackView.vertical(spacing: 0, alignment: .leading)
        holder.edgeInsets = NSEdgeInsets(top: 0, left: 25, bottom: 0, right: 2)
        holder.addArrangedSubview(Instrument.ruleView(color: Instrument.ruleSoft))
        stack.addArrangedSubview(holder)
        holder.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: Действия

    private func addItem(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Monitor.shared.addShopItem(text)
        Motion.press(quickInput)
        render(Monitor.shared)
        window?.makeFirstResponder(quickInput.field)
    }

    private func setDone(_ index: Int, _ done: Bool) {
        guard Monitor.shared.shopping.indices.contains(index) else { return }
        let name = Monitor.shared.shopping[index].name
        Monitor.shared.toggleShopItem(index, done: done)
        Monitor.shared.logCommand(done ? "Куплено: \(name)" : "Вернул в список: \(name)")
        render(Monitor.shared)
    }

    private func toggleBought() {
        showBought.toggle()
        UserDefaults.standard.set(showBought, forKey: "nora_shop_show_bought")
        render(Monitor.shared)
    }

    private func clearBought() {
        let monitor = Monitor.shared
        let bought = monitor.shopping.indices.reversed().filter { monitor.shopping[$0].done }
        for index in bought { monitor.removeShopItem(index) }
        monitor.toast(bought.isEmpty ? "Купленного нет" : "Убрано купленного: \(bought.count)")
        render(monitor)
    }

    @objc private func searchChanged() {
        query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        render(Monitor.shared)
    }
}

// MARK: - Напоминания

/// «Напоминания» как пульт времени: слева списки, справа строка ввода
/// с быстрыми сроками и живой отсчёт в каждой строке.
final class RemindersScreen: ScreenView {

    private enum Filter: String, CaseIterable {
        case today, scheduled, all, done

        var title: String {
            switch self {
            case .today: return "Сегодня"
            case .scheduled: return "Запланировано"
            case .all: return "Все"
            case .done: return "Сработали"
            }
        }

        func matches(_ item: Monitor.ReminderItem) -> Bool {
            let endToday = endOfDay(Date())
            switch self {
            case .today: return !item.done && item.due <= endToday
            case .scheduled: return !item.done && item.due > endToday
            case .all: return !item.done
            case .done: return item.done
            }
        }
    }

    /// Быстрые сроки: подпись и смещение от «сейчас»; nil — особые случаи.
    private static let quickTimes: [(String, TimeInterval?)] = [
        ("5 мин", 300), ("15 мин", 900), ("30 мин", 1800), ("1 ч", 3600),
        ("Завтра", nil), ("Дата…", nil),
    ]

    private var filter = Filter(rawValue: UserDefaults.standard.string(forKey: "nora_reminders_filter") ?? "") ?? .all
    private var sidebarItems: [Filter: (row: InstrumentRow, title: NSTextField, count: NSTextField)] = [:]
    private let headerTitle = makeLabel("", font: Theme.text(20, .semibold), color: Instrument.ink)
    private let headerCount = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
    private let quickInput = InputRow(placeholder: "Новое напоминание")
    private var chips: [(link: InstrumentLink, index: Int)] = []
    private var chosenChip = 1
    private var customDate: Date?
    private let composerBlock = NSStackView.vertical(spacing: 8, alignment: .leading)
    private let list = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let emptyState = NSStackView.vertical(spacing: 10, alignment: .leading)
    private var timeLabels: [(id: String, label: NSTextField)] = []
    private var signature = ""

    init() {
        super.init(title: "Напоминания", subtitle: "Нора напомнит в назначенное время, пока она открыта",
                   symbol: "bell", useScaffold: true)
        configureScaffoldAction(title: "Новое напоминание", symbol: "plus") { [weak self] in
            guard let self else { return }
            let field = self.quickInput.field
            field.scrollToVisible(field.bounds)
            self.window?.makeFirstResponder(field)
        }

        let main = buildMain()
        main.heightAnchor.constraint(greaterThanOrEqualToConstant: 460).isActive = true
        fillsWindowHeight = true
        addColumns(left: buildSidebar(), leftWidth: 236, right: main)
        render(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildSidebar() -> NSView {
        let plate = makePanel(radius: NoraUI.Radius.panel)
        let column = NSStackView.vertical(spacing: 2, alignment: .leading)
        plate.addSubview(column)
        column.pin(to: plate, insets: NSEdgeInsets(top: 18, left: 12, bottom: 16, right: 12))

        let head = Instrument.sectionHeader("списки")
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(6, after: head)

        for item in Filter.allCases {
            let row = InstrumentRow(inset: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
            let title = makeLabel(item.title, font: Theme.text(13), color: Instrument.inkDim)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let count = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
            count.widthAnchor.constraint(equalToConstant: 28).isActive = true
            row.content.addArrangedSubview(title)
            row.content.addArrangedSubview(count)
            row.onTap = { [weak self] in self?.select(item) }
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            sidebarItems[item] = (row, title, count)
        }

        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(flex)
        column.addArrangedSubview(Instrument.ruleView(color: Instrument.ruleSoft))
        column.arrangedSubviews.last?.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(10, after: column.arrangedSubviews.last!)
        let countdownNote = makeFlowLabel("Отсчёт идёт, пока Нора открыта.",
                                           font: Theme.text(11.5), color: Instrument.inkFaint, lines: 2)
        column.addArrangedSubview(countdownNote)
        countdownNote.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return plate
    }

    private func buildMain() -> NSView {
        let plate = makePanel(radius: NoraUI.Radius.panel)
        let column = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, _) = makePanelScroll(column, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        plate.addSubview(scroll)
        scroll.pin(to: plate)

        let head = NSStackView.horizontal(spacing: 10)
        head.alignment = .centerY
        head.addArrangedSubview(headerTitle)
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Instrument.ruleSoft.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        line.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        line.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        head.addArrangedSubview(line)
        head.addArrangedSubview(headerCount)
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(8, after: head)

        let strong = Instrument.ruleView(color: Instrument.ruleStrong)
        column.addArrangedSubview(strong)
        strong.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(10, after: strong)

        // Ввод: текст и быстрые сроки.
        let well = makePanel(radius: NoraUI.Radius.card, fill: Theme.cardStrong)
        well.addSubview(composerBlock)
        composerBlock.pin(to: well, insets: NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))
        quickInput.onSubmit = { [weak self] in self?.addReminder($0) }
        composerBlock.addArrangedSubview(quickInput)
        quickInput.widthAnchor.constraint(equalTo: composerBlock.widthAnchor).isActive = true

        let rule = Instrument.ruleView(color: Instrument.ruleSoft)
        composerBlock.addArrangedSubview(rule)
        rule.widthAnchor.constraint(equalTo: composerBlock.widthAnchor).isActive = true

        let chipRow = FlowLayoutView()
        chipRow.spacing = DesignSystem.Spacing.small
        var chipViews: [NSView] = [Instrument.capsLabel("срок", color: Instrument.inkFaint, size: 9)]
        for (index, item) in Self.quickTimes.enumerated() {
            let link = InstrumentLink(item.0, font: Theme.text(11, .medium), color: Instrument.inkFaint)
            link.onTap = { [weak self, weak link] in
                guard let link else { return }
                self?.chipPicked(index, link: link)
            }
            chips.append((link, index))
            chipViews.append(link)
        }
        chipRow.setViews(chipViews)
        composerBlock.addArrangedSubview(chipRow)
        chipRow.widthAnchor.constraint(equalTo: composerBlock.widthAnchor).isActive = true
        updateChips()

        column.addArrangedSubview(well)
        well.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(12, after: well)

        column.addArrangedSubview(list)
        list.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        emptyState.edgeInsets = NSEdgeInsets(top: 28, left: 8, bottom: 28, right: 8)
        emptyState.addArrangedSubview(makeSymbol("bell", size: 30, weight: .regular, color: Theme.accent))
        emptyState.addArrangedSubview(makeLabel("Нет напоминаний", font: Theme.text(19, .semibold), color: Theme.text))
        emptyState.addArrangedSubview(makeLabel("Голосом: «Нора, напомни через 10 минут…». Или впишите в строку выше.",
                                                font: Theme.text(13), color: Instrument.inkFaint))
        for case let label as NSTextField in emptyState.arrangedSubviews {
            label.lineBreakMode = .byWordWrapping
            label.maximumNumberOfLines = 3
            label.widthAnchor.constraint(equalTo: emptyState.widthAnchor, constant: -16).isActive = true
        }
        column.addArrangedSubview(emptyState)
        emptyState.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let tail = NSView()
        tail.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(tail)
        return plate
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if makeSignature(monitor) != signature {
            render(monitor)
        } else {
            updateTimes(monitor)
        }
    }

    private func makeSignature(_ monitor: Monitor) -> String {
        monitor.reminders.map { "\($0.id)\($0.done)" }.joined()
            + "|\(filter.rawValue)|\(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)"
    }

    private func render(_ monitor: Monitor) {
        signature = makeSignature(monitor)
        let reminders = monitor.reminders
        for (item, tile) in sidebarItems {
            let on = item == filter
            tile.row.isSelected = on
            tile.title.textColor = on ? Instrument.ink : Instrument.inkDim
            tile.count.stringValue = "\(reminders.filter { item.matches($0) }.count)"
            tile.count.textColor = on ? Instrument.amber : Instrument.inkFaint
        }
        headerTitle.attributedStringValue = NSAttributedString(string: filter.title, attributes: [
            .font: Theme.text(20, .semibold),
            .foregroundColor: Instrument.ink,
        ])
        composerBlock.isHidden = filter == .done
        emptyState.isHidden = !reminders.isEmpty && filter != .done

        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        timeLabels.removeAll()
        let visible = reminders.enumerated()
            .filter { filter.matches($0.element) }
            .sorted { filter == .done ? $0.element.due > $1.element.due : $0.element.due < $1.element.due }
        headerCount.stringValue = "\(visible.count)"
        emptyState.isHidden = !visible.isEmpty
        for entry in visible { addRow(index: entry.offset, item: entry.element) }
        updateTimes(monitor)
    }

    private func addRow(index: Int, item: Monitor.ReminderItem) {
        let row = InstrumentRow(inset: NSEdgeInsets(top: 12, left: 10, bottom: 12, right: 10))
        let check = InstrumentCheck(on: item.done, title: item.text)
        check.tint = Instrument.amber
        check.onTap = { [weak self] in
            Monitor.shared.setReminderDone(index, !item.done)
            self?.render(Monitor.shared)
        }
        let title = makeLabel(item.text, font: Theme.text(14),
                              color: item.done ? Instrument.inkFaint : Instrument.inkDim)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if item.done {
            title.attributedStringValue = NSAttributedString(string: item.text, attributes: [
                .font: Theme.text(14), .foregroundColor: Instrument.inkFaint,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
            ])
        }
        let when = makeLabel("", font: Theme.text(12), color: Instrument.inkFaint)
        let text = NSStackView.vertical(spacing: 3, alignment: .leading)
        text.addArrangedSubview(title)
        text.addArrangedSubview(when)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let remove = InstrumentLink("×", font: Theme.text(14), color: Instrument.inkFaint, alignment: .center)
        remove.toolTip = "Удалить"
        remove.onTap = { [weak self] in
            Monitor.shared.removeReminder(index)
            self?.render(Monitor.shared)
        }
        remove.widthAnchor.constraint(equalToConstant: DesignSystem.minimumTarget).isActive = true
        remove.heightAnchor.constraint(equalToConstant: DesignSystem.minimumTarget).isActive = true
        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        for view in [check, text, flex, remove] as [NSView] { row.content.addArrangedSubview(view) }
        row.onDoubleTap = { [weak self] in
            Monitor.shared.setReminderDone(index, !item.done)
            self?.render(Monitor.shared)
        }
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        timeLabels.append((item.id, when))
    }

    /// Живой отсчёт: подписи обновляются каждый тик, список не пересобирается.
    private func updateTimes(_ monitor: Monitor) {
        for entry in timeLabels {
            guard let item = monitor.reminders.first(where: { $0.id == entry.id }) else { continue }
            let left = item.due.timeIntervalSinceNow
            var text = friendlyDate(item.due)
            var color = Instrument.inkFaint
            if item.done {
                text += " · сработало"
                color = Instrument.green
            } else if left <= 0 {
                text += " · сейчас"
                color = Instrument.amber
            } else if left < 3600 {
                let minutes = Int(left / 60)
                text += minutes < 1 ? " · через \(Int(left)) с" : " · через \(minutes) мин"
                color = Instrument.amber
            }
            if item.weekly != nil {
                text += " · " + Localizer.shared.translate("Еженедельно")
            }
            entry.label.stringValue = text
            entry.label.textColor = color
        }
    }

    // MARK: Действия

    private func select(_ item: Filter) {
        guard item != filter else { return }
        filter = item
        UserDefaults.standard.set(item.rawValue, forKey: "nora_reminders_filter")
        render(Monitor.shared)
    }

    private func updateChips() {
        for entry in chips {
            entry.link.setColor(entry.index == chosenChip ? Instrument.amber : Instrument.inkFaint)
        }
        if let customDate, let last = chips.last?.link {
            last.setTitle(friendlyDate(customDate))
        }
    }

    private func chipPicked(_ index: Int, link: InstrumentLink) {
        if index == Self.quickTimes.count - 1 {
            DatePopover.show(relativeTo: link, initial: customDate ?? Date().addingTimeInterval(3600)) { [weak self] date in
                self?.customDate = date
                self?.chosenChip = index
                self?.updateChips()
            }
            return
        }
        chosenChip = index
        updateChips()
    }

    private func chosenDate() -> Date {
        let calendar = Calendar.current
        switch chosenChip {
        case Self.quickTimes.count - 2:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date()
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        case Self.quickTimes.count - 1:
            return customDate ?? Date().addingTimeInterval(3600)
        default:
            return Date().addingTimeInterval(Self.quickTimes[chosenChip].1 ?? 900)
        }
    }

    private func addReminder(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let date = chosenDate()
        Monitor.shared.addReminder(text, at: date)
        Monitor.shared.toast("Напомню: \(friendlyDate(date)) — \(text)")
        Motion.press(quickInput)
        render(Monitor.shared)
        window?.makeFirstResponder(quickInput.field)
    }
}
