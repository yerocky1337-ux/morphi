import AppKit

// MARK: - История дня

/// «История дня»: что слушали и что делали с Норой за день — из журналов, которые Нора и так ведёт.
/// Открывается кнопкой в «Мой топ» и словами «история дня» / «итоги дня». Текст можно скопировать
/// или отправить себе в Telegram.
enum DayStory {

    struct Story {
        var title: String
        var sections: [(heading: String, lines: [String])]
        var isEmpty: Bool { sections.allSatisfy { $0.lines.isEmpty } }

        /// Обычным текстом — для буфера и Telegram.
        var plain: String {
            if isEmpty { return title + "\n\nЗа этот день Нора ничего не записала." }
            return ([title] + sections.filter { !$0.lines.isEmpty }.map { section in
                "\n" + section.heading + "\n" + section.lines.map { "• " + $0 }.joined(separator: "\n")
            }).joined(separator: "\n")
        }
    }

    /// «2 ч 14 мин», «35 мин», «меньше минуты».
    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "меньше минуты" }
        if minutes < 60 { return "\(minutes) мин" }
        return minutes % 60 == 0 ? "\(minutes / 60) ч" : "\(minutes / 60) ч \(minutes % 60) мин"
    }

    /// Служебные записи журнала, которые в истории не интересны.
    private static func isNoise(_ text: String) -> Bool {
        let noise = ["Плеер:", "Плеер ", "Таймер сна", "Громкость", "Пауза", "Нора не в настроении"]
        let lower = text.lowercased()
        return noise.contains { text.hasPrefix($0) }
            || (lower.hasPrefix("по расписанию:") && (lower.contains("история дня") || lower.contains("итоги дня")))
    }

    /// Собрать историю за день. Чистая функция: самотест проверяет её на своих данных.
    static func make(day: Date, artists: [String: Double], songs: [String: Double],
                     commands: [CommandEntry], talks: Int, calendar: Calendar = .current) -> Story {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "d MMMM"
        let today = calendar.isDateInToday(day)
        let title = (today ? "История дня · сегодня, " : "История дня · ") + f.string(from: day)

        var music: [String] = []
        let total = artists.values.reduce(0, +)
        if total >= 60 {
            music.append("Музыка играла \(duration(total))")
            if let top = artists.max(by: { $0.value < $1.value }) {
                music.append("Чаще всего — \(top.key) (\(duration(top.value)))")
            }
            let best = songs.filter { $0.value >= 30 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            for (rank, song) in best.prefix(3).enumerated() {
                music.append("\(rank + 1). \(song.key) — \(duration(song.value))")
            }
        }

        let dayCommands = commands.filter { calendar.isDate($0.date, inSameDayAs: day) }
        var done: [String] = []
        let useful = dayCommands.filter { !isNoise($0.text) }
        if !useful.isEmpty || talks > 0 {
            var counts: [String] = []
            if talks > 0 { counts.append("разговоров с Норой: \(talks)") }
            if !useful.isEmpty { counts.append("дел через Нору: \(useful.count)") }
            done.append(counts.joined(separator: ", ").prefix(1).uppercased() + counts.joined(separator: ", ").dropFirst())
            let t = DateFormatter()
            t.dateFormat = "HH:mm"
            t.timeZone = calendar.timeZone
            var seen = Set<String>()
            for entry in useful.sorted(by: { $0.date < $1.date }) where seen.insert(entry.text).inserted {
                done.append("\(t.string(from: entry.date)) — \(entry.text)")
                if seen.count >= 8 { break }
            }
        }
        if let first = useful.map(\.date).min(), let last = useful.map(\.date).max(),
           last.timeIntervalSince(first) >= 600 {
            let t = DateFormatter()
            t.dateFormat = "HH:mm"
            t.timeZone = calendar.timeZone
            done.append("Первое дело в \(t.string(from: first)), последнее в \(t.string(from: last))")
        }
        return Story(title: title, sections: [("Музыка", music), ("Сделано", done)])
    }

    /// История за день по журналам Норы.
    static func story(for day: Date) -> Story {
        let monitor = Monitor.shared
        let key = ListeningStats.dayKey(day)
        let talks = monitor.voiceHistory.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }.count
        var result = make(day: day, artists: monitor.listeningLog[key] ?? [:], songs: monitor.trackListeningLog[key] ?? [:],
                    commands: monitor.commands, talks: talks)
        let recent = monitor.noteDocuments.filter { $0.deleted == nil && Calendar.current.isDate($0.modified, inSameDayAs: day) }
        var highlights = [DailyRoutine.summary(day)]
        if !recent.isEmpty { highlights.append("Обновлено заметок — \(recent.count)") }
        if !recent.isEmpty || DailyRoutine.hasData(day) { result.sections.append(("Ритм дня", highlights)) }
        return result
    }

    // MARK: Окно

    private static var window: NSPanel?
    private static var day = Date()
    private static let text = NSTextView()
    private static let actions = Actions()

    static func show(day: Date = Date()) {
        self.day = day
        if window == nil { window = makeWindow() }
        render()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private static func render() {
        let story = story(for: day)
        let result = NSMutableAttributedString()
        func add(_ string: String, _ font: NSFont, _ color: NSColor, after: CGFloat = NoraUI.Space.half) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = after
            style.lineSpacing = NoraUI.Space.half
            result.append(NSAttributedString(string: string + "\n", attributes: [.font: font, .foregroundColor: color,
                                                                                 .paragraphStyle: style]))
        }
        add(story.title, DesignSystem.Text.title.font, Theme.text, after: NoraUI.Space.control)
        if story.isEmpty {
            add("За этот день Нора ничего не записала: музыка не играла, просьб не было.", DesignSystem.Text.body.font, Theme.textDim)
        }
        for section in story.sections where !section.lines.isEmpty {
            add(section.heading, DesignSystem.Text.heading.font, Theme.text, after: NoraUI.Space.small)
            for (index, line) in section.lines.enumerated() {
                add(line, DesignSystem.Text.body.font,
                    index == 0 ? Theme.text : Theme.textDim, after: index == section.lines.count - 1 ? NoraUI.Space.control : NoraUI.Space.half)
            }
        }
        text.textStorage?.setAttributedString(result)
    }

    private static func makeWindow() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 608, height: 520),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "История дня"
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = DesignSystem.surface.resolve(Theme.isLight)

        text.setAccessibilityLabel("История дня")
        text.isEditable = false
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 0, height: 0)
        text.autoresizingMask = [.width]
        text.frame = NSRect(x: 0, y: 0, width: 452, height: 400)
        text.isVerticallyResizable = true
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = text

        let buttons = NSStackView.horizontal(spacing: 8)
        buttons.translatesAutoresizingMaskIntoConstraints = false
        buttons.addArrangedSubview(makeCircleButton("chevron.left", diameter: 30, title: "День раньше", tint: Theme.textDim,
                                                    style: .ghost, target: actions, action: #selector(Actions.earlier)))
        buttons.addArrangedSubview(makeCircleButton("chevron.right", diameter: 30, title: "День позже", tint: Theme.textDim,
                                                    style: .ghost, target: actions, action: #selector(Actions.later)))
        buttons.addArrangedSubview(NSView())
        buttons.addArrangedSubview(makePillButton("Озвучить", symbol: "speaker.wave.2", height: 44,
                                                  target: actions, action: #selector(Actions.readStory)))
        buttons.addArrangedSubview(makePillButton("Скопировать", symbol: "doc.on.doc", height: 30,
                                                  target: actions, action: #selector(Actions.copyText)))
        buttons.addArrangedSubview(makePillButton("В Telegram", symbol: "paperplane", height: 30,
                                                  target: actions, action: #selector(Actions.telegram)))

        let content = NSView()
        content.addSubview(scroll)
        content.addSubview(buttons)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 40),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 14),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
        ])
        panel.contentView = content
        return panel
    }

    private final class Actions: NSObject {
        @objc func earlier() { DayStory.shift(-1) }
        @objc func later() { DayStory.shift(1) }
        @objc func readStory() {
            guard !AppLock.shared.isLocked else { return }
            Monitor.shared.speak(DayStory.story(for: DayStory.day).plain)
        }
        @objc func copyText() {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(DayStory.story(for: DayStory.day).plain, forType: .string)
            Monitor.shared.toast("История дня скопирована")
        }
        @objc func telegram() {
            guard TelegramBridge.chatID != nil else {
                Monitor.shared.toast("Подключите своего бота: «Настройки Норы» → «Telegram»")
                return
            }
            TelegramBridge.shared.send(DayStory.story(for: DayStory.day).plain)
            Monitor.shared.toast("Отправила историю дня в Telegram")
        }
    }

    private static func shift(_ days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day),
              Calendar.current.startOfDay(for: next) <= Calendar.current.startOfDay(for: Date()) else { return }
        day = next
        render()
    }
}
