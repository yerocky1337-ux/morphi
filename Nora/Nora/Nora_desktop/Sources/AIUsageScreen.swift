import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class AIUsageScreen: ScreenView {
    private enum Tab: Int {
        case sources, apps
    }

    private let tabs = NSSegmentedControl(labels: ["Источники", "Приложения"], trackingMode: .selectOne,
                                          target: nil, action: nil)
    private var tab: Tab = .sources
    private let period = NSSegmentedControl(labels: AIUsagePeriod.allCases.map(\.title), trackingMode: .selectOne,
                                            target: nil, action: nil)
    private let status = makeNote()
    private lazy var refreshButton = makePillButton("Обновить", symbol: "arrow.clockwise",
                                                   target: self, action: #selector(refreshUsage))
    private lazy var addAppButton = makePillButton("Добавить приложение", symbol: "plus",
                                                  target: self, action: #selector(addApp))
    private let content = NSStackView.vertical(spacing: DesignSystem.Spacing.control)
    private var report: AIUsageReport?
    private var refreshedAt: Date?
    private var loading = false
    private var pricingChangedDuringRefresh = false
    private var dashboardPeriods: [AIUsagePeriod: AIUsageDashboardData] = [:]
    private var dashboardHost: NSView?
    private var legacyRows: [NSView] = []
    private var dashboardWidth: CGFloat?
    private var updateDashboard: ((AIUsagePresentation) -> Void)?
    private var appUsage: [AIAppUsage] = []
    private var appLimits: [String: Int64] = AIAppLimits.all()
    private var appsAt: Date?
    private var appsLoading = false

    init() {
        super.init(title: "Мониторинг ИИ", subtitle: "Использование моделей и лимиты подписок", symbol: "chart.bar")
        tabs.selectedSegment = Tab.sources.rawValue
        tabs.target = self
        tabs.action = #selector(tabChanged)
        tabs.setAccessibilityLabel("Раздел мониторинга")
        sizeWorkspaceControl(tabs)

        let tabRow = NSStackView.horizontal(spacing: 10)
        tabRow.alignment = .centerY
        tabRow.addArrangedSubview(tabs)
        tabRow.addArrangedSubview(NSView())
        addAppButton.isHidden = true
        addAppButton.setContentHuggingPriority(.required, for: .horizontal)
        addAppButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        tabRow.addArrangedSubview(addAppButton)
        addRow(tabRow)

        period.selectedSegment = AIUsagePeriod.today.rawValue
        period.target = self
        period.action = #selector(periodChanged)
        period.setAccessibilityLabel("Период использования")
        sizeWorkspaceControl(period)

        let toolbar = NSStackView.horizontal(spacing: 10)
        toolbar.alignment = .centerY
        period.setContentCompressionResistancePriority(.required, for: .horizontal)
        toolbar.addArrangedSubview(period)
        toolbar.addArrangedSubview(NSView())
        toolbar.addArrangedSubview(refreshButton)
        addRow(toolbar)
        addRow(status)
        addRow(content)
        status.stringValue = "Откройте экран, чтобы загрузить данные."
        if #available(macOS 13, *) { installDashboard() }
        if Monitor.isDemo {
            installSample()
            appUsage = Self.sampleApps(at: Date())
            appsAt = Date()
            appLimits["dev.zcode.app"] = 60_000_000
            appLimits["ai.gigatool.desktop"] = 1_200_000_000
            if ProcessInfo.processInfo.environment["NORA_USAGE_TAB"] == "apps" {
                tab = .apps
                tabs.selectedSegment = Tab.apps.rawValue
                addAppButton.isHidden = false
                setSubtitle("Токены и лимиты приложений с ИИ на этом Mac")
            }
        }
        render()
    }

    @available(macOS 13, *)
    private func installDashboard() {
        legacyRows = stack.arrangedSubviews
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.sizingOptions = [.intrinsicContentSize]
        host.setContentHuggingPriority(.defaultLow, for: .horizontal)
        host.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let dashboard: (AIUsagePresentation) -> AIUsageDashboard = { [weak self] presentation in
            AIUsageDashboard(presentation: presentation, isDemo: Monitor.isDemo,
                refresh: { [weak self] in self?.refreshUsage() },
                openApps: { [weak self] in
                    self?.tabs.selectedSegment = Tab.apps.rawValue
                    self?.tabChanged()
                },
                editPricing: { [weak self] in self?.openPricing() },
                saveBudget: { [weak self] amount in
                    try AIUsageReader.saveBudget(amount)
                    guard let self else { return }
                    if self.loading { self.pricingChangedDuringRefresh = true }
                    else { self.refreshUsage() }
                },
                connectLimits: { [weak self] provider in
                    if provider == .claude { self?.claudeSetup() }
                })
        }
        if #available(macOS 14, *) {
            let state = AIUsageDashboardState()
            host.rootView = AnyView(AIUsageObservedDashboard(state: state, dashboard: dashboard))
            updateDashboard = { state.presentation = $0 }
        } else {
            updateDashboard = { [weak host] in host?.rootView = AnyView(dashboard($0)) }
        }
        dashboardHost = host
        addRow(host)
        NotificationCenter.default.addObserver(self, selector: #selector(updatePresentation),
                                               name: .noraGlassChanged, object: nil)
    }

    private func openPricing() {
        do {
            let url = try AIUsageReader.preparePricing()
            guard let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return
            }
            NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: .init()) { _, error in
                if error != nil { DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            }
        } catch {
            Monitor.shared.toast("Не удалось открыть файл цен: " + error.localizedDescription)
        }
    }

    override func layout() {
        super.layout()
        guard let host = dashboardHost, !host.isHidden, host.bounds.width > 1,
              abs(host.bounds.width - (dashboardWidth ?? 0)) > 0.5 else { return }
        dashboardWidth = host.bounds.width
        updatePresentation()
        host.invalidateIntrinsicContentSize()
    }

    @objc private func updatePresentation() {
        updateDashboard?(.init(periods: dashboardPeriods, refreshedAt: refreshedAt,
                               pricingUnavailable: report?.pricingUnavailable ?? false, isRefreshing: loading,
                               width: dashboardWidth, glassEnabled: !Glass.prefersSolid))
    }

    private func installSample() {
        let now = Date()
        let sample = AIUsageReport.designPreview(at: now)
        report = sample
        dashboardPeriods = sample.dashboardPeriods(at: now)
        refreshedAt = now
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        if tab == .apps {
            if appUsage.isEmpty { refreshApps() }
        } else if report == nil {
            refreshUsage()
        }
    }

    override func refresh(_ monitor: Monitor) {
        guard window?.isVisible == true else { return }
        if tab == .apps {
            if let appsAt, Date().timeIntervalSince(appsAt) >= 90 { refreshApps() }
        } else if let refreshedAt, Date().timeIntervalSince(refreshedAt) >= 90 {
            refreshUsage()
        }
    }

    @objc private func tabChanged() {
        tab = Tab(rawValue: tabs.selectedSegment) ?? .sources
        addAppButton.isHidden = tab != .apps
        setSubtitle(tab == .sources ? "Использование моделей и лимиты подписок"
                                    : "Токены и лимиты приложений с ИИ на этом Mac")
        render()
        if tab == .apps, appsAt == nil { refreshApps() }
        if tab == .sources, report == nil { refreshUsage() }
    }

    @objc private func addApp() {
        let panel = NSOpenPanel()
        panel.title = "Выберите приложение с ИИ"
        panel.prompt = "Добавить"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        AIApps.addPath(url.path)
        appUsage = []
        appsAt = nil
        refreshApps()
    }

    @objc private func refreshUsage() {
        if tab == .apps {
            refreshApps()
            return
        }
        guard !loading else { return }
        if Monitor.isDemo {
            installSample()
            render()
            return
        }
        loading = true
        updatePresentation()
        refreshButton.isEnabled = false
        status.stringValue = "Читаю локальную историю…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let now = Date()
            let result = AIUsageReader.read(now: now)
            let periods = result.dashboardPeriods(at: now)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.loading = false
                self.refreshButton.isEnabled = true
                self.report = result
                if !self.pricingChangedDuringRefresh, !Incognito.isOn, !AppLock.shared.isLocked,
                   !Monitor.shared.quietMode, let message = UsageBudget.warning(result, now: now) {
                    Monitor.shared.toast(message)
                }
                self.dashboardPeriods = periods
                self.refreshedAt = now
                self.render()
                if self.pricingChangedDuringRefresh {
                    self.pricingChangedDuringRefresh = false
                    self.refreshUsage()
                }
            }
        }
    }

    private func refreshApps() {
        guard !appsLoading else { return }
        if Monitor.isDemo {
            appUsage = Self.sampleApps(at: Date())
            appsAt = Date()
            render()
            return
        }
        appsLoading = true
        refreshButton.isEnabled = false
        status.stringValue = "Смотрю приложения с ИИ…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let apps = AIApps.installed()
            let usage = AIAppReader.read(apps: apps, now: Date())
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.appsLoading = false
                self.refreshButton.isEnabled = true
                self.appUsage = usage
                self.appsAt = Date()
                self.render()
            }
        }
    }

    @objc private func periodChanged() { render() }

    private func render() {
        if let host = dashboardHost {
            let showDashboard = tab == .sources
            host.isHidden = !showDashboard
            legacyRows.forEach { $0.isHidden = showDashboard }
            if showDashboard { updatePresentation(); return }
        }
        refreshButton.isEnabled = tab == .sources ? !loading : !appsLoading
        if tab == .apps { renderApps() } else { renderSources() }
    }

    private func renderSources() {
        guard let report else { return }
        let now = Date()
        let calendar = Calendar.current
        let range = AIUsagePeriod(rawValue: period.selectedSegment) ?? .today
        let since = range.start(at: now, calendar: calendar)
        let totals = report.totals(since: since, through: now)
        var notes: [String] = []
        if Monitor.isDemo { notes.append("Пример данных") }
        if let refreshedAt { notes.append("Обновлено в \(time(refreshedAt))") }
        if !report.incomplete.isEmpty {
            notes.append("Неполные данные: " + AIUsageProvider.allCases.filter(report.incomplete.contains).map(\.rawValue).joined(separator: ", "))
        }
        status.stringValue = notes.joined(separator: " · ")

        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let models = report.modelTotals(since: since, through: now)
        let total = totals.values.reduce(Int64(0), +)
        let records = models.reduce(0) { $0 + $1.records }
        let namedModels = Set(models.compactMap(\.model)).count
        let hasSources = !report.sources.isEmpty
        let metrics = [
            metric("Токены", value: hasSources ? formatted(total) : "—", detail: "За выбранный период", symbol: "number"),
            metric("Записи", value: hasSources ? formatted(Int64(records)) : "—", detail: "В локальных журналах", symbol: "list.bullet.rectangle"),
            metric("Модели", value: hasSources ? formatted(Int64(namedModels)) : "—", detail: "С известным названием", symbol: "cpu"),
            metric("Источники", value: "\(report.sources.count) из \(AIUsageProvider.allCases.count)",
                   detail: "Доступные журналы", symbol: "externaldrive"),
        ]
        let metricPairs = stride(from: 0, to: metrics.count, by: 2).map { index -> NSStackView in
            let pair = NSStackView.horizontal(spacing: 10)
            pair.distribution = .fillEqually
            pair.alignment = .top
            for card in metrics[index..<(index + 2)] { pair.addArrangedSubview(card) }
            return pair
        }
        addBlock(AIUsageAdaptiveRow(panels: metricPairs, minimumWidth: 700))

        let graph = CardView(title: "Использование по времени", symbol: "chart.xyaxis.line")
        if records > 0 {
            let providers = AIUsageProvider.allCases.filter { totals[$0] != nil }
            let values = report.graph(period: range, now: now, calendar: calendar)
            let chart = AIUsageChart(values: values, providers: providers, period: range,
                                     activeThrough: range.bucket(for: now, calendar: calendar) ?? now)
            append(chart, to: graph.content)
            let legend = NSStackView.horizontal(spacing: 12)
            for provider in providers {
                let label = makeLabel("● " + provider.rawValue, font: Theme.text(11, .medium),
                                      color: AIUsageChart.color(provider))
                label.setContentHuggingPriority(.required, for: .horizontal)
                legend.addArrangedSubview(label)
            }
            legend.addArrangedSubview(NSView())
            append(legend, to: graph.content)
        } else {
            append(makeNote(hasSources ? "За выбранный период записей нет." : "Локальные журналы пока недоступны."),
                   to: graph.content)
        }
        addBlock(graph)

        let providers = AIUsageProvider.allCases.map { provider -> CardView in
            let tint = AIUsageChart.color(provider)
            let card = CardView()
            let heading = makeFlowLabel(provider.rawValue, font: Theme.text(16, .semibold), color: tint, lines: 1)
            append(heading, to: card.content)
            let model = makeFlowLabel(report.latest[provider]?.model ?? "Модель пока неизвестна",
                                      font: Theme.text(12), color: Theme.textDim, lines: 2)
            append(model, to: card.content)
            if report.sources.contains(provider) {
                append(makeNote("\(formatted(totals[provider] ?? 0)) токенов за период"), to: card.content)
            } else {
                append(makeNote("Локальная история недоступна."), to: card.content)
            }
            if provider == .openCode {
                append(makeNote("Лимиты зависят от подключённого провайдера."), to: card.content)
            } else {
                let limits = report.limits[provider]
                addWindow("5 часов", limit: limits?.session, now: now, tint: tint, to: card)
                addWindow("Неделя", limit: limits?.week, now: now, tint: tint, to: card)
                if let limits { append(makeNote("Снимок: \(dateAndTime(limits.date))"), to: card.content) }
                if provider == .claude {
                    card.content.addArrangedSubview(makePillButton("Подключить лимиты", symbol: "link",
                                                                   target: self, action: #selector(claudeSetup)))
                }
            }
            return card
        }
        addBlock(AIUsageAdaptiveRow(panels: providers, minimumWidth: 640))
        addBlock(modelTable(models))
    }

    private func metric(_ title: String, value: String, detail: String, symbol: String) -> CardView {
        let card = CardView()
        let heading = NSStackView.horizontal(spacing: 6)
        heading.alignment = .centerY
        let icon = makeSymbol(symbol, size: 13, color: Theme.accent)
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
        let label = makeLabel(title, font: Theme.text(12, .medium), color: Theme.textDim)
        label.setContentHuggingPriority(.required, for: .horizontal)
        heading.addArrangedSubview(icon)
        heading.addArrangedSubview(label)
        heading.addArrangedSubview(NSView())
        append(heading, to: card.content)
        append(makeFlowLabel(value, font: Theme.digits(24, .semibold), lines: 1), to: card.content)
        append(makeNote(detail), to: card.content)
        return card
    }

    private func modelTable(_ models: [AIUsageModelTotal]) -> CardView {
        let card = CardView(title: "Модели", symbol: "cpu")
        guard !models.isEmpty else {
            append(makeNote("Модели появятся после первого обращения к ИИ."), to: card.content)
            return card
        }
        let rows = NSStackView.vertical(spacing: 7, alignment: .leading)
        func row(_ model: String, _ tokens: String, _ records: String, header: Bool = false) {
            let line = NSStackView.horizontal(spacing: 10)
            line.alignment = .firstBaseline
            let name = makeFlowLabel(model, font: Theme.text(12, header ? .medium : .regular),
                                     color: header ? Theme.textMuted : Theme.text, lines: 2)
            line.addArrangedSubview(name)
            name.setContentHuggingPriority(.defaultLow, for: .horizontal)
            for (value, width) in [(tokens, CGFloat(111)), (records, CGFloat(76))] {
                let label = makeLabel(value, font: Theme.digits(12), color: header ? Theme.textMuted : Theme.text, align: .right)
                line.addArrangedSubview(label)
                label.widthAnchor.constraint(equalToConstant: width).isActive = true
            }
            append(line, to: rows)
        }
        row("Модель и источник", "Токены", "Записи", header: true)
        for model in models {
            append(Instrument.ruleView(), to: rows)
            row("\(model.model ?? "Без названия") · \(model.provider.rawValue)",
                formatted(model.tokens), formatted(Int64(model.records)))
        }
        append(rows, to: card.content)
        return card
    }

    // MARK: Приложения с ИИ на Mac

    private func renderApps() {
        let now = Date()
        let calendar = Calendar.current
        let range = AIUsagePeriod(rawValue: period.selectedSegment) ?? .today
        let since = range.start(at: now, calendar: calendar)
        var notes: [String] = []
        if Monitor.isDemo { notes.append("Пример данных") }
        if let appsAt { notes.append("Обновлено в \(time(appsAt))") }
        let incomplete = appUsage.filter(\.incomplete).map(\.app.name)
        if !incomplete.isEmpty { notes.append("Неполные данные: " + incomplete.joined(separator: ", ")) }
        status.stringValue = notes.joined(separator: " · ")

        content.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let models = appModelTotals(since: since)
        let total = appUsage.reduce(Int64(0)) { $0 + $1.tokens(since: since) }
        let withData = appUsage.filter(\.sourceFound).count
        let metrics = [
            metric("Приложения", value: "\(appUsage.count)", detail: "Найдено на этом Mac", symbol: "square.grid.2x2"),
            metric("С данными", value: "\(withData) из \(appUsage.count)", detail: "Есть локальные записи",
                   symbol: "internaldrive"),
            metric("Токены", value: formatted(total), detail: "За выбранный период", symbol: "number"),
            metric("Модели", value: formatted(Int64(Set(models.compactMap(\.model)).count)),
                   detail: "С известным названием", symbol: "cpu"),
        ]
        let metricPairs = stride(from: 0, to: metrics.count, by: 2).map { index -> NSStackView in
            let pair = NSStackView.horizontal(spacing: 10)
            pair.distribution = .fillEqually
            pair.alignment = .top
            for card in metrics[index..<(index + 2)] { pair.addArrangedSubview(card) }
            return pair
        }
        addBlock(AIUsageAdaptiveRow(panels: metricPairs, minimumWidth: 700))

        if appUsage.isEmpty {
            let card = CardView(title: "Приложения с ИИ", symbol: "square.grid.2x2")
            append(makeNote("Приложения с ИИ не найдены. Добавьте нужное вручную — Нора попробует прочитать его локальную статистику."),
                   to: card.content)
            addBlock(card)
            return
        }

        let cards = appUsage.map { appCard($0, range: range, since: since, now: now) }
        for start in stride(from: 0, to: cards.count, by: 2) {
            let panels = Array(cards[start..<min(start + 2, cards.count)])
            addBlock(AIUsageAdaptiveRow(panels: panels, minimumWidth: 700))
        }
        addBlock(appModelTable(models))

        let note = CardView()
        append(makeNote("Нора читает только локальные журналы приложений и не отправляет их в сеть. Остаток тарифа приложения обычно не сохраняют — задайте лимит вручную, и Нора вычтет расход за 30 дней."),
               to: note.content)
        addBlock(note)
    }

    private func appCard(_ usage: AIAppUsage, range: AIUsagePeriod, since: Date, now: Date) -> CardView {
        let card = CardView()
        let tint = appTint(usage.app)
        let header = NSStackView.horizontal(spacing: 10)
        header.alignment = .centerY
        header.addArrangedSubview(appIcon(usage.app, tint: tint))
        let titles = NSStackView.vertical(spacing: 1, alignment: .leading)
        titles.addArrangedSubview(makeFlowLabel(usage.app.name, font: Theme.text(15, .semibold), lines: 1))
        titles.addArrangedSubview(makeFlowLabel(usage.app.bundleID ?? "Приложение", font: Theme.text(10.5),
                                                color: Theme.textMuted, lines: 1))
        header.addArrangedSubview(titles)
        header.addArrangedSubview(NSView())
        let tokens = usage.tokens(since: since)
        header.addArrangedSubview(makeLabel(usage.sourceFound ? formatted(tokens) : "—",
                                            font: Theme.digits(20, .semibold),
                                            color: usage.sourceFound ? Theme.text : Theme.textMuted, align: .right))
        append(header, to: card.content)

        if usage.sourceFound {
            let records = usage.records(since: since)
            let model = usage.modelTotals(since: since).first?.model
            var parts = ["\(formatted(Int64(records))) записей", "за \(periodPhrase(range))"]
            if let model { parts.append(model) }
            append(makeNote(parts.joined(separator: " · ")), to: card.content)
            for limit in usage.limits { addRateLimit(limit, now: now, tint: tint, to: card) }
            addBudget(usage, to: card)
            if usage.incomplete { append(makeNote("Часть журналов не прочитана."), to: card.content) }
        } else {
            append(makeNote(usage.app.hasLocalData ? "В локальном журнале пока нет записей."
                                                   : "Сервис хранит расход в облаке — локальной статистики нет."),
                   to: card.content)
        }
        return card
    }

    private func periodPhrase(_ period: AIUsagePeriod) -> String {
        switch period {
        case .today: return "сегодня"
        case .week: return "7 дней"
        case .month: return "30 дней"
        }
    }

    private func addBudget(_ usage: AIAppUsage, to card: CardView) {
        let id = usage.app.id
        let spent = usage.totalTokens
        if let limit = appLimits[id], limit > 0 {
            let remaining = max(0, limit - spent)
            let ratio = Double(remaining) / Double(limit)
            append(makeFlowLabel("Лимит на месяц · осталось \(formatted(remaining)) из \(formatted(limit))",
                                 font: Theme.text(12, .medium), lines: 2), to: card.content)
            let bar = BarView(height: 6)
            bar.tint = ratio < 0.15 ? .systemRed : Theme.accent
            bar.ratio = ratio
            bar.setAccessibilityElement(false)
            append(bar, to: card.content)
            append(makeNote("Потрачено \(formatted(spent)) за 30 дней"), to: card.content)
        } else {
            append(makeNote("Лимит тарифа не задан"), to: card.content)
        }
        let button = makePillButton(appLimits[id] == nil ? "Задать лимит" : "Изменить лимит",
                                    symbol: "gauge", height: 28,
                                    target: self, action: #selector(editLimit(_:)))
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        card.content.addArrangedSubview(button)
    }

    @objc private func editLimit(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let usage = appUsage.first(where: { $0.app.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Лимит токенов"
        alert.informativeText = "Сколько токенов в месяц входит в тариф \(usage.app.name)? Нора вычтет расход за 30 дней и покажет остаток."
        let field = NSTextField(string: appLimits[id].map { String($0) } ?? "")
        field.placeholderString = "Например, 20000000"
        field.font = Theme.text(13)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 240).isActive = true
        alert.accessoryView = field
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Убрать")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard let value = parseTokens(field.stringValue), value > 0 else {
                Monitor.shared.toast("Введите число токенов, например 20000000")
                return
            }
            setLimit(value, for: id)
        case .alertSecondButtonReturn:
            setLimit(nil, for: id)
        default:
            return
        }
        render()
    }

    private func parseTokens(_ text: String) -> Int64? {
        let cleaned = text
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isNumber }) else { return nil }
        return Int64(cleaned)
    }

    private func setLimit(_ value: Int64?, for id: String) {
        if let value { appLimits[id] = value } else { appLimits.removeValue(forKey: id) }
        if !Monitor.isDemo { AIAppLimits.set(value, for: id) }
    }

    private func addRateLimit(_ limit: AIAppRateLimit, now: Date, tint: NSColor, to card: CardView) {
        if let resets = limit.resets, resets <= now {
            append(makeNote("\(limit.title) · ждём новый снимок"), to: card.content)
            return
        }
        let remaining = max(0, min(100, limit.remaining))
        append(makeFlowLabel("\(limit.title) · осталось \(Int(remaining.rounded(.down))) %",
                             font: Theme.text(12, .medium), lines: 2), to: card.content)
        let bar = BarView(height: 6)
        bar.tint = tint
        bar.ratio = remaining / 100
        bar.setAccessibilityElement(false)
        append(bar, to: card.content)
        if let resets = limit.resets { append(makeNote("Сброс: \(dateAndTime(resets))"), to: card.content) }
    }

    private func appModelTotals(since: Date) -> [AIAppModelTotal] {
        appUsage.flatMap { $0.modelTotals(since: since) }.sorted {
            if $0.tokens != $1.tokens { return $0.tokens > $1.tokens }
            if $0.app != $1.app { return $0.app < $1.app }
            return ($0.model ?? "") < ($1.model ?? "")
        }
    }

    private func appModelTable(_ models: [AIAppModelTotal]) -> CardView {
        let card = CardView(title: "Модели приложений", symbol: "cpu")
        guard !models.isEmpty else {
            append(makeNote("Модели появятся после первого обращения к ИИ."), to: card.content)
            return card
        }
        let rows = NSStackView.vertical(spacing: 7, alignment: .leading)
        func row(_ model: String, _ tokens: String, _ records: String, header: Bool = false) {
            let line = NSStackView.horizontal(spacing: 10)
            line.alignment = .firstBaseline
            let name = makeFlowLabel(model, font: Theme.text(12, header ? .medium : .regular),
                                     color: header ? Theme.textMuted : Theme.text, lines: 2)
            line.addArrangedSubview(name)
            name.setContentHuggingPriority(.defaultLow, for: .horizontal)
            for (value, width) in [(tokens, CGFloat(111)), (records, CGFloat(76))] {
                let label = makeLabel(value, font: Theme.digits(12),
                                      color: header ? Theme.textMuted : Theme.text, align: .right)
                line.addArrangedSubview(label)
                label.widthAnchor.constraint(equalToConstant: width).isActive = true
            }
            append(line, to: rows)
        }
        row("Модель и приложение", "Токены", "Записи", header: true)
        for model in models {
            append(Instrument.ruleView(), to: rows)
            row("\(model.model ?? "Без названия") · \(model.app)",
                formatted(model.tokens), formatted(Int64(model.records)))
        }
        append(rows, to: card.content)
        return card
    }

    private func appTint(_ app: AIApp) -> NSColor {
        switch app.kind {
        case .zCode:
            return Theme.isLight ? NSColor(srgbRed: 0.13, green: 0.38, blue: 0.52, alpha: 1) : .systemTeal
        case .openCode:
            return Theme.isLight ? NSColor(srgbRed: 0.20, green: 0.44, blue: 0.25, alpha: 1) : .systemGreen
        case .multiTool:
            return Theme.isLight ? NSColor(srgbRed: 0.44, green: 0.25, blue: 0.60, alpha: 1) : .systemPurple
        case .codex:
            return Theme.isLight ? NSColor(srgbRed: 0.14, green: 0.30, blue: 0.69, alpha: 1) : .systemBlue
        case .cursor:
            return Theme.isLight ? NSColor(srgbRed: 0.35, green: 0.35, blue: 0.40, alpha: 1) : .systemGray
        case .kilo:
            return .systemOrange
        case .cloud:
            return Theme.textMuted
        }
    }

    private func appIcon(_ app: AIApp, tint: NSColor) -> NSView {
        if let path = app.path, FileManager.default.fileExists(atPath: path) {
            let image = NSImageView()
            image.image = NSWorkspace.shared.icon(forFile: path)
            image.imageScaling = .scaleProportionallyUpOrDown
            image.translatesAutoresizingMaskIntoConstraints = false
            image.widthAnchor.constraint(equalToConstant: 30).isActive = true
            image.heightAnchor.constraint(equalToConstant: 30).isActive = true
            return image
        }
        let symbol = makeSymbol(app.kind == .cloud ? "cloud" : "terminal", size: 17, color: tint)
        symbol.widthAnchor.constraint(equalToConstant: 30).isActive = true
        symbol.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return symbol
    }

    private func append(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func addBlock(_ view: NSView) { append(view, to: content) }

    private func addWindow(_ name: String, limit: AIUsageWindow?, now: Date, tint: NSColor, to card: CardView) {
        guard let limit else {
            append(makeNote("\(name) · нет данных"), to: card.content)
            return
        }
        if let reset = limit.resets, reset <= now {
            append(makeNote("\(name) · ждём новый снимок"), to: card.content)
            return
        }
        let remaining = 100 - limit.used
        let text = "\(name) · осталось \(Int(remaining.rounded(.down))) %"
        append(makeFlowLabel(text, font: Theme.text(12, .medium), lines: 2), to: card.content)
        let bar = BarView(height: 6)
        bar.tint = tint
        bar.ratio = remaining / 100
        bar.setAccessibilityElement(false)
        append(bar, to: card.content)
        if let reset = limit.resets { append(makeNote("Сброс: \(dateAndTime(reset))"), to: card.content) }
    }

    @objc private func claudeSetup() {
        guard let window, let executable = Bundle.main.executablePath else { return }
        let escaped = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let command = escaped + " --claude-usage-statusline"
        let alert = NSAlert()
        alert.messageText = "Лимиты Claude Code"
        alert.informativeText = "Добавьте команду в statusLine. Если строка уже настроена, передайте в команду те же данные из своего скрипта. Claude отправит лимиты после ответа."
        alert.addButton(withTitle: "Скопировать команду")
        alert.addButton(withTitle: "Документация")
        alert.addButton(withTitle: "Закрыть")
        alert.beginSheetModal(for: window) { result in
            if result == .alertFirstButtonReturn {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            } else if result == .alertSecondButtonReturn, let url = URL(string: "https://code.claude.com/docs/en/statusline") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func formatted(_ value: Int64) -> String { NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal) }
    private func time(_ date: Date) -> String { DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .short) }
    private func dateAndTime(_ date: Date) -> String { DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short) }
    private static func sampleApps(at now: Date) -> [AIAppUsage] {
        let calendar = Calendar.current
        let definitions: [(id: String, name: String, kind: AIAppKind, model: String)] = [
            ("dev.zcode.app", "ZCode", .zCode, "GLM-5.3-Flash"),
            ("ai.opencode.desktop", "OpenCode", .openCode, "deepseek-v4.1-flash"),
            ("ai.gigatool.desktop", "MultiTool", .multiTool, "deepseek-v4.1-flash"),
            ("com.todesktop.230313mzl4w4u92", "Cursor", .cursor, "grok-4.7"),
            ("com.openai.codex", "ChatGPT", .codex, "gpt-5"),
            ("com.anthropic.claudefordesktop", "Claude", .cloud, ""),
        ]
        return definitions.enumerated().map { index, definition in
            let app = AIApp(id: definition.id, name: definition.name, bundleID: definition.id,
                            path: nil, kind: definition.kind)
            var usage = AIAppUsage(app: app)
            guard definition.kind != .cloud else { return usage }
            usage.sourceFound = true
            let factor = max(1, 4 - index)
            for hour in 0...calendar.component(.hour, from: now) {
                guard let date = calendar.date(byAdding: .hour, value: -hour, to: now) else { continue }
                let tokens = 9_200 * factor * (1 + (hour * (index + 3)) % 8)
                usage.entries.append(AIAppEntry(date: date, model: definition.model, tokens: Int64(tokens)))
            }
            for day in 1..<30 {
                guard let date = calendar.date(byAdding: .day, value: -day, to: now) else { continue }
                let tokens = 80_000 * factor * (1 + (day * (index + 2)) % 9)
                usage.entries.append(AIAppEntry(date: date, model: definition.model, tokens: Int64(tokens)))
            }
            if definition.kind == .codex {
                usage.limits = [
                    AIAppRateLimit(title: "5 часов", remaining: 64, resets: now.addingTimeInterval(8_000)),
                    AIAppRateLimit(title: "Неделя", remaining: 88, resets: now.addingTimeInterval(200_000)),
                ]
            }
            return usage
        }
    }
}

private final class AIUsageAdaptiveRow: NSStackView {
    private let minimumWidth: CGFloat
    private var fullWidths: [NSLayoutConstraint] = []
    private var wide = true

    init(panels: [NSView], minimumWidth: CGFloat) {
        self.minimumWidth = minimumWidth
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        orientation = .horizontal
        alignment = .top
        distribution = .fillEqually
        spacing = 10
        for panel in panels {
            addArrangedSubview(panel)
            fullWidths.append(panel.widthAnchor.constraint(equalTo: widthAnchor))
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        let shouldBeWide = bounds.width >= minimumWidth
        if wide != shouldBeWide {
            wide = shouldBeWide
            if wide {
                NSLayoutConstraint.deactivate(fullWidths)
                orientation = .horizontal
                alignment = .top
                distribution = .fillEqually
            } else {
                distribution = .fill
                orientation = .vertical
                alignment = .leading
                NSLayoutConstraint.activate(fullWidths)
            }
        }
        super.layout()
    }
}

private final class AIUsageChart: NSView {
    private let values: [(Date, [AIUsageProvider: Int64])]
    private let providers: [AIUsageProvider]
    private let period: AIUsagePeriod
    private let activeThrough: Date

    static func color(_ provider: AIUsageProvider) -> NSColor {
        switch provider {
        case .codex: return Theme.isLight ? NSColor(srgbRed: 0.14, green: 0.30, blue: 0.69, alpha: 1) : .systemBlue
        case .claude: return Theme.isLight ? NSColor(srgbRed: 0.63, green: 0.26, blue: 0.12, alpha: 1) : .systemOrange
        case .openCode: return Theme.isLight ? NSColor(srgbRed: 0.20, green: 0.44, blue: 0.25, alpha: 1) : .systemGreen
        case .nora: return Theme.isLight ? NSColor(srgbRed: 0.48, green: 0.28, blue: 0.62, alpha: 1) : .systemPurple
        }
    }

    init(values: [(Date, [AIUsageProvider: Int64])], providers: [AIUsageProvider], period: AIUsagePeriod, activeThrough: Date) {
        self.values = values
        self.providers = providers
        self.period = period
        self.activeThrough = activeThrough
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 190).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("График использования токенов")
        let summary = values.compactMap { date, counts -> String? in
            guard !counts.isEmpty else { return nil }
            let time = DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short)
            let points = providers.compactMap { provider in counts[provider].map { "\(provider.rawValue): \($0)" } }
            return time + ". " + points.joined(separator: ", ")
        }
        setAccessibilityHelp(summary.isEmpty ? "Записей за период нет" : summary.joined(separator: ". "))
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard !values.isEmpty, bounds.width > 100 else { return }
        let text: [NSAttributedString.Key: Any] = [.font: Theme.digits(10), .foregroundColor: Theme.textMuted]
        let maximum = Double(max(1, values.flatMap { $0.1.values }.max() ?? 0))
        let roughStep = maximum / 4
        let magnitude = pow(10, floor(log10(roughStep)))
        let step = max(1, ceil(roughStep / magnitude) * magnitude)
        let ceiling = step * 4
        let axisWidth = (Self.axisValue(ceiling) as NSString).size(withAttributes: text).width + 9
        let plot = CGRect(x: axisWidth, y: 25, width: bounds.width - axisWidth - 8, height: bounds.height - 37)
        guard plot.width > 0 else { return }

        func point(_ index: Int, _ count: Double) -> CGPoint {
            let ratio = CGFloat(index) / CGFloat(max(1, values.count - 1))
            return CGPoint(x: plot.minX + ratio * plot.width, y: plot.minY + CGFloat(count / ceiling) * plot.height)
        }

        let grid = NSBezierPath()
        for level in 0...4 {
            let position = point(0, Double(level) * step)
            grid.move(to: position)
            grid.line(to: CGPoint(x: plot.maxX, y: position.y))
            (Self.axisValue(Double(level) * step) as NSString).draw(at: CGPoint(x: 0, y: position.y - 6), withAttributes: text)
        }
        grid.lineWidth = 1
        Theme.veil(0.16).setStroke()
        grid.stroke()

        let date = DateFormatter()
        date.setLocalizedDateFormatFromTemplate(period == .today ? "HH" : "ddMMM")
        let columns = min(values.count, plot.width >= 460 ? 7 : 4)
        let ticks = Set((0..<columns).map { Int((Double($0) * Double(values.count - 1) / Double(max(1, columns - 1))).rounded()) })
        for index in ticks.sorted() {
            let label = date.string(from: values[index].0) as NSString
            let width = label.size(withAttributes: text).width
            let x = min(bounds.maxX - width, max(0, point(index, 0).x - width / 2))
            label.draw(at: CGPoint(x: x, y: 3), withAttributes: text)
        }

        for provider in providers {
            let line = NSBezierPath()
            line.lineWidth = 2.4
            line.lineJoinStyle = .round
            line.lineCapStyle = .round
            switch provider {
            case .codex: break
            case .claude: line.setLineDash([6, 4], count: 2, phase: 0)
            case .openCode: line.setLineDash([1, 4], count: 2, phase: 0)
            case .nora: line.setLineDash([3, 3], count: 2, phase: 0)
            }
            let color = Self.color(provider)
            for (index, entry) in values.enumerated() where entry.0 <= activeThrough {
                let count = entry.1[provider] ?? 0
                let position = point(index, Double(count))
                if line.isEmpty { line.move(to: position) }
                else { line.line(to: position) }
                if count > 0 {
                    color.setFill()
                    NSBezierPath(ovalIn: CGRect(x: position.x - 2.1, y: position.y - 2.1, width: 4.2, height: 4.2)).fill()
                }
            }
            color.setStroke()
            line.stroke()
        }
    }

    private static func axisValue(_ count: Double) -> String {
        let (value, suffix): (Double, String)
        if count >= 1_000_000 { (value, suffix) = (count / 1_000_000, " млн") }
        else if count >= 1_000 { (value, suffix) = (count / 1_000, " тыс.") }
        else { (value, suffix) = (count, "") }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        return (formatter.string(from: NSNumber(value: value)) ?? "0") + suffix
    }
}
