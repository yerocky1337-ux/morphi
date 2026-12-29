import AppKit

@MainActor private extension PistachioStyle {
    var dark: Bool { self == .precision || self == .spatial }
    var ink: NSColor { dark ? Pistachio.color(0xF5F7F1) : Pistachio.ink }
    var secondary: NSColor { dark ? Pistachio.color(0xC0C9B9) : Pistachio.muted }
    var accent: NSColor { dark ? Pistachio.lime : Pistachio.green }
    var rule: NSColor { dark ? ink.withAlphaComponent(0.17) : Pistachio.line }
}

private final class PistachioCalendarRow: PistachioButton {
    private let time: String
    private let slot: Int
    private let style: PistachioStyle
    private let start: Date?
    var drawsRule = true
    init(_ item: Monitor.EventItem, index: Int, style: PistachioStyle) {
        time = item.allDay ? "День" : PistachioDate.time(item.start)
        start = item.allDay ? nil : item.start
        slot = index
        self.style = style
        super.init(item.title) { _ in Pistachio.open(15) }
        toolTip = (item.allDay ? "Весь день" : time) + " · " + item.title
        setAccessibilityLabel(toolTip)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        if isHighlighted || hovering {
            Pistachio.fill(bounds, radius: 8, color: style.ink.withAlphaComponent(0.06))
        }
        let color = slot == 1 ? Pistachio.color(0xD97F99) : style.accent
        let tick: CGFloat = max(58, Pistachio.font(15).pointSize * 3.8)
        Pistachio.drawText(time, in: NSRect(x: 0, y: 0, width: tick - 4, height: h),
                           font: Pistachio.font(15), ink: style.secondary)
        Pistachio.fill(NSRect(x: tick, y: h / 2 - 11, width: 4, height: 22), radius: 2, color: color)
        let space: CGFloat = style == .precision ? 180 : 0
        Pistachio.drawText(title, in: NSRect(x: tick + 18, y: 0, width: w - tick - space - 18, height: h),
                           font: Pistachio.font(16), ink: style.ink)
        if let start, space > 0 {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Locale(identifier: "ru_RU")
            let delay = start.timeIntervalSinceNow
            let soon = delay >= 0 && delay < 15 * 60
            Pistachio.drawText(soon ? "Скоро" : formatter.localizedString(for: start, relativeTo: Date()),
                               in: bounds, font: Pistachio.font(14), ink: soon ? style.accent : style.secondary, alignment: .right)
        }
        if drawsRule {
            style.rule.setFill()
            NSRect(x: 0, y: h - 1, width: w, height: 1).fill()
        }
    }
}

private final class PistachioDayColumn: PistachioCanvas {
    private let calendar: Bool
    private let heading: PistachioButton
    private let plus: PistachioButton
    private let blank: PistachioButton
    private var style = PistachioStyle.pistachio
    private var entries: [PistachioButton] = []
    private var tasks: [Monitor.TodoItem] = []
    private var events: [Monitor.EventItem] = []
    private var lastMinute = -1
    var add: (() -> Void)?
    var changed: (() -> Void)?

    init(calendar: Bool) {
        self.calendar = calendar
        heading = PistachioButton(calendar ? "Календарь" : "Задачи", kind: .action) { _ in
            Pistachio.open(calendar ? 15 : 14)
        }
        plus = PistachioButton(calendar ? "Открыть календарь" : "Добавить задачу", icon: calendar ? "ArrowUpRight" : "Plus")
        blank = PistachioButton(calendar ? "Добавить событие" : "Добавить задачу", icon: "Plus", kind: .quiet)
        super.init(frame: .zero)
        plus.run = { [weak self] _ in
            if calendar { Pistachio.open(15) } else { self?.add?() }
        }
        for item in [heading, blank] { item.alignLeading = true; item.leading = 0 }
        blank.run = { [weak self] _ in self?.add?() }
        mount(heading, plus, blank)
        if calendar {
            let menu = NSMenu()
            menu.pistachioAction("Добавить событие…") { [weak self] in self?.add?() }
            menu.pistachioAction("Открыть календарь") { Pistachio.open(15) }
            heading.menu = menu
            plus.menu = menu
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel(heading.title)
    }
    required init?(coder: NSCoder) { nil }

    func apply(style next: PistachioStyle, tasks newTasks: [Monitor.TodoItem] = [], events newEvents: [Monitor.EventItem] = []) {
        let minute = Int(Date().timeIntervalSince1970 / 60)
        guard next != style || newTasks != tasks || newEvents != events || lastMinute == -1 else {
            if minute != lastMinute && next == .precision { entries.forEach { $0.needsDisplay = true }; lastMinute = minute }
            return
        }
        lastMinute = minute
        tasks = newTasks
        events = newEvents
        style = next
        heading.foreground = style.ink
        heading.font = style == .editorial ? NSFont(name: "Georgia", size: 29) : Pistachio.font(21, .bold)
        heading.needsDisplay = true
        if calendar {
            plus.glyph = "ArrowUpRight"
            plus.toolTip = "Открыть календарь"
            plus.setAccessibilityLabel(plus.toolTip)
        }
        plus.foreground = style.secondary
        plus.needsDisplay = true
        blank.foreground = style.accent
        entries.forEach { $0.removeFromSuperview() }
        entries = []
        if calendar {
            for (index, item) in events.enumerated() {
                let row = PistachioCalendarRow(item, index: index, style: next)
                row.drawsRule = index < events.count - 1
                entries.append(row)
            }
        } else {
            for (index, item) in tasks.enumerated() {
                let row = PistachioTaskRow(item) { [weak self] in
                    let m = Monitor.shared
                    guard !AppLock.shared.isLocked, let i = m.todos.firstIndex(where: { $0.id == item.id }) else { return }
                    m.toggleTodo(i, done: !m.todos[i].done)
                    self?.changed?()
                }
                row.style = style
                row.showsDue = false
                row.drawsSeparator = index < tasks.count - 1
                entries.append(row)
            }
        }
        for row in entries { mount(row) }
        let noContent = entries.isEmpty
        blank.isHidden = !noContent || next == .pistachio
        if noContent && next == .pistachio {
            let empty = PistachioButton(calendar ? "Сегодня нет событий" : "Задач на сегодня нет", kind: .action)
            empty.foreground = style.secondary
            empty.alignLeading = true
            empty.leading = 0
            empty.run = heading.run
            entries.append(empty)
            mount(empty)
        }
        needsDisplay = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let panel = style.hasLandscape
        let pad: CGFloat = panel ? (style == .spatial ? 33 : 26) : 0
        let top: CGFloat = panel ? (style == .spatial ? 24 : 20) : 0
        let gap: CGFloat = style == .pistachio ? 12 : (panel ? 10 : 1)
        let width = bounds.width - 2 * pad
        let y = top + 44 + gap
        heading.place(pad, top, width - 44, 44)
        plus.place(pad + width - 44, top, 44, 44)
        blank.place(pad, y, width, 52)
        let unit = max(44, floor((bounds.height - y - top * 0.75) / 3))
        for (i, row) in entries.enumerated() {
            row.place(pad, y + CGFloat(i) * unit, width, unit)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard style.hasLandscape else { return }
        let spatial = style == .spatial
        let fill = spatial ? Pistachio.color(0x10210E) : (Theme.isLight ? Pistachio.color(0xF5FAEE) : Pistachio.surface)
        let color = Glass.prefersSolid ? fill : fill.withAlphaComponent(spatial ? 0.8 : 0.85)
        Pistachio.fill(bounds, radius: spatial ? 38 : 28, color: color, border: .white.withAlphaComponent(spatial ? 0.4 : 0.67))
    }
}

private final class PistachioPrompt: PistachioCanvas, NSTextFieldDelegate {
    private let field = NSTextField()
    private let logo = NoraFlowLogo(frame: .zero)
    private let mic = PistachioButton("Голосовой режим", icon: "Mic", kind: .round)
    var submit: ((String) -> Bool)?
    var style = PistachioStyle.pistachio {
        didSet {
            field.appearance = NSAppearance(named: style.dark || !Theme.isLight ? .darkAqua : .aqua)
            field.textColor = style.ink
            field.placeholderAttributedString = NSAttributedString(
                string: style == .precision ? "Введите команду или спросите Нору…" : "Спросите Нору…",
                attributes: [.foregroundColor: style.secondary, .font: Pistachio.font(17)]
            )
            logo.ink = style.accent
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.font = Pistachio.font(17)
        field.focusRingType = .none
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.setAccessibilityLabel("Спросите Нору")
        field.target = self
        field.action = #selector(send)
        field.delegate = self
        field.cell?.sendsActionOnEndEditing = false
        mic.run = { [weak self] _ in
            guard let self else { return }
            if self.text.isEmpty { NotificationCenter.default.post(name: .pistachioVoice, object: nil) }
            else { self.send() }
        }
        mount(logo, field, mic)
    }
    required init?(coder: NSCoder) { nil }
    private var text: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(field) }
    @objc private func send() {
        guard !AppLock.shared.isLocked, !text.isEmpty, submit?(text) == true else { return }
        field.stringValue = ""
        updateButton()
    }
    func controlTextDidChange(_ obj: Notification) { updateButton() }
    private func updateButton() {
        mic.glyph = text.isEmpty ? "Mic" : "ArrowUp"
        mic.toolTip = text.isEmpty ? "Голосовой режим" : "Отправить"
        mic.setAccessibilityLabel(mic.toolTip)
    }
    func refresh(_ m: Monitor) { logo.update(.current(m), level: m.inputLevel) }
    override func layout() {
        super.layout()
        let center = bounds.midY
        logo.place(17, center - 18, 36, 36)
        let th = max(25, field.intrinsicContentSize.height)
        field.place(64, center - th / 2, bounds.width - 137, th)
        mic.place(bounds.width - 57, center - 22, 44, 44)
    }
    override func draw(_ dirtyRect: NSRect) {
        let color = style.dark ? Pistachio.color(style == .precision ? 0x202520 : 0x243326) : Pistachio.surface
        let radius: CGFloat = style == .precision ? 11 : (style == .pistachio ? 20 : bounds.height / 2)
        let alpha: CGFloat = style == .glass && !Glass.prefersSolid ? 0.9 : 1
        let featured = style == .pistachio && !DesignSystem.increasedContrast
        let edge = featured ? Pistachio.green.withAlphaComponent(0.28) : style.rule
        if featured && !Glass.prefersSolid {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -3)
            shadow.shadowBlurRadius = 9
            shadow.shadowColor = Pistachio.green.withAlphaComponent(0.10)
            shadow.set()
        }
        Pistachio.fill(bounds.insetBy(dx: 0, dy: featured ? 2 : 0), radius: radius,
                       color: featured ? Pistachio.bubble : color.withAlphaComponent(alpha), border: edge)
        if featured && !Glass.prefersSolid { NSGraphicsContext.restoreGraphicsState() }
    }
}

final class PistachioOverview: PistachioCanvas {
    private let notices = NotificationSubscriptions()
    private let name = PistachioButton("Обзор", kind: .action)
    private let find = PistachioButton("Поиск по Норе", icon: "Search")
    private let options = PistachioButton("Вид обзора", icon: "slider.horizontal.3")
    private let connection = PistachioButton("Связь с сервером", icon: "circle.fill", kind: .action)
    private let weather = PistachioButton("Погода", icon: "CloudSun", kind: .action)
    private let logo = NoraFlowLogo(frame: .zero)
    private let date = Pistachio.label("", 16)
    private let greeting = Pistachio.label("", 44, .bold)
    private let prompt = PistachioPrompt(frame: .zero)
    private let agenda = PistachioDayColumn(calendar: true)
    private let tasks = PistachioDayColumn(calendar: false)
    private let addEvent = PistachioButton("Добавить событие", icon: "calendar.badge.plus", kind: .quiet)
    private let addTask = PistachioButton("Добавить задачу", icon: "Plus", kind: .quiet)
    private var style = PistachioStyle.pistachio
    private var banner = NSRect.zero
    private var margin: CGFloat = 0
    private var previousMinute = -1
    private var weatherAttempt: Date?
    var onSubmit: ((String) -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        mount(name, find, options, connection, weather, logo, date, greeting, prompt, agenda, tasks, addEvent, addTask)
        name.run = { button in Pistachio.styleMenu().presentPistachio(from: button) }
        name.toolTip = "Вид обзора"
        find.run = { _ in NotificationCenter.default.post(name: .pistachioFind, object: nil) }
        options.run = { [weak self] button in
            let menu = Pistachio.appearanceMenu()
            menu.addItem(.separator())
            menu.pistachioAction("Добавить событие…") { [weak self] in self?.create(event: true) }
            menu.pistachioAction("Добавить задачу…") { [weak self] in self?.create(event: false) }
            menu.pistachioAction("Быстрый старт…") { [weak self] in self?.showQuickStart() }
            menu.pistachioAction("Инструменты…") { Pistachio.open(WorkspaceNavigation.quickTools) }
            menu.presentPistachio(from: button)
        }
        connection.run = { _ in Pistachio.open(WorkspaceNavigation.home) }
        connection.glyphSize = 9
        connection.font = Pistachio.font(13)
        weather.run = { _ in Pistachio.open(6) }
        weather.glyphSize = 25
        weather.font = Pistachio.font(18)
        for link in [addEvent, addTask] {
            link.alignLeading = true
            link.leading = 1
            link.glyphSize = 17
        }
        addEvent.run = { [weak self] _ in self?.create(event: true) }
        addTask.run = { [weak self] _ in self?.create(event: false) }
        agenda.add = { [weak self] in self?.create(event: true) }
        tasks.add = { [weak self] in self?.create(event: false) }
        tasks.changed = { [weak self] in self?.refresh(Monitor.shared) }
        prompt.submit = { [weak self] text in self?.onSubmit?(text) == true }
        notices.observe(PistachioStyle.didChange) { [weak self] in self?.applyStyle() }
        applyStyle()
    }
    required init?(coder: NSCoder) { nil }

    private func create(event: Bool) {
        PistachioEntryEditor().present(on: window, event: event) { [weak self] _ in self?.refresh(Monitor.shared) }
    }

    func showQuickStart() {
        guard !AppLock.shared.isLocked, let window else { return }
        let dialog = NSAlert()
        dialog.messageText = "Быстрый старт"
        dialog.informativeText = "Введите «Который час?» на Обзоре и нажмите Return. Простые команды работают без ИИ.\n\nДля разговора нажмите микрофон. Поиск по Норе открывается по ⌘K. В меню «Вид» можно выбрать другой вид обзора."
        dialog.addButton(withTitle: "Понятно")
        dialog.addButton(withTitle: "Настроить ИИ")
        dialog.addButton(withTitle: "Команды")
        dialog.beginSheetModal(for: window) { response in
            guard !AppLock.shared.isLocked else { return }
            if response == .alertSecondButtonReturn { SettingsWindow.shared.show(tab: "ИИ") }
            if response == .alertThirdButtonReturn { Pistachio.open(19) }
        }
    }

    private func applyStyle() {
        style = .preferred()
        prompt.style = style
        let organic = style == .organic, spatial = style == .spatial, editorial = style == .editorial
        name.title = organic ? "nora" : editorial ? "ОБЗОР" : "Обзор"
        name.font = Pistachio.font(organic ? 29 : editorial ? 13 : 19, .bold)
        name.foreground = style.ink
        name.alignLeading = style != .glass
        name.leading = 0
        name.needsDisplay = true
        greeting.alignment = spatial ? .center : .left
        date.alignment = spatial ? .center : editorial ? .right : .left
        let heroInk = organic ? Pistachio.color(0x1C3013) : style.ink
        date.textColor = organic || spatial || style == .glass ? heroInk : style.secondary
        date.font = Pistachio.font(style == .precision || editorial ? 15 : 17)
        greeting.textColor = heroInk
        weather.foreground = heroInk
        weather.needsDisplay = true
        logo.ink = organic ? Pistachio.color(0x416A32) : Pistachio.color(0xE2FFB2)
        logo.isHidden = !(organic || spatial)
        find.isHidden = ![.pistachio, .glass].contains(style)
        options.isHidden = ![.pistachio, .glass, .organic].contains(style)
        addEvent.isHidden = style != .pistachio
        addTask.isHidden = style != .pistachio
        connection.isHidden = style != .precision
        refresh(Monitor.shared)
        needsLayout = true
        needsDisplay = true
    }

    func refresh(_ monitor: Monitor) {
        guard !AppLock.shared.isLocked else { return }
        let now = Date(), cal = Calendar.current
        let minute = Int(now.timeIntervalSince1970 / 60)
        if previousMinute != minute {
            previousMinute = minute
            let hour = cal.component(.hour, from: now)
            date.stringValue = PistachioDate.day(now)
            greeting.stringValue = hour < 5 ? "Доброй ночи!" : hour < 12 ? "Доброе утро!" : hour < 18 ? "Добрый день!" : "Добрый вечер!"
            needsLayout = true
        }
        let displayed = window?.isVisible == true && monitor.visibleSection?() == 0
        if Monitor.isDemo && monitor.weatherReport == nil { monitor.refreshWeather() }
        if displayed && !Monitor.isDemo && monitor.isSectionEnabled(6) && !monitor.weatherLoading
            && now.timeIntervalSince(monitor.weatherUpdated ?? .distantPast) > 1800
            && now.timeIntervalSince(weatherAttempt ?? .distantPast) > 300 {
            weatherAttempt = now
            monitor.refreshWeather()
        }
        if displayed && !Monitor.isDemo && AppleEventsCalendar.shared.enabled {
            AppleEventsCalendar.shared.refresh(month: now)
        }
        let report = monitor.weatherReport.flatMap { $0.city == monitor.weatherCity ? $0 : nil }
        let forecast = report.map { "\($0.temp)°  \($0.city)" } ?? (monitor.weatherLoading ? "Погода…" : "Погода")
        if weather.title != forecast {
            weather.title = forecast
            weather.glyph = report?.symbol ?? "CloudSun"
            weather.toolTip = (report?.description ?? "Открыть погоду") + " · " + monitor.weatherCity
            weather.setAccessibilityLabel(forecast)
        }
        let connected = !Monitor.isDemo && (monitor.isMqttConnected || HomeSetup.shared.hasRecentResponse)
        let status = Monitor.isDemo ? "Деморежим" : connected ? "Сервер подключён" : "Связь с сервером"
        if connection.title != status {
            connection.title = status
            connection.foreground = connected ? Pistachio.lime : style.secondary
            connection.setAccessibilityLabel(status)
            connection.needsDisplay = true
        }
        logo.update(.current(monitor), level: monitor.inputLevel)
        prompt.refresh(monitor)
        let events = monitor.events(on: now) + (Monitor.isDemo ? [] : AppleEventsCalendar.shared.rows.filter {
            cal.isDate($0.start, inSameDayAs: now)
        })
        let ordered = events.sorted { left, right in
            if left.allDay != right.allDay { return left.allDay }
            return left.start < right.start
        }
        let upcoming = ordered.filter { $0.allDay || $0.start >= now }
        agenda.apply(style: style, events: upcoming.count >= 3 ? Array(upcoming.prefix(3)) : Array(ordered.suffix(3)))
        let today = monitor.todos.filter { item in
            if let due = item.due {
                return cal.isDate(due, inSameDayAs: now) || (!item.done && due < now)
            }
            return PistachioTaskFilter.today.includes(due: nil, priority: item.priority, done: item.done,
                                                       completedAt: item.completedAt, now: now, calendar: cal)
        }
        tasks.apply(style: style, tasks: Array(today.prefix(3)))
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        guard w > 0, h > 0 else { return }
        let center = w / 2
        let scale = min(1.14, max(0.775, h / 800))
        let t = max(0, (h - 912) / 2)
        let bottom = h - t
        let baseWidth: CGFloat = style.hasRail ? 1180 : 1100
        let gap = max(18, (w - baseWidth) / 2)
        let width = w - gap * 2
        let edges = min(width * 0.075, 70)
        func columns(_ x: CGFloat, _ y: CGFloat, _ gap: CGFloat, _ height: CGFloat) {
            let itemWidth = floor((w - x * 2 - gap) / 2)
            agenda.place(x, y, itemWidth, height)
            tasks.place(w - x - itemWidth, y, itemWidth, height)
        }
        func title(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight = .bold) {
            let name = greeting.stringValue
            let font = style == .editorial ? NSFont(name: "Georgia", size: size) ?? Pistachio.font(size) : Pistachio.font(size, weight)
            let measured = (name as NSString).size(withAttributes: [.font: font]).width + 4
            let adjusted = min(1, width / max(1, measured), size * 1.16 / font.pointSize) * font.pointSize
            greeting.font = NSFontManager.shared.convert(font, toSize: max(16, floor(adjusted)))
            greeting.place(x, y, width, max(39, size * 1.48))
        }
        name.place(30, 11, 116, 44)
        find.place(w - 118, 11, 44, 44)
        options.place(w - 72, 11, 44, 44)
        let x = gap + edges - 18
        margin = x
        switch style {
        case .pistachio:
            date.place(x, t + 138 * scale, w - x * 2 - 226, 26)
            title(x, date.frame.maxY + 2, w - 2 * x - 226, 44 * max(0.9, scale))
            weather.place(w - x - 211, t + 162 * scale, 210, 46)
            prompt.place(x, t + 264 * scale, w - x * 2, max(60, 75 * scale))
            let y = t + 388 * scale
            columns(x, y, 67, bottom - 102 * scale - y)
            addEvent.place(x, bottom - 74 * scale, 260, 44)
            addTask.place(tasks.frame.minX, bottom - 74 * scale, 250, 44)
        case .glass:
            let edge = gap + 30
            name.place(34, 26, 118, 44)
            find.place(w - 144, 26, 44, 44)
            options.place(w - 95, 26, 44, 44)
            date.place(edge + 10, t + 129 * scale, w - 2 * edge - 244, 27)
            title(edge + 8, date.frame.maxY + 2, w - edge * 2 - 224, 50 * max(0.9, scale))
            weather.place(w - edge - 217, t + 159 * scale, 205, 48)
            columns(edge, t + 289 * scale, 21, 298 * scale)
            let inputWidth = min(764, width - 113)
            prompt.place(center - inputWidth / 2, bottom - 126 * scale, inputWidth, max(60, 77 * scale))
        case .organic:
            let edge = gap + 3, right = gap + 23
            name.place(edge, 19, 127, 44)
            options.place(w - right - 44, 19, 44, 44)
            banner = NSRect(x: edge, y: t + 94 * scale, width: w - edge - right, height: 310 * scale)
            let size = banner.height * 0.94
            let left = edge + 45
            logo.place(banner.maxX - size - 24, banner.midY - size / 2, size, size)
            date.place(left, banner.minY + 40 * scale, banner.width - size - 98, 26)
            title(left - 4, banner.minY + 72 * scale, banner.width - size - 88, 75 * scale)
            weather.alignLeading = true
            weather.leading = 0
            weather.place(left, banner.maxY - 103 * scale, 344, 44)
            columns(edge + 24, t + 437 * scale, 84, max(177, 224 * scale))
            prompt.place(edge + 3, bottom - 103 * scale, banner.width - 6, max(60, 72 * scale))
        case .precision:
            let edge = gap + 26
            name.place(34, 14, 108, 44)
            connection.place(w - 235, 14, 205, 44)
            title(edge - 1, t + 105 * scale, w - edge * 2 - 215, 33 * max(0.9, scale))
            date.place(edge, greeting.frame.maxY + 1, w - edge * 2 - 219, 26)
            weather.place(w - edge - 213, t + 121 * scale, 200, 46)
            prompt.place(edge, t + 213 * scale, w - edge * 2, max(55, 64 * scale))
            let start = t + 310 * scale
            let block = (bottom - start - 34 * scale) / 2
            agenda.place(edge + 2, start, w - edge * 2 - 4, max(177, block - 30 * scale))
            tasks.place(edge + 2, start + block, w - edge * 2 - 4, max(177, block - 30 * scale))
        case .editorial:
            let edge = gap + 31
            name.place(edge, 31 * scale, 110, 44)
            date.place(w - edge - 340, 44 * scale, 340, 26)
            margin = edge
            title(edge - 4, t + 104 * scale, w - 2 * edge - 206, 67 * scale, .regular)
            weather.place(w - edge - 208, t + 142 * scale, 205, 46)
            banner = NSRect(x: edge, y: t + 229 * scale, width: w - edge * 2, height: 151 * scale)
            columns(edge, t + 409 * scale, 78, max(177, 210 * scale))
            prompt.place(edge, bottom - 118 * scale, w - edge * 2, max(59, 69 * scale))
        case .spatial:
            name.place(gap + 1, 26, 104, 44)
            weather.place(w - gap - 223, 26, 204, 46)
            let size = scale * 160
            logo.place(center - size / 2, t + 39 * scale, size, size)
            title(gap, t + 203 * scale, width, 40 * scale, .regular)
            date.place(gap, t + 269 * scale, width, 29)
            let inputWidth = min(660, width * 0.78)
            prompt.place(center - inputWidth / 2, t + 332 * scale, inputWidth, max(61, 75 * scale))
            columns(gap + 39, t + 463 * scale, 38, 286 * scale)
        }
        if style != .organic { weather.alignLeading = false }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        func rule(_ x: CGFloat, _ y: CGFloat, _ length: CGFloat, _ ink: NSColor) {
            ink.setFill()
            NSRect(x: x, y: y.rounded(), width: length, height: 1).fill()
        }
        switch style {
        case .pistachio:
            rule(0, 65, w, style.rule)
            rule(margin, addTask.frame.minY - 13, w - 2 * margin, style.rule)
            style.rule.setFill()
            NSRect(x: bounds.midX.rounded(), y: agenda.frame.minY + 9, width: 1, height: max(0, agenda.frame.height - 26)).fill()
        case .glass:
            let frost = Pistachio.surface.withAlphaComponent(Glass.prefersSolid ? 1 : 0.79)
            Pistachio.fill(name.frame, radius: 22, color: frost, border: .white.withAlphaComponent(0.55))
            Pistachio.fill(find.frame.union(options.frame).insetBy(dx: -10, dy: 0), radius: 22, color: frost, border: .white.withAlphaComponent(0.55))
        case .organic:
            Pistachio.fill(banner, radius: min(60, banner.height * 0.22), color: Pistachio.color(0xC5E69B))
        case .precision:
            rule(0, 69, w, style.rule)
        case .editorial:
            rule(margin, date.frame.maxY + 13, w - 2 * margin, style.ink)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: banner, xRadius: 6, yRadius: 6).addClip()
            Pistachio.drawHills(in: banner, strip: true)
            NSGraphicsContext.restoreGraphicsState()
        case .spatial:
            if !DesignSystem.increasedContrast && !Glass.prefersSolid {
                let glow = logo.frame.insetBy(dx: -logo.frame.width * 0.64, dy: -logo.frame.height * 0.64)
                let midpoint = NSPoint(x: glow.midX, y: glow.midY)
                NSGradient(starting: logo.ink.withAlphaComponent(0.69), ending: logo.ink.withAlphaComponent(0))?
                    .draw(fromCenter: midpoint, radius: 0, toCenter: midpoint, radius: glow.width / 2, options: [])
            } else {
                rule(0, h - 1, w, style.rule)
            }
        }
    }
}
