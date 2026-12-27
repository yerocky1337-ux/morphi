import AppKit

struct Page {
    let id: String
    let name: String
    let icon: String
    let description: String
    let action: String
    let rows: [String]

    init(_ id: String, _ name: String, _ icon: String, _ description: String, _ action: String = "", _ rows: [String] = []) {
        self.id = id
        self.name = name
        self.icon = icon
        self.description = description
        self.action = action
        self.rows = rows
    }
}

let sections: [(String, [Page])] = [
    ("Рабочее пространство", [
        Page("today", "Обзор", "square.grid.2x2", "Ближайшие события и быстрые действия"),
        Page("chat", "Ассистент", "sparkles", "Текстовый чат и действия на Mac"),
        Page("widgets", "Виджеты", "rectangle.3.group", "Соберите рабочий экран под себя"),
        Page("notes", "Заметки", "note.text", "Все записи и черновики в одном месте"),
        Page("tasks", "Дела", "checklist", "Личный список задач", "Новая задача", ["Проверить календарь", "Подготовить макет", "Ответить на письма", "Собрать материалы"]),
        Page("calendar", "Календарь", "calendar", "События и планы на неделю"),
    ]),
    ("Библиотека", [
        Page("music", "Музыка", "music.note", "Плеер и медиатека"),
        Page("news", "Новости", "newspaper", "Лента из выбранных источников", "Обновить ленту", ["Технологии · Новое в инструментах для Mac", "Культура · Афиша на выходные", "Наука · Наблюдения за ночным небом"]),
        Page("weather", "Погода", "cloud.sun", "Москва и ближайшие часы"),
        Page("shopping", "Покупки", "cart", "Списки и отмеченные покупки", "Добавить покупку", ["Кофе", "Молоко", "Бумага для принтера", "Яблоки"]),
        Page("reminders", "Напоминания", "bell", "Предстоящие уведомления", "Новое напоминание", ["Сегодня, 18:30 · Забрать заказ", "Завтра, 09:00 · Позвонить", "Пятница · Отправить отчёт"]),
        Page("timers", "Таймеры", "timer", "Быстрые таймеры и пресеты", "Запустить таймер", ["Фокус · 25 минут", "Перерыв · 5 минут", "Чай · 4 минуты"]),
        Page("alarm", "Будильник", "alarm", "Расписание сигналов", "Новый будильник", ["07:30 · По будням", "09:00 · Суббота и воскресенье", "12:00 · Один раз"]),
        Page("converter", "Конвертер", "arrow.left.arrow.right", "Величины и единицы измерения"),
    ]),
    ("Нора и Mac", [
        Page("avatar", "Аватар", "person.crop.circle", "Образы, жесты и редактор JSON"),
        Page("memory", "Память", "brain.head.profile", "Что Нора помнит из диалогов", "Добавить запись", ["Предпочтения", "Недавние факты", "Темы разговоров"]),
        Page("commands", "Команды", "command", "Быстрые действия и фразы", "Новая команда", ["Открыть Загрузки", "Включить музыку", "Начать фокус"]),
        Page("scenarios", "Сценарии", "play.square.stack", "Последовательности действий", "Новый сценарий", ["Начало рабочего дня", "Вечерний режим", "Подготовка к встрече"]),
        Page("device", "Устройство", "desktopcomputer", "Состояние Mac и системные действия"),
        Page("extensions", "Расширения", "puzzlepiece.extension", "Дополнительные возможности Норы", "Открыть каталог", ["Студия", "Голосовые команды", "Жесты на камере"]),
        Page("connections", "Подключения", "link", "Интеграции и состояние сервисов", "Добавить подключение", ["ИИ-провайдеры", "Telegram", "Синхронизация"]),
        Page("appearance", "Оформление", "paintpalette", "Темы, акцент и размер интерфейса"),
        Page("settings", "Настройки", "gearshape", "Общие параметры Норы"),
    ])
]
let pages = sections.flatMap(\.1)

struct DemoState {
    var page = "today"
    var history: [String] = []
    var light = false
    var widgetSize = 1
    var inspector = true
    var mode = 0
    var playing = true
    var selection = 0
    var added: [String: Int] = [:]
    var draft = ""
    var sentMessage = ""

    mutating func perform(_ action: String) {
        if action.hasPrefix("page:") {
            let newPage = String(action.dropFirst(5))
            guard newPage != page, pages.contains(where: { $0.id == newPage }) else { return }
            history.append(page)
            page = newPage
            selection = 0
        } else if action == "back" {
            if let previous = history.popLast() { page = previous; selection = 0 }
        } else if action == "light" || action == "dark" {
            light = action == "light"
        } else if action == "theme" {
            light.toggle()
        } else if action == "inspector" {
            inspector.toggle()
        } else if action == "play" {
            playing.toggle()
        } else if action.hasPrefix("size:") {
            widgetSize = Int(action.dropFirst(5)) ?? 1
        } else if action.hasPrefix("mode:") {
            mode = Int(action.dropFirst(5)) ?? 0
        } else if action.hasPrefix("row:") {
            selection = Int(action.dropFirst(4)) ?? 0
            if page == "chat" {
                sentMessage = ""
                added[page] = 0
            }
        } else if action == "send", !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sentMessage = draft
            draft = ""
        } else if action == "add" {
            added[page, default: 0] += 1
            if page == "chat" { sentMessage = ""; draft = "" }
        }
    }
}

struct Hit: Encodable, Equatable {
    let rect: CGRect
    let action: String
    let title: String
}

struct Palette {
    let light: Bool
    func tone(_ dark: UInt32, _ bright: UInt32) -> NSColor {
        let hex = light ? bright : dark
        return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                       blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    var shell: NSColor { tone(0x161820, 0xF0F2F8) }
    var materialBase: NSColor { tone(0x282B36, 0xE8ECF7) }
    var panel: NSColor { tone(0x20232E, 0xFFFFFF) }
    var raised: NSColor { tone(0x2D313E, 0xEEF0F7) }
    var edge: NSColor { tone(0x383D4D, 0xD9DEEA) }
    var ink: NSColor { tone(0xF5F6FA, 0x1B2030) }
    var muted: NSColor { tone(0xB8BECE, 0x555E72) }
    var accent: NSColor { tone(0xFF9CA7, 0xA0274E) }
    var accentInk: NSColor { tone(0x311322, 0xFFFFFF) }
    var tint: NSColor { tone(0x463345, 0xF7E4EC) }
}

final class Design {
    let state: DemoState
    let w: CGFloat
    let h: CGFloat
    let c: Palette
    var hits: [Hit] = []
    private var paints = true
    private var paintsMaterials = true
    let rail: CGFloat = 218
    var x: CGFloat { rail + 34 }
    var cw: CGFloat { w - x - 34 }

    init(_ state: DemoState, size: CGSize) {
        self.state = state
        self.w = size.width
        self.h = size.height
        self.c = Palette(light: state.light)
    }

    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ fill: NSColor, r: CGFloat = 0, stroke: NSColor? = nil) {
        guard paints, width > 0, height > 0 else { return }
        let path = NSBezierPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), xRadius: r, yRadius: r)
        fill.setFill()
        path.fill()
        if let stroke {
            stroke.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }

    func text(_ value: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 14, _ weight: NSFont.Weight = .regular,
              color: NSColor? = nil, width: CGFloat? = nil, mono: Bool = false, lines: CGFloat = 1) {
        guard paints else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [
            .font: mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color ?? c.ink, .paragraphStyle: style
        ]
        (value as NSString).draw(with: CGRect(x: x, y: y, width: width ?? max(1, w - x - 14), height: ceil(size * 1.33 * lines) + 2),
                                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], attributes: attrs)
    }

    func symbol(_ name: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 17, tint: NSColor? = nil) {
        guard paints else { return }
        let content = NSImage.SymbolConfiguration(pointSize: size - 2, weight: .medium)
            .applying(.init(paletteColors: [tint ?? c.muted]))
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(content) {
            image.draw(in: CGRect(x: x, y: y, width: size, height: size), from: .zero, operation: .sourceOver, fraction: 1,
                       respectFlipped: true, hints: nil)
        }
    }

    func hit(_ action: String, _ title: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        hits.append(Hit(rect: CGRect(x: x, y: y, width: width, height: height), action: action, title: title))
    }

    func button(_ title: String, _ action: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                strong: Bool = false, icon: String? = nil, selected: Bool = false) {
        let fill = strong ? c.accent : selected ? c.tint : c.raised
        let foreground = strong ? c.accentInk : selected ? c.accent : c.ink
        box(x, y, width, 36, fill, r: 18, stroke: strong || selected ? nil : c.edge)
        if let icon { symbol(icon, x + 11, y + 10, 16, tint: foreground) }
        let pad: CGFloat = icon == nil ? 12 : 34
        text(title, x + pad, y + 9, 13, .semibold, color: foreground, width: width - pad - 7)
        hit(action, title, x, y, width, 36)
    }

    func iconButton(_ icon: String, _ title: String, _ action: String, _ x: CGFloat, _ y: CGFloat, active: Bool = true) {
        box(x, y, 32, 32, c.raised.withAlphaComponent(0.86), r: 16)
        symbol(icon, x + 8, y + 8, 16, tint: c.ink.withAlphaComponent(active ? 1 : 0.38))
        if active { hit(action, title, x, y, 32, 32) }
    }

    func card(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, title: String? = nil, icon: String? = nil) {
        box(x, y, width, height, c.panel, r: 17, stroke: c.edge.withAlphaComponent(0.7))
        if let icon { symbol(icon, x + 18, y + 19, 18, tint: c.accent) }
        if let title { text(title, x + (icon == nil ? 18 : 46), y + 17, 16, .semibold, width: width - 56) }
    }

    func rule(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) { box(x, y, width, 1, c.edge) }

    func row(_ title: String, detail: String, at x: CGFloat, y: CGFloat, width: CGFloat, index: Int? = nil, icon: String = "circle") {
        if let index, state.selection == index { box(x, y, width, 58, c.raised, r: 8) }
        symbol(icon, x + 12, y + 18, 18, tint: index == state.selection ? c.accent : c.muted)
        text(title, x + 42, y + 9, 14, .medium, width: width - 60)
        text(detail, x + 42, y + 32, 12, color: c.muted, width: width - 60)
        if let index { hit("row:\(index)", title, x, y, width, 58) }
    }

    func materialRect(_ material: DemoMaterial) -> CGRect {
        switch material {
        case .sidebar:
            return CGRect(x: 6, y: 6, width: rail - 12, height: h - 12)
        case .toolbar:
            return CGRect(x: rail + 10, y: 5, width: w - rail - 20, height: 50)
        case .composer:
            return CGRect(x: x + 23, y: h - 172, width: chatWidth - 46, height: 92)
        }
    }

    var chatWidth: CGFloat { cw - (state.inspector ? 286 : 0) }

    func drawMaterial(_ material: DemoMaterial) {
        switch material {
        case .sidebar: sidebar()
        case .toolbar: toolbar()
        case .composer: composer()
        }
    }

    private func sidebar() {
        box(16, 16, 28, 28, c.accent, r: 7)
        symbol("sparkle", 22, 22, 16, tint: c.accentInk)
        text("Nora", 54, 14, 24, .bold)
        text("ДЕМО", 166, 23, 10, .semibold, color: c.muted)

        let navigationTop: CGFloat = 68
        let groupHeadingHeight: CGFloat = 19
        let groupSpacing: CGFloat = 9
        let footerTop = h - 47
        let navigationBottom = footerTop - 8
        let groupHeight = CGFloat(sections.count) * groupHeadingHeight
            + CGFloat(sections.count - 1) * groupSpacing
        let navStride = min(30, (navigationBottom - navigationTop - groupHeight) / CGFloat(pages.count))
        var y = navigationTop
        for (group, list) in sections {
            text(group.uppercased(), 17, y, 9, .semibold, color: c.muted)
            y += groupHeadingHeight
            for page in list {
                let current = page.id == state.page
                if current {
                    box(10, y, rail - 20, navStride - 2, c.tint, r: (navStride - 2) / 2)
                    box(10, y + 5, 3, navStride - 12, c.accent, r: 1.5)
                }
                symbol(page.icon, 22, y + (navStride - 16) / 2, 15, tint: current ? c.accent : c.muted)
                text(page.name, 48, y + (navStride - 18) / 2, 13, current ? .semibold : .medium, color: current ? c.ink : c.muted)
                hit("page:" + page.id, page.name, 9, y, rail - 18, navStride)
                y += navStride
            }
            y += groupSpacing
        }
        rule(16, footerTop, rail - 32)
        symbol("person.crop.circle", 18, h - 33, 18)
        text("Личное пространство", 46, h - 32, 11, .medium, color: c.muted)
    }

    private func toolbar() {
        iconButton("chevron.left", "Назад", "back", x - 8, 14, active: !state.history.isEmpty)
        text(pages.first(where: { $0.id == state.page })?.name ?? "Обзор", x + 36, 19, 15, .semibold)
        let search = w - 324
        box(search, 14, 208, 32, c.raised.withAlphaComponent(0.72), r: 16)
        symbol("magnifyingglass", search + 10, 22, 15)
        text("Поиск по Норе", search + 34, 20, 13, color: c.muted)
        text("⌘K", search + 168, 20, 12, .medium, color: c.muted)
        hit("search", "Поиск по Норе", search, 14, 208, 32)
        iconButton(state.light ? "moon" : "sun.max", "Сменить тему", "theme", w - 104, 14)
        iconButton("sidebar.right", "Дополнительная панель", "inspector", w - 62, 14)
    }

    private func material(_ material: DemoMaterial) {
        if paintsMaterials {
            let rect = materialRect(material)
            let path = NSBezierPath(roundedRect: rect, xRadius: material.radius, yRadius: material.radius)
            let highlight = c.tone(0xFFFFFF, 0xFFFFFF)
            let top = highlight.withAlphaComponent(c.light ? 0.97 : 0.11)
            let base = c.materialBase.withAlphaComponent(c.light ? 0.75 : 0.76)
            NSGradient(starting: top, ending: base)?.draw(in: path, angle: 90)
            let rim = material == .composer && c.light ? c.edge : highlight
            rim.withAlphaComponent(c.light ? 0.88 : 0.17).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        paints = paintsMaterials
        drawMaterial(material)
        paints = true
    }

    func draw(paintsMaterials: Bool = true) {
        self.paintsMaterials = paintsMaterials
        let fullCanvas = CGRect(x: 0, y: 0, width: w, height: h)
        NSGradient(starting: c.tone(0x303647, 0xE5EAF8), ending: c.shell)?
            .draw(in: fullCanvas, angle: 64)
        material(.toolbar)
        material(.sidebar)
        guard let page = pages.first(where: { $0.id == state.page }) else { return }
        text(page.name, x, 83, 34, .bold)
        text(page.description, x, 131, 14, color: c.muted)
        switch page.id {
        case "today": overview()
        case "chat": chat()
        case "widgets": widgets()
        case "notes": notes()
        case "music": music()
        case "avatar": avatar()
        case "calendar": calendar()
        case "weather", "converter", "device", "settings", "appearance": detail(page)
        default: list(page)
        }
    }

    func chart(_ values: [CGFloat], x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        for step in 0...3 { rule(x, y + CGFloat(step) * height / 3, width) }
        let path = NSBezierPath()
        for (index, value) in values.enumerated() {
            let point = CGPoint(x: x + CGFloat(index) * width / CGFloat(values.count - 1), y: y + height * (1 - value))
            if index == 0 { path.move(to: point) } else { path.line(to: point) }
        }
        path.lineWidth = 2.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        c.accent.setStroke()
        path.stroke()
    }

    func metric(_ title: String, value: String, note: String, icon: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        card(x, y, width, height)
        symbol(icon, x + 16, y + 16, 20, tint: c.accent)
        text(title, x + 44, y + 17, 13, .medium, color: c.muted, width: width - 54)
        text(value, x + 16, y + 44, 32, .semibold, width: width - 28)
        text(note, x + 18, y + height - 29, 12, color: c.muted, width: width - 30)
    }

    func overview() {
        button("Спросить Нору", "page:chat", w - 175, 104, 140, strong: true, icon: "sparkles")
        let left = cw * 0.62 - 8
        let right = cw - left - 16
        let rx = x + left + 16
        card(x, 178, left, 245)
        box(x, 178, 4, 245, c.accent, r: 2)
        text("ВОСКРЕСЕНЬЕ, 22 НОЯБРЯ", x + 24, 199, 10, .bold, color: c.accent)
        text("Добрый вечер", x + 24, 225, 40, .bold, width: left - 60)
        text("Заметки, задачи и состояние Mac\nсобраны в одном рабочем пространстве.", x + 25, 286, 15, color: c.muted, width: left - 60, lines: 2)
        button("Открыть календарь", "page:calendar", x + 24, 360, 171, icon: "calendar")
        card(rx, 178, right, 245, title: "Сегодня", icon: "calendar")
        row("Встреча по макету", detail: "18:00 – 18:45", at: rx + 8, y: 233, width: right - 16, icon: "video")
        row("Подготовить заметки", detail: "19:15 · Напоминание", at: rx + 8, y: 294, width: right - 16, icon: "bell")
        button("Все дела", "page:tasks", rx + 19, 369, 92)

        let metricWidth = (cw - 32) / 3
        metric("Погода", value: "4°", note: "Москва · Облачно", icon: "cloud.sun", x: x, y: 441, width: metricWidth, height: 129)
        metric("Фокус", value: "25:00", note: "Готов к запуску", icon: "timer", x: x + metricWidth + 16, y: 441, width: metricWidth, height: 129)
        metric("Память Mac", value: "8,2 ГБ", note: "из 16 ГБ", icon: "memorychip", x: x + 2 * (metricWidth + 16), y: 441, width: metricWidth, height: 129)
        card(x, 588, left, 215, title: "Нагрузка на Mac", icon: "chart.line.uptrend.xyaxis")
        chart([0.25, 0.41, 0.33, 0.58, 0.44, 0.48, 0.31, 0.64, 0.58, 0.45, 0.57, 0.38, 0.29, 0.46, 0.37],
              x: x + 24, y: 657, width: left - 48, height: 98)
        text("Последние 30 минут", x + 24, 769, 11, color: c.muted)
        card(rx, 588, right, 215, title: "Недавнее", icon: "clock")
        row("Идеи для Норы", detail: "Заметки · сегодня", at: rx + 8, y: 640, width: right - 16, icon: "note.text")
        row("Дизайн рабочего экрана", detail: "Ассистент · вчера", at: rx + 8, y: 703, width: right - 16, icon: "sparkles")
        hit("page:notes", "Идеи для Норы", rx + 8, 640, right - 16, 58)
        hit("page:chat", "Дизайн рабочего экрана", rx + 8, 703, right - 16, 58)
    }

    func chat() {
        button("Новый чат", "add", w - 163, 104, 128, strong: true, icon: "plus")
        let aside: CGFloat = state.inspector ? 270 : 0
        let mid = chatWidth
        let rx = x + mid + 16
        let top: CGFloat = 178
        if state.inspector {
            card(rx, top, aside, 233, title: "Разговор", icon: "sparkles")
            text("Модель", rx + 18, top + 63, 11, .medium, color: c.muted)
            text("Kimi K3.1 Pro", rx + 18, top + 82, 16, .semibold)
            rule(rx + 18, top + 120, aside - 36)
            text("Режим", rx + 18, top + 137, 11, .medium, color: c.muted)
            text(state.mode == 0 ? "Чат" : "Действия", rx + 18, top + 155, 16, .semibold)
            text("Демонстрационные данные", rx + 18, top + 193, 11, color: c.muted)
            card(rx, top + 249, aside, 266, title: "История", icon: "clock")
            for (index, title) in ["Планы на вечер", "Сводка по заметкам", "Фокус на 25 минут"].enumerated() {
                row(title, detail: index == 0 ? "Сегодня" : "На этой неделе", at: rx + 8, y: top + 296 + CGFloat(index) * 62, width: aside - 16, index: index, icon: "bubble.left")
            }
        }
        card(x, top, mid, h - top - 33)
        let content = x + 23
        let sample = state.added["chat", default: 0] == 0
        if !state.sentMessage.isEmpty {
            text("Новый разговор", content, 197, 17, .semibold)
            rule(content, 235, mid - 46)
            let bubbleWidth = min(mid - 52, 465)
            box(x + mid - 23 - bubbleWidth, 263, bubbleWidth, 72, c.tint, r: 11)
            text(state.sentMessage, x + mid - 5 - bubbleWidth, 280, 14, .medium, width: bubbleWidth - 36, lines: 2)
            symbol("sparkle", content + 8, 361, 18, tint: c.accent)
            text("Нора", content + 48, 357, 14, .semibold)
            text("Сообщение отображается в демо. Модель не подключена.", content + 48, 387, 15, width: mid - 106, lines: 2)
        } else if sample {
            text(["Планы на вечер", "Сводка по заметкам", "Фокус на 25 минут"][min(2, state.selection)], content, 197, 17, .semibold)
            rule(content, 235, mid - 46)
            let bubbleWidth = min(mid - 52, 465)
            box(x + mid - 23 - bubbleWidth, 263, bubbleWidth, 60, c.tint, r: 11)
            text(["Что у меня сегодня запланировано?", "Что нового в заметках?", "Помоги начать фокус"][min(2, state.selection)],
                 x + mid - 5 - bubbleWidth, 280, 14, .medium, width: bubbleWidth - 36)
            box(content, 353, 34, 34, c.raised, r: 8)
            symbol("sparkle", content + 8, 361, 18, tint: c.accent)
            text("Нора", content + 48, 357, 14, .semibold)
            let answers = ["В 18:00 встреча по макету, в 19:15 — напоминание подготовить заметки. После этого вечер свободен.",
                           "В недавних есть «Идеи для Норы» и «План на неделю». Обе заметки можно открыть из библиотеки.",
                           "Для фокуса подойдёт пресет на 25 минут. Его можно запустить в разделе таймеров."]
            text(answers[min(2, state.selection)], content + 48, 389, 15, color: c.ink, width: mid - 106, lines: 3)
            button("Календарь", "page:calendar", content + 48, 478, 117, icon: "calendar")
        } else {
            text("С чего начнём?", content, 247, 30, .semibold)
            button("Открыть заметки", "page:notes", content, 307, 150, icon: "note.text")
        }
        material(.composer)
        text("Жесты     ·     Цвет сообщений", content, h - 62, 11, color: c.muted)
    }

    private func composer() {
        let rect = materialRect(.composer)
        let content = rect.minX
        let y = rect.minY
        let mid = chatWidth
        text(state.draft.isEmpty ? "Напишите Норе…" : state.draft, content + 16, y + 12, 14,
             color: state.draft.isEmpty ? c.muted : c.ink, width: mid - 82)
        hit("compose", "Ввести сообщение", content, y + 4, mid - 46, 37)
        button("Чат", "mode:0", content + 13, y + 45, 55, selected: state.mode == 0)
        button("Действия", "mode:1", content + 73, y + 45, 83, selected: state.mode == 1)
        iconButton("mic", "Голос", "inspector", x + mid - 111, y + 47)
        button("↑", "send", x + mid - 71, y + 45, 36, strong: true)
    }

    func widgets() {
        button("Добавить виджет", "add", w - 190, 104, 155, strong: true, icon: "plus")
        let aside: CGFloat = state.inspector ? 260 : 0
        let main = cw - (aside == 0 ? 0 : aside + 16)
        let rx = x + main + 16
        let y: CGFloat = 178
        if state.inspector {
            card(rx, y, aside, 275, title: "Размер виджета", icon: "rectangle.3.group")
            text("Выбран «Фокус»", rx + 18, y + 62, 13, color: c.muted)
            for (i, size) in ["Компактный", "Средний", "Широкий"].enumerated() {
                button(size, "size:\(i)", rx + 18, y + 99 + CGFloat(i) * 47, aside - 36, selected: state.widgetSize == i)
            }
            card(rx, y + 291, aside, 155, title: "Библиотека", icon: "square.grid.2x2")
            text("Таймер · Погода · Система", rx + 18, y + 348, 13, color: c.muted, width: aside - 36)
            text("Календарь · Музыка", rx + 18, y + 378, 13, color: c.muted, width: aside - 36)
        }
        let cell = (main - 32) / 3
        let focusWidth = cell * CGFloat(state.widgetSize + 1) + 16 * CGFloat(state.widgetSize)
        let rowHeight: CGFloat = state.widgetSize == 0 ? 136 : 191
        metric("Фокус", value: "25:00", note: "Таймер концентрации", icon: "timer", x: x, y: y, width: focusWidth, height: rowHeight)
        hit("size:\((state.widgetSize + 1) % 3)", "Изменить размер Фокуса", x, y, focusWidth, rowHeight)
        let data: [(String, String, String, String)] = [
            ("Погода", "4°", "Москва", "cloud"),
            ("Музыка", "Пауза", "Плеер", "music.note"),
            ("Процессор", "18%", "Средняя нагрузка", "cpu"),
            ("Память", "8,2 ГБ", "из 16 ГБ", "memorychip"),
            ("Календарь", "18:00", "Ближайшая встреча", "calendar")
        ]
        let span = state.widgetSize + 1
        let compactHeight: CGFloat = 118
        let step = compactHeight + 16
        let below = y + rowHeight + 16
        for (index, stat) in data.enumerated() {
            let slot = index + span
            let row = slot / 3
            let originY = row == 0 ? y : below + CGFloat(row - 1) * step
            metric(stat.0, value: stat.1, note: stat.2, icon: stat.3,
                   x: x + CGFloat(slot % 3) * (cell + 16), y: originY, width: cell,
                   height: row == 0 ? rowHeight : compactHeight)
        }
        let next = span + data.count
        let nextRow = next / 3
        let nextColumn = next % 3
        let networkY = below + CGFloat(nextRow - 1) * step
        let networkX = x + CGFloat(nextColumn) * (cell + 16)
        let networkWidth = x + main - networkX
        let extra = state.added["widgets", default: 0]
        card(networkX, networkY, networkWidth, compactHeight,
             title: extra > 0 ? "Сеть · добавлено \(extra)" : "Сеть", icon: "network")
        chart([0.12, 0.18, 0.12, 0.35, 0.29, 0.24, 0.42, 0.56, 0.38, 0.71, 0.62, 0.49, 0.32],
              x: networkX + 20, y: networkY + 60, width: networkWidth - 40, height: 37)
    }

    func notes() {
        button("Новая заметка", "add", w - 181, 104, 146, strong: true, icon: "square.and.pencil")
        let side: CGFloat = 276
        let rx = x + side + 16
        let dw = cw - side - 16
        let labels = ["Идеи для Норы", "План на неделю", "Рабочие материалы", "Встреча по макету"]
        let added = state.added["notes", default: 0]
        let shelf = labels + (0..<min(3, added)).map { "Новая заметка \($0 + 1)" }
        let selected = min(state.selection, shelf.count - 1)
        card(x, 178, side, h - 211, title: "Библиотека")
        for (index, title) in shelf.enumerated() {
            row(title, detail: index == 0 ? "Сегодня · Дизайн" : "Личные заметки", at: x + 9, y: 239 + CGFloat(index) * 65,
                width: side - 18, index: index, icon: "note.text")
        }
        card(rx, 178, dw, h - 211)
        button("Стиль", "row:\(selected)", rx + 20, 197, 80, icon: nil)
        iconButton("list.bullet", "Список", "row:\(selected)", rx + 110, 199)
        iconButton("paperclip", "Вложение", "row:\(selected)", rx + 149, 199)
        iconButton("ellipsis", "Действия с заметкой", "row:\(selected)", rx + dw - 52, 199)
        rule(rx + 20, 249, dw - 40)
        text("22 ноября", rx + 30, 287, 12, .medium, color: c.muted)
        text(shelf[selected], rx + 30, 320, 33, .bold, width: dw - 60)
        let paragraphs = ["Собрать единый рабочий экран с ближайшими делами и состоянием Mac.",
                          "Вынести историю разговора и модель в отдельную панель.",
                          "Подобрать три размера виджетов и проверить узкое окно."]
        if selected < labels.count {
            for (index, paragraph) in paragraphs.enumerated() {
                symbol(index == 0 ? "checkmark.circle.fill" : "circle", rx + 33, 400 + CGFloat(index) * 63, 17,
                       tint: index == 0 ? c.accent : c.muted)
                text(paragraph, rx + 61, 395 + CGFloat(index) * 63, 15, width: dw - 95, lines: 2)
            }
        } else {
            text("Начните писать…", rx + 31, 395, 15, color: c.muted)
        }
        text("Локальная заметка", rx + 30, h - 66, 11, color: c.muted)
    }

    func music() {
        button(state.playing ? "Пауза" : "Играть", "play", w - 147, 104, 112, strong: true, icon: state.playing ? "pause.fill" : "play.fill")
        let more = cw * 0.35
        let dx = x + more + 16
        let dw = cw - more - 16
        card(x, 178, more, 508)
        let artwork = min(more - 48, 280)
        box(x + 24, 202, artwork, 246, c.tint, r: 12)
        for i in 0..<22 {
            let bar = CGFloat((i * 17 + 29) % 102) + 16
            let gap = (artwork - 54) / 22
            box(x + 51 + CGFloat(i) * gap, 323 - bar / 2, max(2, gap - 3), bar,
                c.accent.withAlphaComponent(0.45 + CGFloat(i % 4) * 0.13), r: 2)
        }
        text("Night Window", x + 24, 471, 25, .bold, width: more - 48)
        text("Late Hours · Ambient", x + 24, 507, 13, color: c.muted)
        box(x + 24, 562, more - 48, 4, c.edge, r: 2)
        box(x + 24, 562, (more - 48) * 0.58, 4, c.accent, r: 2)
        text("2:18", x + 24, 575, 11, color: c.muted)
        text("4:02", x + more - 53, 575, 11, color: c.muted)
        iconButton(state.playing ? "pause.fill" : "play.fill", "Воспроизведение", "play", x + 24, 620)
        card(dx, 178, dw, 508, title: "Очередь", icon: "list.bullet")
        for (i, name) in ["Night Window", "Silver Rain", "City After Dark", "Soft Focus", "Second Sun", "Home Again"].enumerated() {
            row(name, detail: "Late Hours · \(i + 3):0\(i)", at: dx + 10, y: 236 + CGFloat(i) * 65,
                width: dw - 20, index: i, icon: i == state.selection ? "waveform" : "music.note")
        }
    }

    func avatar() {
        button("Создать образ", "add", w - 177, 104, 142, strong: true, icon: "plus")
        let width = cw * 0.58 - 8
        let rx = x + width + 16
        let rw = cw - width - 16
        card(x, 178, width, 503, title: "JSON образа", icon: "curlybraces")
        rule(x + 18, 231, width - 36)
        let code = ["{", "  \"name\": \"Летняя Нора\",", "  \"width\": 320,", "  \"height\": 420,", "  \"shapes\": [", "    { \"type\": \"path\",", "      \"color\": \"#AF2841\",", "      \"d\": \"M 62 180 Q 160 80 258 180 Z\" }", "  ]", "}"]
        for (index, line) in code.enumerated() {
            let y = 259 + CGFloat(index) * 29
            text(String(index + 1), x + 21, y, 12, color: c.muted, mono: true)
            text(line, x + 55, y, 13, .medium, color: index == 5 || index == 6 ? c.accent : c.ink, width: width - 71, mono: true)
        }
        text("Фигур: 1 / 500 · Название: 11 / 24", x + 21, 642, 12, color: c.muted)
        card(rx, 178, rw, 503, title: "Предпросмотр")
        let left = rx + 22, top: CGFloat = 240
        let area = Int((rw - 44) / 16)
        for j in 0..<22 {
            for i in 0..<area where (i + j).isMultiple(of: 2) {
                box(left + CGFloat(i) * 16, top + CGFloat(j) * 16, 16, 16, c.raised)
            }
        }
        let contour = NSBezierPath()
        let mid = rx + rw / 2
        contour.move(to: CGPoint(x: mid - 98, y: 447))
        contour.curve(to: CGPoint(x: mid + 98, y: 447),
                      controlPoint1: CGPoint(x: mid - 33, y: 381), controlPoint2: CGPoint(x: mid + 33, y: 381))
        contour.close()
        c.accent.setFill()
        contour.fill()
        text("Прозрачный фон", rx + 22, 638, 12, color: c.muted)
        text(state.added["avatar", default: 0] > 0 ? "Пример образа выбран" : "JSON, образы и жесты",
             x + 2, 707, 13, color: c.muted)
    }

    func calendar() {
        button("Новое событие", "add", w - 185, 104, 150, strong: true, icon: "plus")
        let side: CGFloat = 251
        let main = cw - side - 16
        let rx = x + main + 16
        card(x, 178, main, 570, title: "Ноябрь 2026", icon: "calendar")
        card(rx, 178, side, 330, title: "22 ноября")
        row("Встреча по макету", detail: "18:00 – 18:45", at: rx + 8, y: 246, width: side - 16, icon: "video")
        row("Подготовить заметки", detail: "19:15", at: rx + 8, y: 313, width: side - 16, icon: "bell")
        let cell = (main - 30) / 7
        for (index, label) in ["ПН", "ВТ", "СР", "ЧТ", "ПТ", "СБ", "ВС"].enumerated() {
            text(label, x + 24 + CGFloat(index) * cell, 243, 11, .semibold, color: c.muted)
        }
        for day in 1...30 {
            let position = day + 5
            let dx = x + 15 + CGFloat(position % 7) * cell
            let dy = 272 + CGFloat(position / 7) * 70
            box(dx, dy, cell - 4, 63, day == 22 ? c.tint : c.raised, r: 8)
            text("\(day)", dx + 10, dy + 11, 13, day == 22 ? .bold : .regular, color: day == 22 ? c.accent : c.ink)
            if [8, 13, 18, 22, 26].contains(day) { box(dx + 10, dy + 41, 16, 3, c.accent, r: 1.5) }
        }
        if state.added["calendar", default: 0] > 0 {
            row("Новое событие", detail: "Демонстрационное", at: rx + 8, y: 380, width: side - 16, icon: "calendar.badge.plus")
        }
    }

    func list(_ page: Page) {
        button(page.action, "add", w - 221, 104, 186, strong: true, icon: "plus")
        let aside: CGFloat = state.inspector ? 288 : 0
        let main = cw - (aside == 0 ? 0 : aside + 16)
        let rx = x + main + 16
        let count = state.added[page.id, default: 0]
        let data = page.rows + (0..<min(3, count)).map { "Новая запись \($0 + 1)" }
        let selected = min(state.selection, data.count - 1)
        card(x, 178, main, min(h - 210, 124 + CGFloat(data.count) * 69), title: "Все записи")
        for (index, name) in data.enumerated() {
            row(name, detail: index == 0 ? "Последнее обновление сегодня" : page.description,
                at: x + 10, y: 239 + CGFloat(index) * 67, width: main - 20, index: index,
                icon: page.id == "tasks" || page.id == "shopping" ? "circle" : page.icon)
        }
        if state.inspector {
            card(rx, 178, aside, 242, title: "Подробности", icon: "info.circle")
            text(data[selected], rx + 20, 241, 18, .semibold, width: aside - 40, lines: 3)
            text(indexedDetail(page.id), rx + 20, 325, 13, color: c.muted, width: aside - 40, lines: 3)
        }
    }

    func indexedDetail(_ page: String) -> String {
        switch page {
        case "timers": return "Пресет таймера\nЗвук по завершении"
        case "alarm": return "Местное время\nПовтор по расписанию"
        case "scenarios": return "Шаги сценария\nПодтверждение перед запуском"
        case "connections": return "Состояние сервиса\nНастройки подключения"
        default: return "Детали выбранной записи"
        }
    }

    func detail(_ page: Page) {
        let cell = (cw - 32) / 3
        let data: [(String, String, String, String)]
        switch page.id {
        case "weather":
            data = [("Сейчас", "4°", "Облачно", "cloud.sun"), ("Ощущается", "1°", "Ветер 4 м/с", "wind"), ("Влажность", "76%", "Давление 750 мм", "drop")]
        case "device":
            data = [("Процессор", "18%", "Apple Silicon", "cpu"), ("Память", "8,2 ГБ", "из 16 ГБ", "memorychip"), ("Диск", "128 ГБ", "свободно", "internaldrive")]
        case "converter":
            data = [("Длина", "10 км", "Километры", "ruler"), ("Результат", "6,21 mi", "Мили", "arrow.left.arrow.right"), ("Точность", "2", "Знака после запятой", "number")]
        default:
            let entries = page.id == "appearance" ? ["Тема приложения", "Акцент Nora", "Размер интерфейса", "Стеклянные панели", "Фон"] : ["Профиль", "Голос и поведение", "Модели ИИ", "Сочетания клавиш", "Обновления"]
            let side: CGFloat = 292
            let rx = x + side + 16
            let rw = cw - side - 16
            card(x, 178, side, 420, title: "Разделы")
            for (i, name) in entries.enumerated() {
                row(name, detail: i == 0 ? "Основное" : "Параметры", at: x + 9, y: 241 + CGFloat(i) * 64, width: side - 18, index: i, icon: page.icon)
            }
            card(rx, 178, rw, 420, title: entries[min(state.selection, entries.count - 1)])
            if page.id == "appearance" {
                text("Внешний вид", rx + 20, 247, 15, .medium)
                button("Тёмная", "dark", rx + 20, 284, 91, selected: !state.light)
                button("Светлая", "light", rx + 120, 284, 91, selected: state.light)
                rule(rx + 20, 350, rw - 40)
                box(rx + 21, 382, 24, 24, c.accent, r: 9)
                text("Акцент Nora", rx + 60, 382, 15)
                text("Размер элементов · обычный", rx + 20, 449, 14, color: c.muted)
            } else {
                text("Настройки рабочего пространства", rx + 20, 242, 14, color: c.muted, width: rw - 40)
                for (i, item) in ["На этом Mac", "Системные параметры", "Управление доступом"].enumerated() {
                    row(item, detail: "Параметры демонстрации", at: rx + 10, y: 285 + CGFloat(i) * 68, width: rw - 20, icon: "slider.horizontal.3")
                }
            }
            return
        }
        for (i, item) in data.enumerated() {
            metric(item.0, value: item.1, note: item.2, icon: item.3, x: x + CGFloat(i) * (cell + 16), y: 178, width: cell, height: 150)
        }
        let title = page.id == "weather" ? "Температура по часам" : page.id == "device" ? "Нагрузка за 30 минут" : "Единицы измерения"
        card(x, 346, cw, 326, title: title, icon: page.icon)
        if page.id == "converter" {
            for (i, title) in ["Километры", "Мили", "Метры", "Ярды"].enumerated() {
                row(title, detail: "Единица длины", at: x + 10, y: 404 + CGFloat(i) * 61, width: cw - 20, index: i, icon: "ruler")
            }
        } else {
            chart([0.18, 0.3, 0.4, 0.37, 0.43, 0.38, 0.65, 0.58, 0.68, 0.51, 0.54, 0.58, 0.21, 0.23],
                  x: x + 29, y: 426, width: cw - 58, height: 182)
        }
    }
}

final class DemoView: NSView {
    private var state = DemoState() {
        didSet { refreshMaterials() }
    }
    private var hitAreas: [Hit] = []
    private let materials = DemoMaterialHost(frame: .zero)
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(materials)
        materials.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            materials.leadingAnchor.constraint(equalTo: leadingAnchor),
            materials.trailingAnchor.constraint(equalTo: trailingAnchor),
            materials.topAnchor.constraint(equalTo: topAnchor),
            materials.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        refreshMaterials()
    }

    required init?(coder: NSCoder) { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        refreshMaterials()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshMaterials()
    }

    private func refreshMaterials() {
        let theme: NSAppearance.Name = state.light ? .aqua : .darkAqua
        if appearance?.name != theme {
            appearance = NSAppearance(named: theme)
        }
        if let window, window.appearance?.name != theme {
            window.appearance = appearance
        }
        if let canvas = DemoCanvas(viewport: bounds.size) {
            materials.update(state: state, canvas: canvas)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas = DemoCanvas(viewport: bounds.size) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.scaleBy(x: canvas.scale, y: canvas.scale)
        let design = Design(state, size: canvas.size)
        design.draw(paintsMaterials: false)
        hitAreas = design.hits
        NSGraphicsContext.restoreGraphicsState()
    }

    override func mouseDown(with event: NSEvent) {
        guard let canvas = DemoCanvas(viewport: bounds.size) else { return }
        let point = convert(event.locationInWindow, from: nil)
        let target = CGPoint(x: point.x / canvas.scale, y: point.y / canvas.scale)
        guard let match = hitAreas.reversed().first(where: { $0.rect.contains(target) }) else { return }
        window?.makeFirstResponder(self)
        if match.action == "search" { search() }
        else if match.action == "compose" { compose() }
        else if match.action == "send", state.draft.isEmpty { compose(sendImmediately: true) }
        else { state.perform(match.action) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "k" {
            search()
            return true
        }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "[" {
            state.perform("back")
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func compose(sendImmediately: Bool = false) {
        let alert = NSAlert()
        alert.messageText = "Сообщение Норе"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
        field.stringValue = state.draft
        field.placeholderString = "Напишите Норе…"
        field.setAccessibilityLabel("Сообщение")
        alert.accessoryView = field
        alert.addButton(withTitle: sendImmediately ? "Отправить" : "Готово")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            state.draft = field.stringValue
            if sendImmediately { state.perform("send") }
        }
    }

    private func search() {
        let alert = NSAlert()
        alert.messageText = "Перейти в раздел"
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 248, height: 32))
        popup.addItems(withTitles: pages.map(\.name))
        alert.accessoryView = popup
        alert.addButton(withTitle: "Открыть")
        alert.addButton(withTitle: "Отмена")
        if alert.runModal() == .alertFirstButtonReturn, pages.indices.contains(popup.indexOfSelectedItem) {
            state.perform("page:" + pages[popup.indexOfSelectedItem].id)
        }
    }
}

final class DemoDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Nora · Демо интерфейса"
        window.contentMinSize = CGSize(width: 1010, height: 720)
        window.collectionBehavior.insert(.fullScreenPrimary)
        let view = DemoView(frame: .zero)
        window.contentView = view
        window.initialFirstResponder = view
        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

func rendered(_ state: DemoState, size: CGSize, paintsMaterials: Bool = true) -> (NSBitmapImageRep, [Hit])? {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let target = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
    let cg = target.cgContext
    cg.translateBy(x: 0, y: size.height)
    cg.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    let design = Design(state, size: size)
    design.draw(paintsMaterials: paintsMaterials)
    NSGraphicsContext.restoreGraphicsState()
    return (bitmap, design.hits)
}

func exportScreens(to directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let canvas = CGSize(width: 1440, height: 900)
    let pageStates = [false, true].flatMap { light in
        pages.map { page in
            (page.id + (light ? "-light" : ""),
             DemoState(page: page.id, history: page.id == "today" ? [] : ["today"], light: light),
             canvas)
        }
    }
    let variants: [(String, DemoState, CGSize)] = [
        ("today-back", DemoState(history: ["chat"]), canvas),
        ("today-back-light", DemoState(history: ["chat"], light: true), canvas),
        ("widgets-compact", DemoState(page: "widgets", history: ["today"], widgetSize: 0), canvas),
        ("widgets-wide", DemoState(page: "widgets", history: ["today"], widgetSize: 2), canvas),
        ("widgets-compact-light", DemoState(page: "widgets", history: ["today"], light: true, widgetSize: 0), canvas),
        ("widgets-wide-light", DemoState(page: "widgets", history: ["today"], light: true, widgetSize: 2), canvas),
        ("chat-compact", DemoState(page: "chat", history: ["today"], inspector: false), CGSize(width: 1120, height: 860))
    ]
    struct Export: Encodable {
        let pages: [[String]]
        let hotspots: [String: [Hit]]
    }
    var hotspots: [String: [Hit]] = [:]
    for (name, state, size) in pageStates + variants {
        guard let (bitmap, hits) = rendered(state, size: size),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: directory.appendingPathComponent(name + ".png"))
        if size == canvas {
            hotspots[name] = hits.filter { hit in
                hit.action.hasPrefix("page:") || hit.action.hasPrefix("size:")
                    || hit.action == "back" || hit.action == "theme"
            }
        }
    }
    let inventory = Export(pages: pages.map { [$0.id, $0.name] },
                           hotspots: hotspots)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(inventory).write(to: directory.appendingPathComponent("navigation.json"))
    print("Rendered \(pages.count) sections, both themes and widget sizes.")
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--export" {
    try exportScreens(to: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
} else if CommandLine.arguments.contains("--test") {
    var state = DemoState()
    state.perform("page:chat")
    state.perform("page:music")
    state.perform("back")
    precondition(state.page == "chat" && state.history == ["today"])
    state.perform("size:2")
    state.perform("theme")
    precondition(state.widgetSize == 2 && state.light)
    state.draft = "Проверка"
    state.perform("send")
    precondition(state.draft.isEmpty && state.sentMessage == "Проверка")
    state.perform("row:1")
    precondition(state.sentMessage.isEmpty && state.selection == 1 && state.added["chat"] == 0)
    precondition(Set(pages.map(\.id)).count == 23)
    let sizes = [CGSize(width: 1100, height: 860), CGSize(width: 1440, height: 900),
                 CGSize(width: 1920, height: 1080)]
    for size in sizes {
        for light in [false, true] {
            state.light = light
            guard let (_, hits) = rendered(state, size: size) else {
                fatalError("Could not render demo at \(size)")
            }
            let nativeHits = rendered(state, size: size, paintsMaterials: false)?.1
            precondition(nativeHits == hits, "AppKit materials changed the interaction map at \(size)")
            let navigation = hits.filter { $0.rect.minX == 9 && $0.action.hasPrefix("page:") }
            precondition(navigation.map(\.action) == pages.map { "page:" + $0.id })
            precondition(navigation.allSatisfy { $0.rect.maxY <= size.height - 55 + 0.01 },
                         "A navigation row overlaps the profile at \(size)")
            let back = hits.filter { $0.action == "back" }
            precondition(back.count == 1 && back[0].rect.maxY < 60,
                         "Back is missing from the in-window header at \(size)")
        }
    }
    state.perform("back")
    precondition(state.page == "today" && state.history.isEmpty)
    DemoMaterialHost.verifyLayout()
    print("PASS: navigation, Back, chat, theme, widget sizing and AppKit materials at three viewport sizes")
} else {
    let app = NSApplication.shared
    let delegate = DemoDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
