import AppKit

// MARK: - Календарь

/// «Календарь» как прибор учёта времени: слева мини-месяц сеткой цифр
/// и ближайшие события, справа выбранный день — крупное число, лента
/// недели, строка нового события и таблица событий этого дня.
final class CalendarScreen: ScreenView {

    private static let weekdays = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]

    /// Служебно: NORA_SNAPSHOT_DEMO=1 — показать примеры, не трогая настоящий список.
    private static let demo: [Monitor.EventItem] = {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            let base = calendar.date(byAdding: .day, value: day, to: today) ?? today
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
        }
        return [
            Monitor.EventItem(id: "demo-1", title: "Созвон с командой", start: at(0, 10, 0), allDay: false),
            Monitor.EventItem(id: "demo-2", title: "Врач", start: at(0, 15, 30), allDay: false),
            Monitor.EventItem(id: "demo-3", title: "Оплатить хостинг", start: at(1, 9, 0), allDay: false),
            Monitor.EventItem(id: "demo-4", title: "День рождения Маши", start: at(3, 0, 0), allDay: true),
            Monitor.EventItem(id: "demo-5", title: "Сдать отчёт", start: at(-2, 18, 0), allDay: false),
            Monitor.EventItem(id: "demo-6", title: "Продлить домен", start: at(9, 12, 0), allDay: false),
        ]
    }()

    private var shownMonth = Date()
    private var selectedDay = Date()
    private var selectedEventID: String?
    private var signature = ""

    // Левая колонка.
    private let monthLabel = makeLabel("", font: Theme.text(13, .medium), color: Instrument.ink)
    private let grid = NSStackView.vertical(spacing: 2, alignment: .leading)
    private weak var selectedMonthCell: DayCell?
    private let upcoming = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let upcomingCount = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)

    // Правая панель.
    private let dayNumber = makeLabel("", font: Instrument.digits(42, .medium), color: Theme.accent)
    private let dayName = makeFlowLabel("", font: Theme.text(17, .semibold), color: Instrument.ink, lines: 2)
    private let dayNote = makeFlowLabel("", font: Theme.text(12), color: Instrument.inkFaint, lines: 2)
    private let weekStrip = NSStackView.horizontal(spacing: 4)
    private let quickInput = InputRow(placeholder: "Новое событие")
    private let list = NSStackView.vertical(spacing: 0, alignment: .leading)
    private let emptyState = EmptyStateView(symbol: "calendar", title: "День свободен", note: "Добавьте событие на этот день.")
    private let allDayButton = NSButton(checkboxWithTitle: "Весь день", target: nil, action: nil)
    private let timePicker = NSDatePicker()
    private let preview: [Monitor.EventItem]?

    init() {
        preview = ProcessInfo.processInfo.environment["NORA_SNAPSHOT_DEMO"] != nil ? Self.demo : nil
        super.init(title: "Календарь", subtitle: "Все планы в одном месте", symbol: "calendar", useScaffold: true)
        if preview == nil {
            let defaults = UserDefaults.standard
            selectedDay = defaults.object(forKey: "nora_calendar_selected_day") as? Date ?? Date()
            shownMonth = defaults.object(forKey: "nora_calendar_month") as? Date ?? selectedDay
            selectedEventID = defaults.string(forKey: "nora_calendar_selected_event")
        }
        configureScaffoldAction(title: "Новое событие", symbol: "plus") { [weak self] in
            guard let self else { return }
            let field = self.quickInput.field
            field.scrollToVisible(field.bounds)
            self.window?.makeFirstResponder(field)
        }

        let main = buildMain()
        main.heightAnchor.constraint(greaterThanOrEqualToConstant: 460).isActive = true
        fillsWindowHeight = true
        // Seven day targets, six 2-point gaps and the two panel insets.
        let minMonthWidth = DesignSystem.minimumTarget * 7 + 6 * 2 + 24
        let monthWidth = InterfaceLayout.active.usesWorkspace ? minMonthWidth + NoraUI.Space.section : 268
        addColumns(left: buildSide(), leftWidth: monthWidth, right: main, resizeKey: "calendar")
        NotificationCenter.default.addObserver(self, selector: #selector(calendarChanged),
                                               name: AppleEventsCalendar.notification, object: nil)
        render(Monitor.shared)
    }

    @objc private func calendarChanged() { render(Monitor.shared) }
    @objc private func calendarOptions() { AppleEventsCalendar.shared.choose() }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Данные

    private var allEvents: [Monitor.EventItem] { preview ?? (Monitor.shared.events + AppleEventsCalendar.shared.rows) }

    private func events(on day: Date) -> [Monitor.EventItem] {
        let calendar = Calendar.current
        return allEvents
            .filter { calendar.isDate($0.start, inSameDayAs: day) }
            .sorted { $0.start < $1.start }
    }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let column = NSStackView.vertical(spacing: 12, alignment: .leading)

        // Мини-месяц.
        let monthPanel = makePanel(radius: NoraUI.Radius.panel)
        let month = NSStackView.vertical(spacing: 8, alignment: .leading)
        monthPanel.addSubview(month)
        month.pin(to: monthPanel, insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))

        let nav = NSStackView.horizontal(spacing: 8)
        nav.alignment = .centerY
        if InterfaceLayout.active.usesWorkspace {
            nav.addArrangedSubview(monthLabel)
            monthLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            monthLabel.lineBreakMode = .byTruncatingTail
        } else {
            month.addArrangedSubview(monthLabel)
            monthLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let back = InstrumentLink("‹", font: Theme.text(18, .medium), color: Instrument.inkDim, alignment: .center)
        back.toolTip = "Предыдущий месяц"
        back.onTap = { [weak self] in self?.prevMonth() }
        let today = InstrumentLink("Сегодня", font: DesignSystem.Text.caption.font, color: Instrument.amber, alignment: .center)
        today.onTap = { [weak self] in self?.goToday() }
        today.toolTip = "Сегодня"
        let forward = InstrumentLink("›", font: Theme.text(18, .medium), color: Instrument.inkDim, alignment: .center)
        forward.toolTip = "Следующий месяц"
        forward.onTap = { [weak self] in self?.nextMonth() }
        for link in [back, today, forward] {
            link.widthAnchor.constraint(greaterThanOrEqualToConstant: DesignSystem.minimumTarget).isActive = true
            link.heightAnchor.constraint(equalToConstant: DesignSystem.minimumTarget).isActive = true
            link.setContentHuggingPriority(.required, for: .horizontal)
            nav.addArrangedSubview(link)
        }
        month.addArrangedSubview(nav)
        nav.widthAnchor.constraint(equalTo: month.widthAnchor).isActive = true

        let header = NSStackView.horizontal(spacing: 2)
        header.distribution = .fillEqually
        for name in Self.weekdays {
            let label = makeLabel(name, font: DesignSystem.Text.caption.font, color: Theme.textDim)
            label.alignment = .center
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let cell = NSView()
            cell.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                label.widthAnchor.constraint(lessThanOrEqualTo: cell.widthAnchor, constant: -4),
                label.topAnchor.constraint(equalTo: cell.topAnchor),
                label.bottomAnchor.constraint(equalTo: cell.bottomAnchor),
            ])
            header.addArrangedSubview(cell)
        }
        month.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: month.widthAnchor).isActive = true

        month.addArrangedSubview(grid)
        grid.widthAnchor.constraint(equalTo: month.widthAnchor).isActive = true
        column.addArrangedSubview(monthPanel)
        monthPanel.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        // Ближайшие события.
        let upcomingPanel = makePanel(radius: NoraUI.Radius.panel)
        let stack = NSStackView.vertical(spacing: 0, alignment: .leading)
        upcomingPanel.addSubview(stack)
        stack.pin(to: upcomingPanel, insets: NSEdgeInsets(top: 12, left: 10, bottom: 10, right: 10))
        let head = NSStackView.horizontal(spacing: NoraUI.Space.small)
        head.addArrangedSubview(makeLabel("Ближайшие", font: DesignSystem.Text.heading.font))
        head.addArrangedSubview(NSView())
        stack.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        head.addArrangedSubview(upcomingCount)
        stack.setCustomSpacing(NoraUI.Space.small, after: head)

        let (scroll, _) = makePanelScroll(upcoming, insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 2))
        stack.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        scroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(upcomingPanel)
        upcomingPanel.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        upcomingPanel.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        return column
    }

    private func buildMain() -> NSView {
        let panel = makePanel(radius: NoraUI.Radius.panel)
        let content = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, _) = makePanelScroll(content, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        panel.addSubview(scroll)
        scroll.pin(to: panel)

        // Крупное число дня и подписи.
        let titles = NSStackView.vertical(spacing: 4, alignment: .leading)
        titles.addArrangedSubview(dayName)
        titles.addArrangedSubview(dayNote)
        dayName.widthAnchor.constraint(equalTo: titles.widthAnchor).isActive = true
        dayNote.widthAnchor.constraint(equalTo: titles.widthAnchor).isActive = true
        dayNumber.setContentCompressionResistancePriority(.required, for: .horizontal)
        dayNumber.setContentHuggingPriority(.required, for: .horizontal)
        let hero = NSStackView.horizontal(spacing: 10)
        hero.alignment = .centerY
        hero.addArrangedSubview(dayNumber)
        hero.addArrangedSubview(titles)
        content.addArrangedSubview(hero)
        hero.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(14, after: hero)

        weekStrip.distribution = .fillEqually
        content.addArrangedSubview(weekStrip)
        weekStrip.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(14, after: weekStrip)

        // Новое событие на выбранный день.
        quickInput.onSubmit = { [weak self] in self?.addEvent($0) }
        let composer = makePanel(radius: NoraUI.Radius.card, fill: Theme.cardStrong)
        let fields = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .leading)
        composer.addSubview(fields)
        let padding = NoraUI.Space.medium
        fields.pin(to: composer, insets: .init(top: padding, left: padding, bottom: padding, right: padding))
        fields.addArrangedSubview(quickInput)
        quickInput.widthAnchor.constraint(equalTo: fields.widthAnchor).isActive = true
        sizeWorkspaceControl(allDayButton)
        allDayButton.state = .on
        allDayButton.target = self
        allDayButton.action = #selector(changeTimeMode)
        timePicker.datePickerStyle = .textFieldAndStepper
        timePicker.datePickerElements = .hourMinute
        timePicker.dateValue = Date()
        timePicker.setAccessibilityLabel("Время начала")
        timePicker.isHidden = true
        let timing = NSStackView.horizontal(spacing: NoraUI.Space.medium)
        timing.addArrangedSubview(allDayButton)
        timing.addArrangedSubview(timePicker)
        if preview == nil {
            let apple = makeCircleButton("calendar.badge.plus", diameter: 44, title: "Подключить или отключить календарь Apple",
                                         target: self, action: #selector(calendarOptions))
            timing.addArrangedSubview(apple)
        }
        fields.addArrangedSubview(timing)
        content.addArrangedSubview(composer)
        composer.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(NoraUI.Space.control, after: composer)

        content.addArrangedSubview(list)
        list.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        content.addArrangedSubview(emptyState)
        emptyState.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let tail = NSView()
        tail.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        content.addArrangedSubview(tail)
        return panel
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if preview == nil { AppleEventsCalendar.shared.refresh(month: shownMonth) }
        let fresh = makeSignature(monitor)
        if fresh != signature { render(monitor) }
    }

    private func makeSignature(_ monitor: Monitor) -> String {
        let cal = Calendar.current
        return "\(cal.startOfDay(for: shownMonth).timeIntervalSince1970)|\(cal.startOfDay(for: selectedDay).timeIntervalSince1970)|"
            + "\(cal.startOfDay(for: Date()).timeIntervalSince1970)|"
            + allEvents.map { "\($0.id)|\($0.start.timeIntervalSince1970)|\($0.title)|\($0.allDay)" }.joined()
    }

    private func render(_ monitor: Monitor) {
        if preview == nil { AppleEventsCalendar.shared.refresh(month: shownMonth) }
        signature = makeSignature(monitor)
        let restoreMonthFocus = window?.firstResponder is DayCell
        let focusedRow = window?.firstResponder as? PlanningRow
        let focusInWeek = focusedRow?.superview === weekStrip
        let focusedID = focusedRow?.identifier
        let focusInUpcoming = focusedRow?.superview === upcoming
        renderMonth()
        renderDay()
        renderWeek()
        renderUpcoming()
        if restoreMonthFocus, let selectedMonthCell {
            window?.makeFirstResponder(selectedMonthCell)
        } else if focusInWeek, let row = weekStrip.arrangedSubviews.compactMap({ $0 as? PlanningRow }).first(where: { $0.isSelected }) {
            window?.makeFirstResponder(row)
        } else if let focusedID,
                  let row = (focusInUpcoming ? upcoming : list).arrangedSubviews.first(where: { $0.identifier == focusedID }) {
            window?.makeFirstResponder(row)
        }
    }

    private func renderMonth() {
        let cal = Calendar.current
        monthLabel.stringValue = Self.format(shownMonth, "LLLL yyyy").capitalizedFirst
        selectedMonthCell = nil
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let start = cal.date(from: cal.dateComponents([.year, .month], from: shownMonth)) ?? shownMonth
        let offset = (cal.component(.weekday, from: start) + 5) % 7
        let days = cal.range(of: .day, in: .month, for: shownMonth)?.count ?? 30

        var cells: [NSView] = Array(repeating: (), count: offset).map { _ in NSView() }
        for day in 1...days {
            guard let date = cal.date(byAdding: .day, value: day - 1, to: start) else { continue }
            let selected = cal.isDate(date, inSameDayAs: selectedDay)
            let cell = DayCell(number: day,
                               hasEvents: !events(on: date).isEmpty,
                               isToday: cal.isDateInToday(date),
                               isSelected: selected)
            if selected { selectedMonthCell = cell }
            cell.setAccessibilityLabel(Self.format(date, "d MMMM yyyy"))
            cell.onTap = { [weak self] in self?.select(date) }
            cells.append(cell)
        }
        while cells.count % 7 != 0 { cells.append(NSView()) }
        for weekStart in stride(from: 0, to: cells.count, by: 7) {
            let week = NSStackView.horizontal(spacing: 2)
            week.distribution = .fillEqually
            for cell in cells[weekStart..<weekStart + 7] { week.addArrangedSubview(cell) }
            grid.addArrangedSubview(week)
            week.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
    }

    private func renderDay() {
        let cal = Calendar.current
        dayNumber.stringValue = "\(cal.component(.day, from: selectedDay))"
        dayNumber.textColor = cal.isDateInToday(selectedDay) ? Instrument.amber : Instrument.ink

        var name = Self.format(selectedDay, "EEEE").capitalizedFirst
        if cal.isDateInToday(selectedDay) { name = "Сегодня, " + Self.format(selectedDay, "EEEE") }
        else if cal.isDateInTomorrow(selectedDay) { name = "Завтра, " + Self.format(selectedDay, "EEEE") }
        dayName.attributedStringValue = NSAttributedString(string: name, attributes: [
            .font: DesignSystem.Text.heading.font,
            .foregroundColor: Instrument.ink,
        ])
        let dayEvents = events(on: selectedDay)
        dayNote.stringValue = Self.format(selectedDay, "d MMMM yyyy") + " · " + Self.eventsCount(dayEvents.count)

        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        emptyState.isHidden = !dayEvents.isEmpty
        for (position, event) in dayEvents.enumerated() {
            addEventRow(event)
            if position < dayEvents.count - 1 {
                let holder = NSStackView.vertical(spacing: 0, alignment: .leading)
                holder.edgeInsets = NSEdgeInsets(top: 0, left: 84, bottom: 0, right: 2)
                holder.addArrangedSubview(Instrument.ruleView(color: Instrument.ruleSoft))
                list.addArrangedSubview(holder)
                holder.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }
        }
        if let first = list.arrangedSubviews.first { Motion.reveal(first, rise: 3) }
    }

    func revealEvent(_ id: String) -> NSView? {
        guard let event = allEvents.first(where: { $0.id == id }) else { return nil }
        updateSelection(event.start, eventID: id)
        render(Monitor.shared)
        return list.arrangedSubviews.first { $0.identifier?.rawValue == id }
    }

    private func addEventRow(_ event: Monitor.EventItem) {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: event.start)
        let minute = cal.component(.minute, from: event.start)
        let row = PlanningRow(inset: NSEdgeInsets(top: 9, left: 2, bottom: 9, right: 2))
        row.identifier = NSUserInterfaceItemIdentifier(event.id)
        row.content.spacing = 8

        let time = makeLabel(event.allDay ? "Весь день" : String(format: "%02d:%02d", hour, minute),
                             font: Theme.text(12, .medium),
                             color: event.allDay ? Instrument.inkFaint : Instrument.inkDim)
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        time.widthAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        row.setAccessibilityLabel("\(event.title), \(time.stringValue)")
        row.isSelected = selectedEventID == event.id
        row.setAccessibilitySelected(row.isSelected)
        row.onTap = { [weak self] in self?.select(event.start, eventID: event.id) }
        let mark = NSView()
        mark.wantsLayer = true
        mark.layer?.backgroundColor = Instrument.amber.cgColor
        mark.translatesAutoresizingMaskIntoConstraints = false
        mark.widthAnchor.constraint(equalToConstant: 2).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 18).isActive = true

        let title = makeFlowLabel((event.id.hasPrefix("ek:") ? "Apple · " : "") + event.title, font: Theme.text(14), color: Instrument.ink, lines: 2)
        title.toolTip = event.title
        title.setContentHuggingPriority(.init(1), for: .horizontal)

        let remove = InstrumentLink("×", font: Theme.text(14), color: Instrument.inkFaint, alignment: .center)
        remove.toolTip = "Удалить событие"
        remove.onTap = { [weak self] in self?.removeEvent(event.id) }
        remove.widthAnchor.constraint(equalToConstant: DesignSystem.minimumTarget).isActive = true
        remove.heightAnchor.constraint(equalToConstant: DesignSystem.minimumTarget).isActive = true

        for view in [time, mark, title] as [NSView] { row.content.addArrangedSubview(view) }
        if preview == nil && !event.id.hasPrefix("ek:") { row.content.addArrangedSubview(remove) }
        configureEventActions(row, event: event)
        list.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }

    /// Лента недели вокруг выбранного дня: подпись, число и число событий.
    private func renderWeek() {
        let cal = Calendar.current
        weekStrip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let weekday = (cal.component(.weekday, from: selectedDay) + 5) % 7
        guard let monday = cal.date(byAdding: .day, value: -weekday, to: cal.startOfDay(for: selectedDay)) else { return }
        for offset in 0..<7 {
            guard let date = cal.date(byAdding: .day, value: offset, to: monday) else { continue }
            let selected = cal.isDate(date, inSameDayAs: selectedDay)
            let today = cal.isDateInToday(date)
            let count = events(on: date).count

            let cell = PlanningRow(inset: NSEdgeInsets(top: 6, left: 3, bottom: 6, right: 3))
            cell.content.alignment = .centerY
            cell.isSelected = selected
            cell.layer?.borderWidth = 1
            cell.layer?.borderColor = (today ? Instrument.amber.withAlphaComponent(0.55) : Instrument.rule).cgColor

            let name = makeLabel(Self.weekdays[offset], font: DesignSystem.Text.caption.font, color: selected ? Theme.text : Theme.textDim)
            let number = makeLabel("\(cal.component(.day, from: date))", font: Theme.text(18, .light),
                                   color: today ? Instrument.amber : (selected ? Instrument.ink : Instrument.inkDim),
                                   align: .center)
            let note = makeLabel(count == 0 ? "—" : "\(count)", font: Theme.text(11),
                                 color: count == 0 ? Instrument.inkFaint : Instrument.amber, align: .center)
            let stack = NSStackView.vertical(spacing: 2, alignment: .centerX)
            for view in [name, number, note] { stack.addArrangedSubview(view) }
            cell.setAccessibilityLabel(Self.format(date, "EEEE, d MMMM") + ", " + Self.eventsCount(count))
            cell.setAccessibilitySelected(selected)
            cell.content.addArrangedSubview(stack)
            cell.onTap = { [weak self] in self?.select(date) }
            weekStrip.addArrangedSubview(cell)
        }
    }

    private func renderUpcoming() {
        upcoming.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let cal = Calendar.current
        let items = allEvents
            .filter { $0.start >= cal.startOfDay(for: Date()) }
            .sorted { $0.start < $1.start }
        upcomingCount.stringValue = items.isEmpty ? "" : "\(items.count)"
        if items.isEmpty {
            let holder = NSStackView.vertical(spacing: 0, alignment: .leading)
            holder.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
            holder.addArrangedSubview(makeLabel("Нет ближайших событий", font: Theme.text(12), color: Instrument.inkFaint))
            upcoming.addArrangedSubview(holder)
            holder.widthAnchor.constraint(equalTo: upcoming.widthAnchor).isActive = true
            return
        }
        for event in items.prefix(20) {
            let row = PlanningRow(inset: NSEdgeInsets(top: 6, left: 4, bottom: 6, right: 4))
            row.content.spacing = 10

            let badge = NSStackView.vertical(spacing: 0, alignment: .centerX)
            let number = makeLabel("\(cal.component(.day, from: event.start))", font: Theme.text(15, .medium),
                                   color: Instrument.amber, align: .center)
            number.setContentCompressionResistancePriority(.required, for: .horizontal)
            let month = makeLabel(Self.format(event.start, "MMM"), font: DesignSystem.Text.caption.font, color: Theme.textDim)
            month.alignment = .center
            badge.addArrangedSubview(number)
            badge.addArrangedSubview(month)
            badge.widthAnchor.constraint(equalToConstant: 36).isActive = true

            let title = makeLabel(event.title, font: Theme.text(13), color: Instrument.inkDim)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let when = makeLabel(friendlyDate(event.start, withTime: false) + (event.allDay ? " · Весь день" : " · " + Self.format(event.start, "HH:mm")),
                                 font: Theme.text(11), color: Instrument.inkFaint)
            let text = NSStackView.vertical(spacing: 2, alignment: .leading)
            text.addArrangedSubview(title)
            text.addArrangedSubview(when)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            row.content.addArrangedSubview(badge)
            row.content.addArrangedSubview(text)
            row.identifier = NSUserInterfaceItemIdentifier(event.id)
            row.isSelected = selectedEventID == event.id
            row.setAccessibilitySelected(row.isSelected)
            row.setAccessibilityLabel(event.title + ", " + when.stringValue)
            row.onTap = { [weak self] in
                guard let self, let target = self.revealEvent(event.id) else { return }
                target.scrollToVisible(target.bounds)
                self.window?.makeFirstResponder(target)
            }
            configureEventActions(row, event: event)
            upcoming.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: upcoming.widthAnchor).isActive = true
        }
    }

    // MARK: Действия

    private func updateSelection(_ date: Date, eventID: String?) {
        selectedDay = date
        shownMonth = date
        selectedEventID = eventID
        guard preview == nil else { return }
        let defaults = UserDefaults.standard
        defaults.set(date, forKey: "nora_calendar_selected_day")
        defaults.set(date, forKey: "nora_calendar_month")
        defaults.set(eventID, forKey: "nora_calendar_selected_event")
    }

    private func select(_ date: Date, eventID: String? = nil) {
        updateSelection(date, eventID: eventID)
        // Перерисовка — после щелчка: ячейка ещё обрабатывает событие.
        DispatchQueue.main.async { [weak self] in self?.render(Monitor.shared) }
    }

    private func addEvent(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, preview == nil else { return }
        let calendar = Calendar.current
        let allDay = allDayButton.state == .on
        let time = calendar.dateComponents([.hour, .minute], from: timePicker.dateValue)
        let day = calendar.startOfDay(for: selectedDay)
        let start = allDay ? day : calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                                  second: 0, of: day) ?? day
        if AppleEventsCalendar.shared.confirm(text, on: start, allDay: allDay, allowLocal: true, restore: { [weak self] in
            if self?.quickInput.field.stringValue.isEmpty == true { self?.quickInput.field.stringValue = text }
        }) { return }
        Monitor.shared.addEvent(text, on: start, allDay: allDay)
        Motion.press(quickInput)
        render(Monitor.shared)
        window?.makeFirstResponder(quickInput.field)
    }

    @objc private func changeTimeMode() {
        timePicker.isHidden = allDayButton.state == .on
    }

    private func configureEventActions(_ row: PlanningRow, event: Monitor.EventItem) {
        guard preview == nil, !event.id.hasPrefix("ek:") else { return }
        row.onDelete = { [weak self] in self?.removeEvent(event.id) }
        row.menuProvider = { [weak self] in
            guard let self else { return nil }
            let menu = NSMenu()
            let remove = menu.addItem(withTitle: "Удалить событие", action: #selector(self.removeEventMenu(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = event.id
            return menu
        }
    }

    @objc private func removeEventMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { removeEvent(id) }
    }

    private func removeEvent(_ id: String) {
        guard preview == nil, let index = Monitor.shared.events.firstIndex(where: { $0.id == id }) else { return }
        Monitor.shared.removeEvent(at: index)
        render(Monitor.shared)
    }

    private func prevMonth() {
        shownMonth = Calendar.current.date(byAdding: .month, value: -1, to: shownMonth) ?? shownMonth
        if preview == nil { UserDefaults.standard.set(shownMonth, forKey: "nora_calendar_month") }
        render(Monitor.shared)
    }

    private func nextMonth() {
        shownMonth = Calendar.current.date(byAdding: .month, value: 1, to: shownMonth) ?? shownMonth
        if preview == nil { UserDefaults.standard.set(shownMonth, forKey: "nora_calendar_month") }
        render(Monitor.shared)
    }

    private func goToday() {
        select(Date())
    }

    // MARK: Форматы

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    private static func eventsCount(_ n: Int) -> String {
        if n == 0 { return "событий нет" }
        let word = n % 10 == 1 && n % 100 != 11 ? "событие"
            : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? "события" : "событий")
        return "\(n) \(word)"
    }
}

// MARK: - Ячейка дня

/// Клетка мини-месяца: число моноширинным, отметка события точкой снизу.
/// Выбранный день залит сигнальным цветом, сегодняшний — сигнальной цифрой.
private final class DayCell: InstrumentActionView {

    private let number: NSTextField
    private let dot = NSView()
    private let isToday: Bool
    private let hasEvents: Bool
    private let selected: Bool
    private var hovering = false
    private var tracking: NSTrackingArea?

    init(number value: Int, hasEvents: Bool, isToday: Bool, isSelected: Bool) {
        self.isToday = isToday
        self.hasEvents = hasEvents
        selected = isSelected
        number = makeLabel("\(value)", font: Theme.text(13, .medium), color: Instrument.ink, align: .center)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = NoraUI.Radius.control
        layer?.cornerCurve = .continuous
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilitySelected(isSelected)
        if hasEvents { setAccessibilityHelp("Есть события") }
        addSubview(number)
        dot.wantsLayer = true
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.layer?.cornerRadius = 1.5
        dot.isHidden = !hasEvents
        addSubview(dot)
        heightAnchor.constraint(equalToConstant: max(DesignSystem.ControlSize.compact.rawValue, DesignSystem.workspaceTarget)).isActive = true
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; refresh() }
    override func mouseExited(with event: NSEvent) { hovering = false; refresh() }

    override func layout() {
        super.layout()
        let dotSize: CGFloat = hasEvents ? 3 : 0
        let line = ceil(number.intrinsicContentSize.height)
        number.frame = NSRect(x: 0, y: round((bounds.height - line + dotSize) / 2), width: bounds.width, height: line)
        dot.frame = NSRect(x: (bounds.width - dotSize) / 2, y: 3, width: dotSize, height: dotSize)
    }

    private func refresh() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.off ? 0 : 0.09)
        layer?.backgroundColor = (selected ? Instrument.amber
                                   : hovering ? Instrument.hover : NSColor.clear).cgColor
        CATransaction.commit()
        number.textColor = selected ? Theme.accentInk
            : (isToday ? Instrument.amber : (hovering ? Instrument.ink : Instrument.inkDim))
        dot.layer?.backgroundColor = (selected ? Theme.accentInk
                                      : (isToday ? Instrument.amber : Instrument.amber.withAlphaComponent(0.65))).cgColor
        needsLayout = true
    }
}

private extension String {
    /// «октябрь 2026» → «Октябрь 2026».
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Строка календаря и дел с общим поведением при наведении, выборе и управлении клавиатурой.
final class PlanningRow: HoverRowView {
    let content = NSStackView.horizontal(spacing: NoraUI.Space.small)
    var onDelete: (() -> Void)?

    init(inset: NSEdgeInsets) {
        super.init()
        selectionColor = Theme.selectionTint(0.16)
        content.alignment = .centerY
        addSubview(content)
        content.pin(to: self, insets: inset)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        focusRingType = .exterior
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: NoraUI.Radius.control, yRadius: NoraUI.Radius.control).fill()
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if [51, 117].contains(event.keyCode), let onDelete { onDelete(); return }
        if [" ", "\r"].contains(event.charactersIgnoringModifiers ?? ""), accessibilityPerformPress() { return }
        super.keyDown(with: event)
    }
    override func accessibilityPerformPress() -> Bool {
        guard let onTap else { return false }
        onTap()
        return true
    }
}
