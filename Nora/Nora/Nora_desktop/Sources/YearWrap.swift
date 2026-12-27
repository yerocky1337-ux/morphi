import AppKit

// MARK: - Итоги года

/// «Итоги года», как в музыкальных сервисах: сколько часов музыки, любимые исполнители и песни,
/// самый музыкальный месяц и день. Карточку можно сохранить картинкой или отправить себе в Telegram.
/// Открывается кнопкой «Итоги года» в «Мой топ», словами «итоги года» и сама 31 декабря вечером.
enum YearWrap {

    struct Summary: Equatable {
        var year: String
        var totalSeconds: Double
        var artists: [(name: String, seconds: Double)]
        var songs: [(name: String, seconds: Double)]
        var artistCount: Int
        var songCount: Int
        var bestMonth: String?
        var bestDay: (day: String, seconds: Double)?
        var daysWithMusic: Int

        static func == (a: Summary, b: Summary) -> Bool {
            a.year == b.year && a.totalSeconds == b.totalSeconds && a.artistCount == b.artistCount && a.songCount == b.songCount
        }
    }

    /// Итоги по журналам Норы. Чистая функция — самотест проверяет её на своих данных.
    static func make(year: String, artistLog: [String: [String: Double]], songLog: [String: [String: Double]]) -> Summary {
        var artists: [String: Double] = [:], songs: [String: Double] = [:], months: [String: Double] = [:]
        var bestDay: (String, Double)?
        var days = 0
        for (day, entries) in artistLog where day.hasPrefix(year + "-") {
            let total = entries.values.reduce(0, +)
            if total >= 60 { days += 1 }
            months[String(day.prefix(7)), default: 0] += total
            if total > (bestDay?.1 ?? 0) { bestDay = (day, total) }
            for (artist, seconds) in entries { artists[artist, default: 0] += seconds }
        }
        for (day, entries) in songLog where day.hasPrefix(year + "-") {
            for (song, seconds) in entries { songs[song, default: 0] += seconds }
        }
        func top(_ dict: [String: Double], _ count: Int) -> [(name: String, seconds: Double)] {
            dict.filter { $0.value >= 30 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(count).map { ($0.key, $0.value) }
        }
        let month = months.max { $0.value < $1.value }.map { Monitor.monthTitle($0.key).replacingOccurrences(of: "Топ · ", with: "") }
        return Summary(year: year, totalSeconds: artists.values.reduce(0, +), artists: top(artists, 5), songs: top(songs, 5),
                       artistCount: artists.filter { $0.value >= 30 }.count, songCount: songs.filter { $0.value >= 30 }.count,
                       bestMonth: month, bestDay: bestDay.map { ($0.0, $0.1) }, daysWithMusic: days)
    }

    static func hours(_ seconds: Double) -> String {
        let hours = Int(seconds / 3600)
        if hours >= 1 { return "\(hours) ч" }
        return "\(max(0, Int(seconds / 60))) мин"
    }

    /// «14 марта» из «2026-03-14».
    static func dayTitle(_ key: String) -> String {
        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "yyyy-MM-dd"
        guard let date = input.date(from: key) else { return key }
        let output = DateFormatter()
        output.locale = Locale(identifier: "ru_RU")
        output.dateFormat = "d MMMM"
        return output.string(from: date)
    }

    // MARK: Окно

    private static var window: NSPanel?
    private static var year = ""
    private static let holder = NSView()
    private static let actions = Actions()

    static func show(year: String? = nil) {
        self.year = year ?? String(Calendar.current.component(.year, from: Date()))
        if window == nil { window = makeWindow() }
        render()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 31 декабря после 21:00 — показать итоги сами, один раз за год.
    static func showIfYearEnds(now: Date = Date()) {
        let calendar = Calendar.current
        guard calendar.component(.month, from: now) == 12, calendar.component(.day, from: now) == 31,
              calendar.component(.hour, from: now) >= 21 else { return }
        let year = String(calendar.component(.year, from: now))
        guard UserDefaults.standard.string(forKey: "nora_year_wrap_shown") != year else { return }
        UserDefaults.standard.set(year, forKey: "nora_year_wrap_shown")
        show(year: year)
    }

    private static var summary: Summary {
        make(year: year, artistLog: Monitor.shared.listeningLog, songLog: Monitor.shared.trackListeningLog)
    }

    private static func render() {
        holder.subviews.forEach { $0.removeFromSuperview() }
        let card = makeCard(summary)
        holder.addSubview(card)
        card.pin(to: holder)
    }

    /// Карточка итогов — та же и на экране, и на картинке.
    static func makeCard(_ s: Summary) -> NSView {
        let card = makePanel(radius: NoraUI.Radius.panel, fill: DesignSystem.surface.resolve(Theme.isLight))
        let ink = Theme.text
        let secondary = Theme.textDim
        let inset = NoraUI.Space.section

        let column = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .leading)
        column.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(makeLabel("Итоги \(s.year) года", font: DesignSystem.Text.heading.font, color: ink))
        column.setCustomSpacing(NoraUI.Space.control, after: column.arrangedSubviews.last!)
        guard s.totalSeconds >= 60 else {
            column.addArrangedSubview(makeLabel("В \(s.year) году музыка в Норе ещё не играла", font: DesignSystem.Text.title.font, color: ink))
            card.addSubview(column)
            column.pin(to: card, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
            return card
        }
        column.addArrangedSubview(makeLabel(hours(s.totalSeconds), font: Theme.digits(NoraUI.Space.page * 2, .semibold), color: ink))
        column.addArrangedSubview(makeLabel("музыки за год · \(s.daysWithMusic) дн. с музыкой", font: Theme.text(14, .medium), color: secondary))
        column.setCustomSpacing(NoraUI.Space.section, after: column.arrangedSubviews.last!)

        func list(_ title: String, _ items: [(name: String, seconds: Double)]) -> NSView {
            let stack = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
            stack.addArrangedSubview(makeLabel(title, font: DesignSystem.Text.heading.font, color: ink))
            for (rank, item) in items.enumerated() {
                let row = NSStackView.horizontal(spacing: NoraUI.Space.small)
                row.addArrangedSubview(makeLabel("\(rank + 1)", font: Theme.rounded(15, .heavy), color: secondary))
                let name = makeLabel(item.name, font: Theme.text(14, rank == 0 ? .bold : .medium), color: ink)
                name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                row.addArrangedSubview(name)
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalToConstant: 240).isActive = true
            }
            return stack
        }
        let lists = NSStackView.horizontal(spacing: NoraUI.Space.section)
        lists.alignment = .top
        lists.addArrangedSubview(list("Исполнители", s.artists))
        lists.addArrangedSubview(list("Песни", s.songs))
        column.addArrangedSubview(lists)
        column.setCustomSpacing(NoraUI.Space.section, after: lists)

        let facts = NSStackView.horizontal(spacing: NoraUI.Space.section)
        func fact(_ value: String, _ caption: String) -> NSView {
            let stack = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
            stack.addArrangedSubview(makeLabel(value, font: Theme.rounded(20, .bold), color: ink))
            stack.addArrangedSubview(makeLabel(caption, font: Theme.text(11.5), color: secondary))
            return stack
        }
        facts.addArrangedSubview(fact("\(s.artistCount)", "исполнителей"))
        facts.addArrangedSubview(fact("\(s.songCount)", "песен"))
        if let month = s.bestMonth { facts.addArrangedSubview(fact(month.components(separatedBy: " ").first ?? month, "самый музыкальный месяц")) }
        if let day = s.bestDay { facts.addArrangedSubview(fact(dayTitle(day.day), "рекорд: \(hours(day.seconds))")) }
        column.addArrangedSubview(facts)

        card.addSubview(column)
        column.pin(to: card, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        return card
    }

    /// Картинка карточки — для сохранения и Telegram.
    static func image(_ s: Summary) -> Data? {
        let card = makeCard(s)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 10))
        host.appearance = NSAppearance(named: Theme.isLight ? .aqua : .darkAqua)
        host.addSubview(card)
        NSLayoutConstraint.activate([card.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                                     card.topAnchor.constraint(equalTo: host.topAnchor),
                                     card.widthAnchor.constraint(equalToConstant: 620)])
        host.layoutSubtreeIfNeeded()
        host.frame.size.height = card.fittingSize.height
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    private static func makeWindow() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 560),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Итоги года"
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = Theme.customBackground ?? Theme.auroraBottom
        holder.translatesAutoresizingMaskIntoConstraints = false

        let buttons = NSStackView.horizontal(spacing: 8)
        buttons.translatesAutoresizingMaskIntoConstraints = false
        buttons.addArrangedSubview(makeCircleButton("chevron.left", diameter: 30, title: "Год раньше", tint: Theme.textDim,
                                                    style: .ghost, target: actions, action: #selector(Actions.earlier)))
        buttons.addArrangedSubview(makeCircleButton("chevron.right", diameter: 30, title: "Год позже", tint: Theme.textDim,
                                                    style: .ghost, target: actions, action: #selector(Actions.later)))
        buttons.addArrangedSubview(NSView())
        buttons.addArrangedSubview(makePillButton("Сохранить картинку", symbol: "photo", height: 30,
                                                  target: actions, action: #selector(Actions.save)))
        buttons.addArrangedSubview(makePillButton("В Telegram", symbol: "paperplane", height: 30,
                                                  target: actions, action: #selector(Actions.telegram)))
        let content = NSView()
        content.addSubview(holder)
        content.addSubview(buttons)
        NSLayoutConstraint.activate([
            holder.topAnchor.constraint(equalTo: content.topAnchor, constant: 40),
            holder.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 30),
            holder.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -30),
            buttons.topAnchor.constraint(equalTo: holder.bottomAnchor, constant: 16),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
        ])
        panel.contentView = content
        return panel
    }

    private final class Actions: NSObject {
        @objc func earlier() { YearWrap.shift(-1) }
        @objc func later() { YearWrap.shift(1) }

        /// На Рабочий стол — без окна «Сохранить», чтобы ничего не зависло.
        @objc func save() {
            guard let url = writeImage(), let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return }
            let target = desktop.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: target)
            do {
                try FileManager.default.copyItem(at: url, to: target)
                NSWorkspace.shared.activateFileViewerSelecting([target])
                Monitor.shared.toast("Итоги сохранены на Рабочий стол")
            } catch {
                Monitor.shared.toast("Не получилось сохранить: \(error.localizedDescription)")
            }
        }

        @objc func telegram() {
            guard TelegramBridge.chatID != nil else {
                Monitor.shared.toast("Подключите своего бота: «Настройки Норы» → «Telegram»")
                return
            }
            guard let url = writeImage() else { return }
            TelegramBridge.shared.sendFile(url, caption: "Мои итоги \(YearWrap.year) года в Норе")
            Monitor.shared.toast("Отправила итоги в Telegram")
        }

        private func writeImage() -> URL? {
            guard let data = YearWrap.image(YearWrap.summary) else { return nil }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Итоги \(YearWrap.year) — Нора.png")
            return (try? data.write(to: url)) != nil ? url : nil
        }
    }

    private static func shift(_ step: Int) {
        guard let value = Int(year), value + step <= Calendar.current.component(.year, from: Date()) else { return }
        year = String(value + step)
        render()
    }
}
