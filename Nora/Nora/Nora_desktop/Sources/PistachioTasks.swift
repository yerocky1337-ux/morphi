import AppKit

enum PistachioDate {
    static func day(_ date: Date) -> String {
        let date = date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(.init(identifier: "ru_RU")))
        return date.prefix(1).uppercased() + date.dropFirst()
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(.init(identifier: "ru_RU")))
    }

    static func due(_ date: Date?) -> String {
        guard let date else { return "" }
        if Calendar.current.isDateInToday(date) { return time(date) }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(.init(identifier: "ru_RU"))) + " · " + time(date)
    }
}

/// A sheet is shared by the dashboard and the list. Never hold a row index across
/// a sheet, as synchronisation or another command can reorder the list.
@MainActor
final class PistachioEntryEditor: NSObject, NSTextFieldDelegate {
    private let box = NSAlert()
    private let field = NSTextField()
    private let dated = NSButton(checkboxWithTitle: "Указать срок", target: nil, action: nil)
    private let picker = NSDatePicker()
    private let priority = NSPopUpButton()
    private var isEvent = false

    func present(on window: NSWindow?, event: Bool = false, editing: Monitor.TodoItem? = nil,
                 filter: PistachioTaskFilter = .today, afterSave: @escaping (String?) -> Void) {
        guard !AppLock.shared.isLocked, let window, window.attachedSheet == nil else { return }
        isEvent = event
        box.messageText = event ? "Новое событие" : (editing == nil ? "Новая задача" : "Изменить задачу")
        box.addButton(withTitle: editing == nil ? "Добавить" : "Сохранить")
        box.addButton(withTitle: "Отмена")
        field.stringValue = editing?.text ?? ""
        field.placeholderString = event ? "Название события" : "Что нужно сделать?"
        field.setAccessibilityLabel(field.placeholderString)
        field.delegate = self
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.addArrangedSubview(field)
        field.widthAnchor.constraint(equalToConstant: 340).isActive = true
        field.heightAnchor.constraint(equalToConstant: 29).isActive = true
        dated.title = event ? "Весь день" : "Указать срок"
        dated.target = self
        dated.action = #selector(updateDate)
        dated.state = editing?.due != nil || (!event && filter == .upcoming) ? .on : .off
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerMode = .single
        let calendar = Calendar.current
        let next = calendar.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        let proposed = filter == .upcoming ? (calendar.date(byAdding: .day, value: 1, to: Date()) ?? next) : next
        picker.dateValue = editing?.due ?? proposed
        picker.setAccessibilityLabel(event ? "Дата события" : "Срок задачи")
        stack.addArrangedSubview(dated)
        stack.addArrangedSubview(picker)
        if !event {
            priority.addItems(withTitles: ["Низкий приоритет", "Обычный приоритет", "Важно"])
            priority.selectItem(at: editing?.priority ?? (filter == .important ? 2 : 1))
            priority.setAccessibilityLabel("Приоритет")
            stack.addArrangedSubview(priority)
        }
        updateDate()
        validateTitle()
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        box.accessoryView = stack
        box.window.initialFirstResponder = field
        box.beginSheetModal(for: window) { [self] response in
            defer { field.delegate = nil }
            guard !AppLock.shared.isLocked, response == .alertFirstButtonReturn else { return }
            let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            let monitor = Monitor.shared
            let chosen = picker.dateValue
            let date = calendar.date(from: calendar.dateComponents([.era, .year, .month, .day, .hour, .minute], from: chosen)) ?? chosen
            var savedID: String?
            if event {
                let allDay = dated.state == .on
                monitor.addEvent(title, on: allDay ? calendar.startOfDay(for: date) : date, allDay: allDay)
            } else {
                let due = dated.state == .on ? date : nil
                let selected = priority.indexOfSelectedItem
                if let editing {
                    monitor.editTodo(editing.id, text: title, due: due, priority: selected)
                    savedID = editing.id
                } else {
                    savedID = monitor.addTodo(title, due: due, priority: selected)
                }
            }
            afterSave(savedID)
        }
    }

    @objc private func updateDate() {
        picker.isEnabled = isEvent || dated.state == .on
        picker.datePickerElements = isEvent && dated.state == .on ? [.yearMonthDay] : [.yearMonthDay, .hourMinute]
    }
    private func validateTitle() {
        box.buttons.first?.isEnabled = !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    func controlTextDidChange(_ obj: Notification) { validateTitle() }
}

final class PistachioTaskRow: PistachioButton {
    let item: Monitor.TodoItem
    var style: PistachioStyle = .pistachio
    var drawsSeparator = true
    var showsDue = true
    var selectedForSearch = false
    init(_ item: Monitor.TodoItem, toggle: @escaping () -> Void) {
        self.item = item
        super.init(item.text) { _ in toggle() }
        identifier = NSUserInterfaceItemIdentifier(item.id)
        let due = PistachioDate.due(item.due)
        toolTip = [item.text, due, item.priority == 2 ? "Важно" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        setAccessibilityLabel(toolTip)
        setAccessibilityRole(.checkBox)
        setAccessibilityValue(item.done ? 1 : 0)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let onDark = style == .precision || style == .spatial
        let ink = onDark ? Pistachio.color(0xF5F7F1) : Pistachio.ink
        let muted = onDark ? Pistachio.color(0xBDC8B5) : Pistachio.muted
        let accent = onDark ? Pistachio.lime : Pistachio.green
        let row = bounds
        if selectedForSearch || isHighlighted || hovering {
            Pistachio.fill(row, radius: 8, color: (selectedForSearch ? accent : ink).withAlphaComponent(selectedForSearch ? 0.13 : 0.06))
        }
        if drawsSeparator {
            (onDark ? ink.withAlphaComponent(0.16) : Pistachio.line).setFill()
            NSRect(x: 0, y: row.maxY - 1, width: row.width, height: 1).fill()
        }
        let d: CGFloat = showsDue ? 22 : 20
        let ring = NSRect(x: 1, y: row.midY - d / 2, width: d, height: d)
        let circle = NSBezierPath(ovalIn: ring.insetBy(dx: 0.5, dy: 0.5))
        if item.done {
            (onDark ? Pistachio.lime : Pistachio.selection).setFill()
            circle.fill()
            if let icon = Pistachio.icon("Check") {
                Pistachio.paint(icon, color: onDark ? Pistachio.onLime : Pistachio.green, in: ring.insetBy(dx: 4, dy: 4))
            }
        } else {
            (item.priority == 2 ? accent : muted).setStroke()
            circle.lineWidth = item.priority == 2 ? 2 : 1
            circle.stroke()
        }
        let due = showsDue ? PistachioDate.due(item.due) : ""
        let padding: CGFloat = due.isEmpty ? 3 : (due.count > 6 ? 168 : 67)
        let x: CGFloat = showsDue ? 40 : 34
        Pistachio.drawText(item.text, in: NSRect(x: x, y: 0, width: row.width - x - padding, height: row.height),
                           font: Pistachio.font(16), ink: item.done ? muted : ink, strike: item.done)
        if !due.isEmpty {
            let overdue = !item.done && (item.due ?? .distantFuture) < Date()
            let color = overdue ? Pistachio.color(Theme.isLight ? 0xA13D32 : 0xFFAA9C) : muted
            Pistachio.drawText(due, in: row.insetBy(dx: 6, dy: 0), font: Pistachio.font(14), ink: color, alignment: .right)
        }
    }
}

final class PistachioTasks: PistachioCanvas {
    private let heading = Pistachio.label("", 30, .bold)
    private let day = Pistachio.label("", 16, .regular, Pistachio.muted)
    private let summary = Pistachio.label("", 14, .regular, Pistachio.muted, alignment: .right)
    private let scroll = NSScrollView()
    private let list = PistachioCanvas()
    private let add = PistachioButton("Добавить задачу", icon: "Plus", kind: .quiet)
    private let done = PistachioButton("Выполнено", icon: "ChevronDown", kind: .action)
    private let empty = Pistachio.label("", 16, .regular, Pistachio.muted)
    private let key = "nora_pistachio_filter"
    private var filter = PistachioTaskFilter.today
    private var expanded = true
    private var ratio: CGFloat = 0
    private var rows: [PistachioTaskRow] = []
    private var snapshot: [Monitor.TodoItem] = []
    private var today: Date?
    private var focusID: String?
    private var pendingCount = 0
    private var completedCount = 0
    private let filterButton = PistachioButton("Фильтры", icon: "ListFilter", kind: .action)
    private let plus = PistachioButton("Новая задача", icon: "Plus", kind: .primary)

    func header() -> PistachioHeader { PistachioHeader("Задачи", actions: [filterButton, plus]) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        filter = PistachioTaskFilter(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .today
        filterButton.glyphColor = Pistachio.muted
        filterButton.run = { [weak self] button in self?.filters().presentPistachio(from: button) }
        add.alignLeading = true
        add.font = Pistachio.font(16)
        add.leading = 2
        plus.run = { [weak self] _ in self?.create() }
        add.run = plus.run
        done.font = Pistachio.font(18, .bold)
        done.glyphColor = Pistachio.muted
        done.alignLeading = true
        done.leading = 0
        done.run = { [weak self] _ in
            guard let self else { return }
            self.expanded.toggle()
            self.refresh(Monitor.shared, force: true)
        }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        list.mount(add, done, empty)
        mount(heading, day, summary, scroll)
        refresh(Monitor.shared)
    }
    required init?(coder: NSCoder) { nil }

    private func filters() -> NSMenu {
        let menu = NSMenu()
        for option in PistachioTaskFilter.allCases {
            menu.pistachioAction(option.title, checked: option == filter) { [weak self] in
                self?.select(option)
                if let self { UserDefaults.standard.set(option.rawValue, forKey: self.key) }
            }
        }
        return menu
    }
    private func select(_ option: PistachioTaskFilter) {
        filter = option
        expanded = true
        focusID = nil
        scroll.contentView.scroll(to: .zero)
        refresh(Monitor.shared, force: true)
    }

    func create(_ editing: Monitor.TodoItem? = nil) {
        PistachioEntryEditor().present(on: window, editing: editing, filter: filter) { [weak self] savedID in
            guard let self else { return }
            self.refresh(Monitor.shared)
            if let savedID { _ = self.reveal(savedID) }
        }
    }

    func reveal(_ id: String) -> NSView? {
        guard Monitor.shared.todos.contains(where: { $0.id == id }) else { return nil }
        if !rows.contains(where: { $0.item.id == id }) { select(.all) }
        focusID = id
        refresh(Monitor.shared, force: true)
        layoutSubtreeIfNeeded()
        let row = rows.first { $0.item.id == id }
        if let row { row.scrollToVisible(row.bounds) }
        return row
    }

    private func toggle(_ id: String) {
        let monitor = Monitor.shared
        guard !AppLock.shared.isLocked, let index = monitor.todos.firstIndex(where: { $0.id == id }) else { return }
        let previous = rows.firstIndex { $0.item.id == id }
        let keyFocus = window?.firstResponder as? PistachioTaskRow
        focusID = nil
        monitor.toggleTodo(index, done: !monitor.todos[index].done)
        refresh(monitor)
        if keyFocus != nil, let previous, !rows.isEmpty {
            window?.makeFirstResponder(rows[min(rows.count - 1, previous)])
        }
    }

    private func actions(for item: Monitor.TodoItem) -> NSMenu {
        let menu = NSMenu()
        menu.pistachioAction(item.done ? "Вернуть в работу" : "Выполнить") { [weak self] in self?.toggle(item.id) }
        menu.pistachioAction("Изменить…") { [weak self] in self?.create(item) }
        menu.addItem(.separator())
        menu.pistachioAction("Удалить") { [weak self] in
            let monitor = Monitor.shared
            guard !AppLock.shared.isLocked, let index = monitor.todos.firstIndex(where: { $0.id == item.id }) else { return }
            monitor.removeTodo(index)
            self?.refresh(monitor)
        }
        return menu
    }

    func refresh(_ monitor: Monitor, force: Bool = false) {
        let now = Date()
        let start = Calendar.current.startOfDay(for: now)
        guard force || today != start || snapshot != monitor.todos else { return }
        snapshot = monitor.todos
        today = start
        let items = snapshot.filter { filter.includes(due: $0.due, priority: $0.priority, done: $0.done, completedAt: $0.completedAt, now: now) }
        pendingCount = items.filter { !$0.done }.count
        completedCount = items.count - pendingCount
        ratio = items.isEmpty ? 0 : CGFloat(completedCount) / CGFloat(items.count)
        heading.stringValue = filter.title
        day.stringValue = PistachioDate.day(now)
        summary.stringValue = "\(completedCount) из \(items.count) выполнено"
        filterButton.active = filter != .today
        filterButton.setAccessibilityValue(filter.title)
        rows.forEach { $0.removeFromSuperview() }
        rows = []
        let includeDone = expanded || filter == .completed
        for item in items.filter({ !$0.done }) + (includeDone ? items.filter(\.done) : []) {
            let row = PistachioTaskRow(item) { [weak self] in self?.toggle(item.id) }
            row.selectedForSearch = item.id == focusID
            row.menu = actions(for: item)
            list.mount(row)
            rows.append(row)
        }
        add.isHidden = filter == .completed
        done.isHidden = completedCount == 0 || filter == .completed
        done.glyph = expanded ? "ChevronDown" : "chevron.right"
        done.setAccessibilityValue(expanded ? "Развёрнуто" : "Свёрнуто")
        empty.stringValue = filter == .completed ? "Выполненных задач пока нет" : "Здесь пока нет задач"
        empty.isHidden = !items.isEmpty
        needsDisplay = true
        needsLayout = true
    }

    private var edge: CGFloat { max(32, (bounds.width - min(980, bounds.width * 0.844)) / 2) }
    override func layout() {
        super.layout()
        let w = bounds.width - 2 * edge, h = bounds.height
        guard w > 0 else { return }
        heading.place(edge, 36, w - 252, 41)
        day.place(edge, 84, w - 220, 25)
        summary.place(edge + w - 235, 44, 230, 22)
        scroll.place(edge, 134, w, h - 152)
        var y: CGFloat = 0
        let unit: CGFloat = max(65, ceil(Pistachio.font(16).pointSize * 3.2))
        if !empty.isHidden { empty.place(0, 0, w, unit); y += unit }
        for row in rows.prefix(pendingCount) {
            row.drawsSeparator = y + unit < CGFloat(pendingCount) * unit
            row.place(0, y, w, unit)
            y += unit
        }
        if !add.isHidden { add.place(0, y + 9, w, 44); y += 84 }
        if !done.isHidden { done.place(0, y + 11, w, 50); y += 71 }
        for row in rows.dropFirst(pendingCount) {
            row.place(0, y, w, unit)
            y += unit
        }
        list.place(0, 0, w, max(y + 16, h - 152))
    }
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width - 2 * edge
        let track = NSRect(x: edge + w - 171, y: 84, width: 171, height: 8)
        Pistachio.fill(track, radius: 4, color: Pistachio.sidebar)
        Pistachio.fill(NSRect(x: track.minX, y: track.minY, width: ratio * track.width, height: track.height),
                       radius: 4, color: Pistachio.lime)
        Pistachio.line.setFill()
        NSRect(x: edge, y: 133, width: w, height: 1).fill()
    }
}
