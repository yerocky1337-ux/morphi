import AppKit
import SwiftUI

// MARK: - Погода

final class WeatherScreen: ScreenView {

    static let cities = ["Москва", "Санкт-Петербург", "Новосибирск", "Екатеринбург", "Казань",
                         "Нижний Новгород", "Челябинск", "Самара", "Омск", "Ростов-на-Дону",
                         "Уфа", "Красноярск", "Воронеж", "Пермь", "Волгоград"]

    private static let customCitiesKey = "nora_weather_custom_cities"
    private var customCities: [String] = []
    private var requested = false
    private var signature = ""
    private let cityField = NSTextField()
    private let cityList = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
    private let body = NSStackView.vertical(spacing: 0, alignment: .leading)

    private let placeLabel = makeFlowLabel("", font: DesignSystem.Text.title.font, lines: 2)
    private let updatedLabel = makeLabel("", font: DesignSystem.Text.caption.font, color: Theme.textDim, align: .right)
    private var refreshButton: NSButton?

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EEE"
        return f
    }()

    init() {
        super.init(title: "Погода", subtitle: "Прогноз для ваших городов",
                   symbol: "cloud.sun", useScaffold: true)
        configureScaffoldAction(title: "Добавить город", symbol: "plus") { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.cityField)
        }
        if !Monitor.isDemo {
            customCities = UserDefaults.standard.stringArray(forKey: Self.customCitiesKey) ?? []
            // Сохраняем выбранный ранее город, в том числе из настроек старой версии.
            rememberCity(Monitor.shared.weatherCity)
        }

        let split = NSStackView.horizontal(spacing: NoraUI.Space.control)
        split.alignment = .top
        let side = buildSide()
        let main = buildMain()
        split.addArrangedSubview(side)
        split.addArrangedSubview(main)
        main.setContentHuggingPriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            side.widthAnchor.constraint(equalToConstant: 232),
            side.heightAnchor.constraint(equalTo: split.heightAnchor),
            main.heightAnchor.constraint(equalTo: split.heightAnchor),
            split.heightAnchor.constraint(greaterThanOrEqualToConstant: 460),
        ])
        fillsWindowHeight = true
        addRow(split)

        let monitor = Monitor.shared
        if Monitor.isDemo && monitor.weatherReport == nil { monitor.refreshWeather() }
        render(monitor)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let panel = makePanel(radius: NoraUI.Radius.card)
        let column = NSStackView.vertical(spacing: NoraUI.Space.medium, alignment: .leading)
        panel.addSubview(column)
        let inset = NoraUI.Space.medium
        column.pin(to: panel, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        column.addArrangedSubview(makeLabel("Города", font: DesignSystem.Text.heading.font))

        let (scroll, _) = makePanelScroll(cityList)
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        scroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)

        configureFormInput(cityField, name: "Название города", placeholder: "Введите город")
        sizeWorkspaceControl(cityField)
        cityField.target = self
        cityField.action = #selector(customCity)
        let add = makeCircleButton("plus", diameter: NoraUI.controlHeight, title: "Добавить город", style: .accent,
                                   target: self, action: #selector(customCity))
        let composer = NSStackView.horizontal(spacing: NoraUI.Space.small)
        composer.alignment = .centerY
        composer.addArrangedSubview(cityField)
        composer.addArrangedSubview(add)
        column.addArrangedSubview(composer)
        composer.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return panel
    }

    private func buildMain() -> NSView {
        let panel = makePanel(radius: NoraUI.Radius.card)
        let inset = NoraUI.Space.control
        let top = NSStackView.horizontal(spacing: NoraUI.Space.small)
        top.alignment = .centerY
        top.addArrangedSubview(placeLabel)
        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        top.addArrangedSubview(flex)
        top.addArrangedSubview(updatedLabel)
        let refresh = makeCircleButton("arrow.clockwise", diameter: NoraUI.controlHeight, title: "Обновить прогноз",
                                       style: .ghost, target: self, action: #selector(reload))
        refreshButton = refresh
        top.addArrangedSubview(refresh)
        panel.addSubview(top)

        let (scroll, _) = makePanelScroll(body, insets: NSEdgeInsets(top: NoraUI.Space.small, left: inset,
                                                                    bottom: inset, right: inset))
        panel.addSubview(scroll)
        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: inset),
            top.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -inset),
            top.topAnchor.constraint(equalTo: panel.topAnchor, constant: inset),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
        ])
        return panel
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if !requested && monitor.weatherReport == nil && monitor.weatherText.isEmpty && !monitor.weatherLoading {
            requested = true
            monitor.refreshWeather()
        }
        if forecastSignature(monitor) != signature { render(monitor) }
    }

    private func forecastSignature(_ monitor: Monitor) -> String {
        [monitor.weatherCity, String(monitor.weatherLoading), String(monitor.weatherUpdated?.timeIntervalSince1970 ?? 0),
         monitor.weatherError ?? "", monitor.weatherText].joined(separator: "|")
    }

    private func render(_ monitor: Monitor) {
        signature = forecastSignature(monitor)
        renderCities(monitor)
        placeLabel.stringValue = monitor.weatherCity
        placeLabel.toolTip = monitor.weatherCity
        refreshButton?.isEnabled = !monitor.weatherLoading
        let report = monitor.weatherReport.flatMap { $0.city == monitor.weatherCity ? $0 : nil }
        if monitor.weatherLoading {
            updatedLabel.stringValue = report == nil ? "" : "Обновляем…"
        } else if report != nil, let updated = monitor.weatherUpdated {
            let prefix = monitor.weatherError == nil ? "Обновлено в " : "Последний прогноз в "
            updatedLabel.stringValue = prefix + Self.clock.string(from: updated)
        } else {
            updatedLabel.stringValue = ""
        }
        updatedLabel.isHidden = updatedLabel.stringValue.isEmpty
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }

        if let message = monitor.weatherError, !monitor.weatherLoading {
            if monitor.weatherText.isEmpty {
                addStatus(ErrorState(title: "Не удалось загрузить прогноз", message: message) { [weak self] in
                    self?.reload()
                })
            } else {
                addStatus(EmptyState(title: "Краткий прогноз", message: monitor.weatherText, symbol: "cloud.sun",
                                     actionTitle: "Обновить") { [weak self] in self?.reload() })
            }
        }
        guard let report else {
            if monitor.weatherLoading || monitor.weatherError == nil {
                addStatus(LoadingState(title: "Загружаем прогноз…"))
            }
            return
        }

        renderHero(report)
        renderHours(report)
        renderDays(report)
        renderDetails(report)
    }

    private func addStatus<Content: View>(_ content: Content) {
        let host = NSHostingView(rootView: content)
        host.translatesAutoresizingMaskIntoConstraints = false
        host.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        add(host, spacing: NoraUI.Space.control)
        host.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    private func renderCities(_ monitor: Monitor) {
        let focusedID = (window?.firstResponder as? PanelActionRow)?.identifier
        cityList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var cities = customCities + Self.cities
        if !cities.contains(monitor.weatherCity) { cities.insert(monitor.weatherCity, at: 0) }
        for city in cities {
            let current = city == monitor.weatherCity
            let row = PanelActionRow(label: city, selected: current)
            row.identifier = NSUserInterfaceItemIdentifier(city)
            let content = NSStackView.horizontal(spacing: NoraUI.Space.small)
            content.alignment = .centerY
            let title = makeLabel(city, font: current ? Theme.text(13, .semibold) : DesignSystem.Text.body.font)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            content.addArrangedSubview(title)
            content.addArrangedSubview(NSView())
            if current, let report = monitor.weatherReport, report.city == city {
                content.addArrangedSubview(makeLabel("\(report.temp)°", font: Theme.digits(13, .medium), align: .right))
                row.setAccessibilityHelp("Температура: \(report.temp)°")
            }
            row.addSubview(content)
            content.pin(to: row, insets: NSEdgeInsets(top: NoraUI.Space.small, left: NoraUI.Space.small,
                                                      bottom: NoraUI.Space.small, right: NoraUI.Space.small))
            row.onTap = { [weak self] in self?.pick(city) }
            row.menuProvider = { [weak self] in self?.cityMenu(city) }
            cityList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: cityList.widthAnchor).isActive = true
        }
        if let focusedID, let row = cityList.arrangedSubviews.first(where: { $0.identifier == focusedID }) {
            window?.makeFirstResponder(row)
        }
    }

    private func renderHero(_ report: WeatherReport) {
        let hero = makePanel(radius: NoraUI.Radius.card, fill: Theme.veil(0.06))
        let reading = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
        reading.addArrangedSubview(makeLabel("\(report.temp)°", font: Theme.digits(52, .semibold)))
        let note = makeFlowLabel("\(report.description) · ощущается как \(report.feelsLike)°",
                                 font: DesignSystem.Text.body.font, lines: 2)
        reading.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo: reading.widthAnchor).isActive = true
        if let today = report.days.first {
            reading.addArrangedSubview(makeLabel("Макс. \(today.maxTemp)° · мин. \(today.minTemp)°",
                                                 font: DesignSystem.Text.caption.font, color: Theme.textDim))
        }
        let icon = makeSymbol(report.symbol, size: 40, weight: .regular, color: Theme.accent)
        icon.setAccessibilityElement(false)
        let header = NSStackView.horizontal(spacing: NoraUI.Space.control)
        header.alignment = .centerY
        header.addArrangedSubview(reading)
        header.addArrangedSubview(NSView())
        header.addArrangedSubview(icon)
        hero.addSubview(header)
        let inset = NoraUI.Space.control
        header.pin(to: hero, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        add(hero, spacing: NoraUI.Space.section)
        hero.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    private func renderHours(_ report: WeatherReport) {
        let hours = report.upcomingHours
        guard !hours.isEmpty else { return }
        add(makeLabel("По часам", font: DesignSystem.Text.heading.font), spacing: NoraUI.Space.small)
        let grid = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .leading)
        var strip = NSStackView.horizontal(spacing: NoraUI.Space.small)
        for (index, hour) in hours.prefix(8).enumerated() {
            if index.isMultiple(of: 4) {
                strip = NSStackView.horizontal(spacing: NoraUI.Space.small)
                strip.distribution = .fillEqually
                grid.addArrangedSubview(strip)
                strip.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
            }
            let cell = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .centerX)
            cell.wantsLayer = true
            cell.layer?.cornerRadius = NoraUI.Radius.control
            cell.layer?.cornerCurve = .continuous
            cell.layer?.backgroundColor = (index == 0 ? Theme.selectionTint(0.13) : Theme.veil(0.04)).cgColor
            cell.edgeInsets = NSEdgeInsets(top: NoraUI.Space.small, left: NoraUI.Space.half,
                                          bottom: NoraUI.Space.small, right: NoraUI.Space.half)
            let time = index == 0 ? "Сейчас" : Self.clock.string(from: hour.time)
            cell.addArrangedSubview(makeLabel(time, font: DesignSystem.Text.caption.font, color: Theme.textDim))
            cell.addArrangedSubview(makeLabel("\(hour.temp)°", font: Theme.digits(17, .medium)))
            let rain = "\(hour.rainChance)%"
            let precipitation = NSStackView.horizontal(spacing: NoraUI.Space.half)
            precipitation.alignment = .centerY
            precipitation.addArrangedSubview(makeSymbol("drop", size: 10, color: Theme.textDim))
            precipitation.addArrangedSubview(makeLabel(rain, font: DesignSystem.Text.caption.font, color: Theme.textDim))
            precipitation.toolTip = "Вероятность осадков: " + rain
            cell.addArrangedSubview(precipitation)
            cell.setAccessibilityElement(true)
            cell.setAccessibilityLabel("\(time), \(hour.temp)°, вероятность осадков \(rain)")
            strip.addArrangedSubview(cell)
        }
        add(grid, spacing: NoraUI.Space.section)
        grid.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    /// Три дня: день, состояние, минимум, полоса диапазона, максимум.
    private func renderDays(_ report: WeatherReport) {
        guard !report.days.isEmpty else { return }
        add(makeLabel("Прогноз на три дня", font: DesignSystem.Text.heading.font), spacing: NoraUI.Space.small)
        let low = report.days.map { $0.minTemp }.min() ?? 0
        let high = report.days.map { $0.maxTemp }.max() ?? 1
        let span = CGFloat(max(1, high - low))
        for (index, day) in report.days.enumerated() {
            let row = NSStackView.horizontal(spacing: NoraUI.Space.small)
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: NoraUI.Space.small, left: 0, bottom: NoraUI.Space.small, right: 0)
            let name = index == 0 ? "Сегодня" : (index == 1 ? "Завтра" : Self.weekday.string(from: day.date).capitalized)
            let title = makeFlowLabel(name, font: DesignSystem.Text.body.font, lines: 1)
            let fullDay = day.date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "ru_RU")))
            title.toolTip = fullDay.capitalized
            title.setAccessibilityLabel(fullDay.capitalized)
            title.widthAnchor.constraint(equalToConstant: 84).isActive = true
            let description = WeatherReport.describe(day.code)
            let condition = makeFlowLabel(description, font: DesignSystem.Text.caption.font, color: Theme.textDim, lines: 2)
            condition.toolTip = description
            condition.widthAnchor.constraint(lessThanOrEqualToConstant: 140).isActive = true
            condition.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let minLabel = makeLabel("\(day.minTemp)°", font: Theme.digits(12), color: Theme.textDim,
                                     align: .right)
            minLabel.widthAnchor.constraint(equalToConstant: 38).isActive = true
            let bar = RangeBarView(start: CGFloat(day.minTemp - low) / span,
                                   end: CGFloat(day.maxTemp - low) / span)
            bar.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            let maxLabel = makeLabel("\(day.maxTemp)°", font: Theme.digits(12, .medium), align: .right)
            maxLabel.widthAnchor.constraint(equalToConstant: 38).isActive = true
            for view in [title, condition, minLabel, bar, maxLabel] as [NSView] { row.addArrangedSubview(view) }
            add(row, spacing: 0)
            row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            if index < report.days.count - 1 {
                add(Instrument.ruleView(color: Instrument.ruleSoft), spacing: 0)
                body.arrangedSubviews.last?.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            }
        }
        if let tail = body.arrangedSubviews.last { body.setCustomSpacing(NoraUI.Space.section, after: tail) }
    }

    /// Подробности — таблицей в три столбца, без плиток.
    private func renderDetails(_ report: WeatherReport) {
        add(makeLabel("Подробности", font: DesignSystem.Text.heading.font), spacing: NoraUI.Space.small)
        let today = report.days.first
        let items: [(String, String, String)] = [
            ("Влажность", "\(report.humidity)%", report.humidity > 80 ? "очень влажно" : "комфортно"),
            ("Ветер", "\(report.wind) м/с", report.windDirection.isEmpty ? "—" : report.windDirection),
            ("Давление", "\(report.pressure)", "мм рт. ст."),
            ("УФ-индекс", "\(report.uvIndex)", report.uvIndex >= 6 ? "высокий" : (report.uvIndex >= 3 ? "средний" : "низкий")),
            ("Видимость", "\(report.visibility) км", report.visibility >= 10 ? "отличная" : "ограничена"),
            ("Восход", today?.sunrise ?? "—", "закат " + (today?.sunset ?? "—")),
        ]
        let grid = NSStackView.vertical(spacing: 0, alignment: .leading)
        for start in stride(from: 0, to: items.count, by: 3) {
            let row = NSStackView.horizontal(spacing: NoraUI.Space.control)
            row.distribution = .fillEqually
            for item in items[start..<min(start + 3, items.count)] {
                let cell = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
                cell.edgeInsets = NSEdgeInsets(top: NoraUI.Space.small, left: NoraUI.Space.half,
                                              bottom: NoraUI.Space.small, right: NoraUI.Space.half)
                cell.addArrangedSubview(makeLabel(item.0, font: DesignSystem.Text.caption.font, color: Theme.textDim))
                cell.addArrangedSubview(makeLabel(item.1, font: Theme.digits(16, .medium)))
                let note = makeLabel(item.2, font: DesignSystem.Text.caption.font, color: Theme.textDim)
                note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                cell.addArrangedSubview(note)
                row.addArrangedSubview(cell)
            }
            grid.addArrangedSubview(Instrument.ruleView(color: Instrument.ruleSoft))
            grid.arrangedSubviews.last?.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
            grid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
        add(grid, spacing: 0)
        grid.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    private func add(_ view: NSView, spacing: CGFloat) {
        body.addArrangedSubview(view)
        body.setCustomSpacing(spacing, after: view)
    }

    // MARK: Действия

    private func pick(_ city: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let monitor = Monitor.shared
            guard monitor.weatherCity != city else {
                self.render(monitor)
                return
            }
            monitor.setWeatherCity(city)
            self.render(monitor)
        }
    }

    private func rememberCity(_ city: String) {
        let cities = Self.cities + customCities
        guard !cities.contains(where: { $0.localizedCaseInsensitiveCompare(city) == .orderedSame }) else { return }
        customCities.insert(city, at: 0)
        saveCities()
    }

    private func saveCities() {
        if !Monitor.isDemo { UserDefaults.standard.set(customCities, forKey: Self.customCitiesKey) }
    }

    @objc private func customCity() {
        let name = cityField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let city = (Self.cities + customCities).first { $0.localizedCaseInsensitiveCompare(name) == .orderedSame } ?? name
        rememberCity(city)
        cityField.stringValue = ""
        pick(city)
    }

    private func cityMenu(_ city: String) -> NSMenu {
        let menu = NSMenu()
        let current = city == Monitor.shared.weatherCity
        let main = NSMenuItem(title: current ? "Обновить прогноз" : "Показать прогноз",
                              action: current ? #selector(reload) : #selector(menuPickCity(_:)), keyEquivalent: "")
        main.target = self
        main.representedObject = city
        menu.addItem(main)
        if customCities.contains(city) {
            let remove = NSMenuItem(title: "Убрать город", action: #selector(menuRemoveCity(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = city
            menu.addItem(remove)
        }
        return menu
    }

    @objc private func menuPickCity(_ sender: NSMenuItem) {
        if let city = sender.representedObject as? String { pick(city) }
    }

    @objc private func menuRemoveCity(_ sender: NSMenuItem) {
        guard let city = sender.representedObject as? String,
              let index = customCities.firstIndex(of: city) else { return }
        let monitor = Monitor.shared
        let wasSelected = city == monitor.weatherCity
        let fallback = Self.cities[0]
        customCities.remove(at: index)
        saveCities()
        if wasSelected { pick(fallback) } else { render(monitor) }
        monitor.onToast?("Город «\(city)» убран", { [weak self] in
            guard let self, !self.customCities.contains(city) else { return }
            self.customCities.insert(city, at: min(index, self.customCities.count))
            self.saveCities()
            if wasSelected && monitor.weatherCity == fallback {
                self.pick(city)
            } else {
                self.render(monitor)
            }
        })
    }

    @objc private func reload() {
        Monitor.shared.refreshWeather()
        render(Monitor.shared)
    }
}

/// Полоса диапазона температур дня на общей шкале трёх дней:
/// волосяная дорожка и отрезок между минимумом и максимумом.
private final class RangeBarView: NSView {

    private let start: CGFloat
    private let end: CGFloat

    init(start: CGFloat, end: CGFloat) {
        self.start = max(0, min(1, start))
        self.end = max(0, min(1, end))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 12).isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func draw(_ dirtyRect: NSRect) {
        let mid = bounds.midY
        Instrument.ruleSoft.setFill()
        NSRect(x: 0, y: mid - 0.5, width: bounds.width, height: 1).fill()
        let from = bounds.width * start
        let to = max(from + 3, bounds.width * end)
        Instrument.amber.withAlphaComponent(0.85).setFill()
        NSRect(x: from, y: mid - 1.5, width: to - from, height: 3).fill()
        Instrument.inkFaint.setFill()
        NSRect(x: from.rounded(), y: mid - 4, width: 1, height: 8).fill()
        NSRect(x: to.rounded() - 1, y: mid - 4, width: 1, height: 8).fill()
    }
}
// MARK: - Конвертер

/// Конвертер как пульт прибора: строка ввода, тёмное табло с ответом,
/// таблица курсов и журнал переводов. Всё держится на моноширинных цифрах
/// и волосяных линейках — без плиток со значками, скруглений и градиентов.
