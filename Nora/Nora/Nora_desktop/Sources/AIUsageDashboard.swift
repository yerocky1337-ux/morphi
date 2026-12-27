import Combine
import Charts
import SwiftUI

private typealias UsageState<Value> = SwiftUI.State<Value>

/// The reader prepares all three periods off the UI thread. Resizing or hovering never rereads history.
struct AIUsagePresentation {
    var periods: [AIUsagePeriod: AIUsageDashboardData] = [:]
    var refreshedAt: Date?
    var pricingUnavailable = false
    var isRefreshing = false
    var width: CGFloat?
    var glassEnabled = true
}

@available(macOS 14, *)
@MainActor
final class AIUsageDashboardState: ObservableObject {
    @Published var presentation = AIUsagePresentation()
}

@available(macOS 14, *)
struct AIUsageObservedDashboard: View {
    @ObservedObject var state: AIUsageDashboardState
    let dashboard: (AIUsagePresentation) -> AIUsageDashboard

    var body: some View { dashboard(state.presentation) }
}

@available(macOS 13, *)
struct AIUsageDashboard: View {
    @Environment(\.colorScheme) private var scheme
    @UsageState private var period = AIUsagePeriod.today
    @UsageState private var showBudget = false

    let presentation: AIUsagePresentation
    private var refreshedAt: Date? { presentation.refreshedAt }
    private var isRefreshing: Bool { presentation.isRefreshing }
    var isDemo = false
    let refresh: () -> Void
    var openApps: (() -> Void)? = nil
    let editPricing: () -> Void
    let saveBudget: (Double?) throws -> Void
    let connectLimits: (AIUsageProvider) -> Void

    private var now: Date { refreshedAt ?? Date() }

    var body: some View {
        let data = presentation.periods[period]
        PageScaffold(title: "Мониторинг ИИ", subtitle: "Токены, лимиты и оценка расходов по тарифам API") {
            Button(action: refresh) {
                Label("Обновить", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(isRefreshing)
            .help("Обновить из локальной истории")
        } tools: {
            toolbar
        } content: {
            if let data {
                metrics(data)
                AIUsageTrendChart(buckets: data.buckets, providers: data.providers, period: period)
                VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
                    AIUsageSectionTitle(title: "Сервисы")
                    Grid(alignment: .topLeading, horizontalSpacing: NoraUI.Space.control,
                         verticalSpacing: NoraUI.Space.control) {
                        ForEach(Array(stride(from: 0, to: data.providers.count, by: 2)), id: \.self) { start in
                            GridRow(alignment: .top) {
                                ForEach(data.providers.dropFirst(start).prefix(2), id: \.provider) { summary in
                                    service(summary)
                                }
                            }
                        }
                    }
                }
                AIUsageModelsTable(models: data.models)
            } else if isRefreshing {
                LoadingState(title: "Читаю локальную историю")
            } else {
                EmptyState(title: "Загрузите историю", message: "Нора прочитает доступные локальные журналы.",
                           symbol: "chart.bar.xaxis", actionTitle: "Загрузить", action: refresh)
            }
        }
        .frame(width: presentation.width)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.noraGlassEnabled, presentation.glassEnabled)
        .sheet(isPresented: $showBudget) {
            AIUsageBudgetEditor(currentBudget: data?.budget, save: saveBudget)
        }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
            GlassToolbar {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: NoraUI.Space.medium) {
                        periodControl
                        Spacer(minLength: NoraUI.Space.small)
                        settingsControls
                    }
                    VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                        periodControl
                        settingsControls
                    }
                }
            }
            HStack(spacing: NoraUI.Space.small) {
                if let openApps {
                    Button("Приложения с ИИ", action: openApps)
                        .help("Открыть установленные приложения и их лимиты")
                }
                if isRefreshing {
                    ProgressView().controlSize(.small).accessibilityLabel("Обновление")
                    Text("Обновляю данные…")
                } else if let refreshedAt {
                    Label("Обновлено \(AIUsageFormatting.dateAndTime(refreshedAt))", systemImage: "clock")
                }
                if isDemo { Text("Демонстрационный режим") }
            }
            .font(NoraUI.caption)
            .foregroundStyle(NoraUI.secondaryInk)
            if presentation.pricingUnavailable {
                Label("Не удалось прочитать конфиг цен. Проверьте его и обновите данные.",
                      systemImage: "exclamationmark.triangle")
                    .font(NoraUI.caption)
                    .foregroundStyle(NoraUI.warning(scheme))
            }
        }
    }

    private var periodControl: some View {
        SegmentedControl(options: AIUsagePeriod.allCases, selection: $period, title: "Период использования") {
            $0.title
        }
        .fixedSize()
    }

    private var settingsControls: some View {
        HStack(spacing: NoraUI.Space.small) {
            ChipButton(title: "Цены", symbol: "list.bullet.rectangle", help: "Открыть конфиг цен за миллион токенов",
                       action: editPricing)
            ChipButton(title: "Бюджет", symbol: "creditcard", help: "Задать месячный бюджет в долларах") {
                showBudget = true
            }
        }
        .fixedSize()
        .disabled(isDemo)
    }

    private func metrics(_ data: AIUsageDashboardData) -> some View {
        let current = data.current
        let previous = data.previous
        let tokenSplit = "Вход \(AIUsageFormatting.count(current.input, partial: current.splitIncomplete)) · Выход \(AIUsageFormatting.count(current.output, partial: current.splitIncomplete))"
        let budgetRatio = data.forecast.flatMap { forecast in
            data.budget.flatMap { $0 > 0 ? forecast / $0 : nil }
        }
        let budgetText = data.budget.map { "Бюджет \(AIUsageFormatting.money($0))" } ?? "Задайте бюджет"
        let budgetDetail = budgetRatio.map { "\(budgetText) · \(AIUsageFormatting.percent($0))" } ?? budgetText
        let budgetColor = budgetRatio.flatMap { ratio -> Color? in
            if ratio >= 1 { return NoraUI.danger(scheme) }
            if ratio >= 0.8 { return NoraUI.warning(scheme) }
            return nil
        }
        let tiles = Group {
            MetricTile(title: "Стоимость", value: AIUsageFormatting.money(current.cost, partial: current.costIncomplete),
                       symbol: "dollarsign.circle",
                       detail: AIUsageFormatting.delta(current.cost, previous.cost,
                                                       incomplete: current.costIncomplete || previous.costIncomplete))
            MetricTile(title: "Токены", value: AIUsageFormatting.count(current.tokens, partial: current.tokensIncomplete),
                       symbol: "number",
                       detail: tokenSplit + "\n" + AIUsageFormatting.delta(current.tokens, previous.tokens,
                                                        incomplete: current.tokensIncomplete || previous.tokensIncomplete))
            MetricTile(title: "Запросы", value: AIUsageFormatting.count(current.requests, partial: current.requestsIncomplete),
                       symbol: "arrow.up.arrow.down",
                       detail: AIUsageFormatting.delta(current.requests, previous.requests,
                                                       incomplete: current.requestsIncomplete || previous.requestsIncomplete))
            MetricTile(title: "Прогноз на месяц",
                       value: AIUsageFormatting.money(data.forecast, partial: data.forecastIncomplete),
                       symbol: "calendar.badge.clock",
                       detail: budgetDetail + "\n" + AIUsageFormatting.delta(data.forecast, data.previousForecast,
                                        incomplete: data.forecastIncomplete || data.previousForecastIncomplete),
                       valueColor: budgetColor)
        }
        let column = GridItem(.flexible(), spacing: NoraUI.Space.control)
        return ViewThatFits(in: .horizontal) {
            LazyVGrid(columns: Array(repeating: column, count: 4), spacing: NoraUI.Space.control) { tiles }
                .frame(minWidth: NoraUI.Space.page * 21)
            LazyVGrid(columns: Array(repeating: column, count: 2), spacing: NoraUI.Space.control) { tiles }
        }
    }

    private func service(_ summary: AIUsageProviderSummary) -> some View {
        let cost = summary.totals.cost
        let costIncomplete = summary.totals.costIncomplete
        let limits = summary.limits
        let session = activeLimit(limits?.session, recorded: limits?.date, lifetimeHours: 5)
        let week = activeLimit(limits?.week, recorded: limits?.date, lifetimeHours: 24 * 7)
        return SolidCard {
            VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
                AIUsageSectionTitle(title: summary.provider.rawValue)
                Text(AIUsageFormatting.money(cost, partial: costIncomplete))
                    .font(NoraUI.metric)
                Text(summary.latest?.model ?? "Модель неизвестна")
                    .font(NoraUI.caption)
                    .foregroundStyle(NoraUI.secondaryInk)
                    .textSelection(.enabled)
                if !summary.hasHistory || summary.incomplete || costIncomplete {
                    let partial = summary.hasHistory && (summary.incomplete || costIncomplete)
                    Label(partial ? "Неполные данные" : "Нет данных",
                          systemImage: partial ? "exclamationmark.circle" : "tray")
                        .font(NoraUI.caption)
                        .foregroundStyle(partial ? NoraUI.warning(scheme) : NoraUI.secondaryInk)
                }
                Divider()
                switch summary.provider {
                case .codex, .claude:
                    limitRow("5 часов", limit: session)
                    limitRow("Неделя", limit: week)
                    if session == nil || week == nil {
                        if summary.provider == .claude {
                            Button {
                                connectLimits(summary.provider)
                            } label: {
                                Label("Подключить лимиты", systemImage: "link")
                            }
                            .buttonStyle(.bordered)
                            .disabled(isDemo)
                            .help("Подключить запись снимков лимитов Claude Code")
                        } else {
                            Text("Лимиты появятся автоматически, когда Codex запишет их в историю.")
                                .font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                        }
                    }
                case .openCode, .nora:
                    Text("Лимиты зависят от выбранного провайдера.")
                        .font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                }
            }
        }
    }

    private func activeLimit(_ limit: AIUsageWindow?, recorded: Date?, lifetimeHours: Double) -> AIUsageWindow? {
        guard let limit else { return nil }
        let checkedAt = isDemo ? now : Date()
        if let resets = limit.resets { return resets > checkedAt ? limit : nil }
        guard let recorded, (0..<(lifetimeHours * 3600)).contains(checkedAt.timeIntervalSince(recorded)) else { return nil }
        return limit
    }

    private func limitRow(_ title: String, limit: AIUsageWindow?) -> some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.half) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(NoraUI.caption)
                Spacer(minLength: NoraUI.Space.small)
                if let limit {
                    Text("Осталось \(AIUsageFormatting.percent(1 - limit.used / 100))")
                        .font(NoraUI.caption.monospacedDigit())
                } else {
                    Text("Нет данных").font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                }
            }
            if let limit {
                ProgressView(value: limit.used, total: 100)
                    .tint(limit.used >= 100 ? NoraUI.danger(scheme)
                          : limit.used >= 80 ? NoraUI.warning(scheme) : NoraUI.secondaryInk)
                    .accessibilityLabel(title)
                    .accessibilityValue("Осталось \(AIUsageFormatting.percent(1 - limit.used / 100))")
                if let resets = limit.resets {
                    Text("Сброс \(AIUsageFormatting.dateAndTime(resets))")
                        .font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                }
            }
        }
    }
}

private struct AIUsageSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(NoraUI.headline)
            .accessibilityAddTraits(.isHeader)
    }
}

@available(macOS 13, *)
private struct AIUsageBudgetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @UsageState private var daily = UserDefaults.standard.string(forKey: UsageBudget.dayMoney) ?? ""
    @UsageState private var dayTokens = UserDefaults.standard.string(forKey: UsageBudget.dayTokens) ?? ""
    @UsageState private var monthTokens = UserDefaults.standard.string(forKey: UsageBudget.monthTokens) ?? ""
    @UsageState private var amount: String
    @UsageState private var error: String?
    let save: (Double?) throws -> Void

    init(currentBudget: Double?, save: @escaping (Double?) throws -> Void) {
        _amount = UsageState(initialValue: currentBudget.map { String($0).replacingOccurrences(of: ".", with: ",") } ?? "")
        self.save = save
    }

    var body: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
                AIUsageSectionTitle(title: "Лимиты расходов на ИИ")
                Text("При обновлении статистики Нора предупредит о 80% и 100% лимита.")
                    .font(NoraUI.caption)
                SettingsRow(title: "Доллары США за день", subtitle: "С начала текущего дня", symbol: "sun.max") {
                    TextField("Дневной бюджет", text: $daily).textFieldStyle(.roundedBorder)
                }
                SettingsRow(title: "Токены за день", subtitle: "По всем источникам", symbol: "number") {
                    TextField("Токены за день", text: $dayTokens).textFieldStyle(.roundedBorder)
                }
                SettingsRow(title: "Токены за месяц", subtitle: "С первого числа", symbol: "calendar") {
                    TextField("Токены за месяц", text: $monthTokens).textFieldStyle(.roundedBorder)
                }
                SettingsRow(title: "Доллары США за месяц", subtitle: "Оставьте поле пустым, чтобы убрать лимит.",
                            symbol: "creditcard") {
                    TextField("Сумма в долларах", text: $amount, prompt: Text("Например, 50"))
                        .textFieldStyle(.roundedBorder)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(NoraUI.caption)
                        .foregroundStyle(NoraUI.danger(scheme))
                }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Сохранить", action: submit).keyboardShortcut(.defaultAction)
                }
            }
            .padding(NoraUI.Space.control)
        }
        .padding(NoraUI.Space.control)
        .frame(minWidth: NoraUI.Space.page * 15)
    }

    private func submit() {
        let value = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        let budget = Double(value.replacingOccurrences(of: ",", with: "."))
        guard value.isEmpty || budget.map({ $0.isFinite && $0 > 0 }) == true else {
            error = "Введите сумму больше нуля."
            return
        }
        do {
            let limits = [(UsageBudget.dayMoney, daily), (UsageBudget.dayTokens, dayTokens),
                          (UsageBudget.monthTokens, monthTokens)].map {
                ($0.0, $0.1.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
            }
            for (key, text) in limits where !text.isEmpty {
                guard let number = Double(text), number.isFinite, number > 0,
                      key == UsageBudget.dayMoney || Int64(text) != nil else {
                    error = "Введите положительную сумму и целое число токенов."
                    return
                }
            }
            try save(budget)
            for (key, text) in limits { UserDefaults.standard.set(text.isEmpty ? nil : text, forKey: key) }
            dismiss()
        } catch {
            self.error = "Не удалось сохранить бюджет. Проверьте конфиг цен."
        }
    }
}

private enum AIUsageFormatting {
    private static let locale = Locale(identifier: "ru_RU")

    static func count(_ value: Int64?, partial: Bool = false) -> String {
        guard let value else { return "—" }
        return (partial ? "от " : "") + value.formatted(.number.locale(locale))
    }

    static func money(_ value: Double?, partial: Bool = false) -> String {
        guard let value else { return "—" }
        let digits = value > 0 && value < 0.01 ? 4 : 2
        return (partial ? "от " : "") + value.formatted(.currency(code: "USD")
            .precision(.fractionLength(digits)).locale(locale))
    }

    static func percent(_ rate: Double) -> String {
        rate.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    static func dateAndTime(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(locale))
    }

    static func axis(_ date: Date, period: AIUsagePeriod) -> String {
        let format: Date.FormatStyle = period == .today ? .dateTime.hour().minute() : .dateTime.day().month(.twoDigits)
        return date.formatted(format.locale(locale))
    }

    static func delta(_ current: Int64?, _ previous: Int64?, incomplete: Bool) -> String {
        delta(current.map(Double.init), previous.map(Double.init), incomplete: incomplete)
    }

    static func delta(_ current: Double?, _ previous: Double?, incomplete: Bool) -> String {
        guard !incomplete, let current, let previous else { return "Сравнение недоступно" }
        guard previous != 0 else {
            return current == 0 ? "Без изменений" : "В прошлом периоде — 0"
        }
        let change = (current - previous) / previous
        if abs(change) < 0.005 { return "Без изменений" }
        return "\(change > 0 ? "+" : "")\(percent(change)) к прошлому периоду"
    }
}

private enum AIUsageTrendMetric: String, CaseIterable {
    case tokens = "Токены"
    case cost = "Доллары"
    case requests = "Запросы"

    func value(_ totals: AIUsageTotals) -> Double? {
        switch self {
        case .tokens: return totals.tokens.map(Double.init)
        case .cost: return totals.cost
        case .requests: return totals.requests.map(Double.init)
        }
    }

    func incomplete(_ totals: AIUsageTotals) -> Bool {
        switch self {
        case .tokens: return totals.tokensIncomplete
        case .cost: return totals.costIncomplete
        case .requests: return totals.requestsIncomplete
        }
    }

    func label(_ totals: AIUsageTotals) -> String {
        switch self {
        case .tokens: return AIUsageFormatting.count(totals.tokens, partial: totals.tokensIncomplete)
        case .cost: return AIUsageFormatting.money(totals.cost, partial: totals.costIncomplete)
        case .requests: return AIUsageFormatting.count(totals.requests, partial: totals.requestsIncomplete)
        }
    }

    var zero: String { self == .cost ? AIUsageFormatting.money(0) : "0" }
}

private extension AIUsageProvider {
    func color(_ scheme: ColorScheme) -> Color {
        let tone: DesignSystem.Tone
        switch self {
        case .codex: tone = .init(0x20598D, 0x91C9FF)
        case .claude: tone = .init(0x87470E, 0xF9BB84)
        case .openCode: tone = .init(0x584293, 0xC2AFFC)
        case .nora: tone = .init(0x29654F, 0x89DCC0)
        }
        return Color(nsColor: tone.resolve(scheme == .light))
    }

    var stroke: StrokeStyle {
        let pattern: [CGFloat]
        switch self {
        case .codex: pattern = []
        case .claude: pattern = [8, 4]
        case .openCode: pattern = [2, 4]
        case .nora: pattern = [10, 4, 2, 4]
        }
        return StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: pattern)
    }
}

@available(macOS 13, *)
private struct AIUsageTrendChart: View {
    private struct Point: Identifiable {
        let date: Date
        let provider: AIUsageProvider
        let value: Double
        let segment: Int

        var id: String { "\(provider.rawValue)\(date.timeIntervalSinceReferenceDate)" }
        var series: String { "\(provider.rawValue)\(segment)" }
    }

    private struct Swatch: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }

    @UsageState private var metric = AIUsageTrendMetric.tokens
    @UsageState private var hidden: Set<AIUsageProvider> = []
    @UsageState private var selectedDate: Date?
    @UsageState private var hoveredDate: Date?
    @Environment(\.colorScheme) private var scheme

    let buckets: [AIUsageBucket]
    let providers: [AIUsageProviderSummary]
    let period: AIUsagePeriod

    private var visibleProviders: [AIUsageProviderSummary] {
        providers.filter { !hidden.contains($0.provider) && metric.value($0.totals) != nil }
    }

    private var selectedBucket: AIUsageBucket? {
        guard let date = hoveredDate ?? selectedDate else { return nil }
        return buckets.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    AIUsageSectionTitle(title: "Использование")
                    Spacer(minLength: NoraUI.Space.medium)
                    metricControl
                }
                VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                    AIUsageSectionTitle(title: "Использование")
                    metricControl
                }
            }
            SolidCard {
                VStack(alignment: .leading, spacing: NoraUI.Space.control) {
                    legend
                    let points = points()
                    if points.isEmpty {
                        Label("Для выбранных рядов нет значений", systemImage: "chart.xyaxis.line")
                            .font(NoraUI.body)
                            .foregroundStyle(NoraUI.secondaryInk)
                            .frame(maxWidth: .infinity, minHeight: NoraUI.Space.page * 4)
                    } else {
                        interactiveChart(points)
                    }
                }
            }
        }
        .onChange(of: period) { _ in
            selectedDate = nil
            hoveredDate = nil
        }
        .onChange(of: metric) { _ in
            selectedDate = nil
            hoveredDate = nil
        }
    }

    private var metricControl: some View {
        GlassToolbar {
            SegmentedControl(options: AIUsageTrendMetric.allCases, selection: $metric, title: "Показатель графика") {
                $0.rawValue
            }
            .fixedSize()
        }
    }

    private var legend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: NoraUI.Space.page * 4), spacing: NoraUI.Space.medium)],
                  alignment: .leading, spacing: NoraUI.Space.small) {
            ForEach(providers, id: \.provider) { summary in
                let provider = summary.provider
                let selected = !hidden.contains(provider)
                let available = metric.value(summary.totals) != nil
                Button {
                    if selected { hidden.insert(provider) } else { hidden.remove(provider) }
                } label: {
                    HStack(spacing: NoraUI.Space.small) {
                        Swatch()
                            .stroke(provider.color(scheme), style: provider.stroke)
                            .frame(width: NoraUI.Space.section, height: NoraUI.Space.small)
                            .accessibilityHidden(true)
                        Text(provider.rawValue)
                            .strikethrough(!selected)
                    }
                    .font(NoraUI.caption)
                    .padding(NoraUI.Space.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(NoraControlStyle())
                .disabled(!available)
                .accessibilityAddTraits(selected && available ? .isSelected : [])
                .help(available ? (selected ? "Скрыть линию" : "Показать линию") : "Нет данных для этой метрики")
            }
        }
    }

    private func points() -> [Point] {
        visibleProviders.flatMap { summary in
            var segment = 0
            return buckets.compactMap { bucket -> Point? in
                let value: Double?
                if let totals = bucket.providers[summary.provider] {
                    value = metric.value(totals)
                } else {
                    value = metric.incomplete(summary.totals) ? nil : 0
                }
                guard let value else {
                    segment += 1
                    return nil
                }
                return Point(date: bucket.date, provider: summary.provider, value: value, segment: segment)
            }
        }
    }

    @ViewBuilder private func interactiveChart(_ points: [Point]) -> some View {
        if #available(macOS 14, *) {
            chart(points)
                .chartXSelection(value: $selectedDate)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let frame = proxy.plotFrame {
                            hoverArea(plot: geometry[frame], proxy: proxy)
                        }
                    }
                }
        } else {
            chart(points)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        hoverArea(plot: geometry[proxy.plotAreaFrame], proxy: proxy)
                    }
                }
        }
    }

    private func hoverArea(plot: CGRect, proxy: ChartProxy) -> some View {
        Rectangle().fill(.clear).contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let pointer):
                    hoveredDate = plot.contains(pointer) ? proxy.value(atX: pointer.x - plot.minX) : nil
                case .ended:
                    hoveredDate = nil
                }
            }
            .accessibilityHidden(true)
    }

    private func chart(_ points: [Point]) -> some View {
        let providers = AIUsageProvider.allCases
        let isolated = Set(Dictionary(grouping: points, by: \.series)
            .filter { $0.value.count == 1 }.keys)
        return Chart {
            ForEach(points) { point in
                LineMark(x: .value("Дата", point.date), y: .value(metric.rawValue, point.value),
                         series: .value("Ряд", point.series))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(by: .value("Сервис", point.provider.rawValue))
                    .lineStyle(by: .value("Сервис", point.provider.rawValue))
                if isolated.contains(point.series) {
                    PointMark(x: .value("Дата", point.date), y: .value(metric.rawValue, point.value))
                        .foregroundStyle(by: .value("Сервис", point.provider.rawValue))
                }
            }
            if let selectedBucket {
                selectionRule(selectedBucket)
            }
        }
        .chartForegroundStyleScale(domain: providers.map(\.rawValue), range: providers.map { $0.color(scheme) })
        .chartLineStyleScale(domain: providers.map(\.rawValue), range: providers.map(\.stroke))
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: period == .today ? .hour : .day,
                                      count: period == .today ? 4 : period == .week ? 1 : 5)) { value in
                AxisGridLine()
                AxisTick()
                if let date = value.as(Date.self) {
                    AxisValueLabel(anchor: .top) { Text(AIUsageFormatting.axis(date, period: period)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) {
                AxisGridLine()
                AxisTick()
                AxisValueLabel(anchor: .leading)
            }
        }
        .frame(height: NoraUI.Space.page * 8)
        .accessibilityLabel("Использование по времени, \(metric.rawValue.lowercased())")
    }

    @ChartContentBuilder private func selectionRule(_ bucket: AIUsageBucket) -> some ChartContent {
        let mark = RuleMark(x: .value("Выбранная дата", bucket.date))
            .foregroundStyle(NoraUI.secondaryInk.opacity(0.5))
        if #available(macOS 14, *) {
            mark.annotation(position: .top, spacing: NoraUI.Space.small,
                            overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                tooltip(bucket)
            }
        } else {
            mark.annotation(position: .top, spacing: NoraUI.Space.small) {
                tooltip(bucket)
            }
        }
    }

    private func tooltip(_ bucket: AIUsageBucket) -> some View {
        SolidCard {
            VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                Text(AIUsageFormatting.axis(bucket.date, period: period)).font(NoraUI.headline)
                ForEach(visibleProviders, id: \.provider) { summary in
                    let value = bucket.providers[summary.provider].map { metric.label($0) }
                        ?? (metric.incomplete(summary.totals) ? "—" : metric.zero)
                    HStack(spacing: NoraUI.Space.medium) {
                        Text(summary.provider.rawValue)
                        Spacer(minLength: 0)
                        Text(value).monospacedDigit()
                    }
                    .font(NoraUI.caption)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .fixedSize()
        .allowsHitTesting(false)
    }
}

private struct UsageNumberComparator<Value: Comparable & Sendable>: SortComparator {
    var order: SortOrder = .forward

    func compare(_ lhs: Value, _ rhs: Value) -> ComparisonResult {
        guard lhs != rhs else { return .orderedSame }
        return (lhs < rhs) == (order == .forward) ? .orderedAscending : .orderedDescending
    }
}

@available(macOS 13, *)
private struct AIUsageModelsTable: View {
    private struct Row: Identifiable, Sendable {
        struct ID: Hashable, Sendable {
            let provider: AIUsageProvider
            let model: String?
        }

        let item: AIUsageModelTotal

        var id: ID { ID(provider: item.provider, model: item.model) }
        var name: String { item.model ?? "Модель неизвестна" }
        var tokens: Int64 { item.totals.tokens ?? -1 }
        var requests: Int64 { item.totals.requests ?? -1 }
        var cost: Double { item.totals.cost ?? -1 }
    }

    @UsageState private var sort = [KeyPathComparator(\Row.tokens, order: .reverse)]
    let models: [AIUsageModelTotal]

    var body: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
            AIUsageSectionTitle(title: "Модели")
            if models.isEmpty {
                EmptyState(title: "За этот период моделей нет", message: "Выберите другой период или обновите историю.",
                           symbol: "list.bullet.rectangle")
            } else {
                SolidCard {
                    table
                }
            }
        }
    }

    private var table: some View {
        let rows = models.map { Row(item: $0) }.sorted(using: sort)
        return Table(rows, sortOrder: $sort) {
            TableColumn("Модель", value: \.name, comparator: .localizedStandard) { row in
                VStack(alignment: .leading, spacing: NoraUI.Space.half) {
                    Text(row.name)
                    Text(row.item.provider.rawValue)
                        .font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                }
            }.width(min: NoraUI.Space.page * 4, ideal: NoraUI.Space.page * 8)
            TableColumn("Токены", value: \.tokens, comparator: UsageNumberComparator<Int64>()) { row in
                Text(AIUsageFormatting.count(row.item.totals.tokens, partial: row.item.totals.tokensIncomplete))
                    .monospacedDigit()
            }.width(min: NoraUI.Space.page * 2, ideal: NoraUI.Space.page * 4)
            TableColumn("Запросы", value: \.requests, comparator: UsageNumberComparator<Int64>()) { row in
                Text(AIUsageFormatting.count(row.item.totals.requests, partial: row.item.totals.requestsIncomplete))
                    .monospacedDigit()
            }.width(min: NoraUI.Space.page * 2, ideal: NoraUI.Space.page * 3)
            TableColumn("Стоимость", value: \.cost, comparator: UsageNumberComparator<Double>()) { row in
                Text(AIUsageFormatting.money(row.item.totals.cost, partial: row.item.totals.costIncomplete))
                    .monospacedDigit()
            }.width(min: NoraUI.Space.page * 3, ideal: NoraUI.Space.page * 4)
        }
        .frame(height: (NoraUI.Space.page + NoraUI.Space.small) * CGFloat(min(max(models.count + 1, 4), 10)))
        .accessibilityLabel("Использование по моделям")
    }
}

@available(macOS 13, *)
struct AIUsageDashboard_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            preview.preferredColorScheme(.light).previewDisplayName("Мониторинг ИИ · светлая")
            preview.preferredColorScheme(.dark).previewDisplayName("Мониторинг ИИ · тёмная")
        }
    }

    private static var preview: some View {
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(18 * 3600)
        return ScrollView {
            AIUsageDashboard(presentation: .init(periods: AIUsageReport.designPreview(at: now).dashboardPeriods(at: now),
                                                refreshedAt: now), isDemo: true,
                             refresh: {}, editPricing: {}, saveBudget: { _ in }, connectLimits: { _ in })
        }
        .background(NoraUI.canvas)
        .frame(width: NoraUI.Space.page * 33, height: NoraUI.Space.page * 27)
    }
}

extension AIUsageReport {
    static func designPreview(at now: Date) -> Self {
        var sample = Self()
        let services: [(AIUsageProvider, String)] = [
            (.codex, "gpt-5.3-codex"), (.claude, "claude-sonnet-4-6"),
            (.openCode, "gpt-5.5"), (.nora, "gpt-5.5")
        ]
        sample.sources = Set(services.map { $0.0 })
        sample.pricing.monthlyBudget = 30
        let start = Calendar.current.startOfDay(for: now)
        let elapsed = now.timeIntervalSince(start)
        for (index, service) in services.enumerated() {
            for step in 0..<9 {
                let date = start.addingTimeInterval(elapsed * (Double(step) + 1) / 10)
                let size = Int64((4 + (step + index) % 5) * (2 + index) * 320)
                sample.add(AIUsageEntry(provider: service.0, date: date, model: service.1,
                                        breakdown: .init(input: size, output: size / 4, cacheRead: size / 8)),
                           since: .distantPast)
            }
        }
        sample.limits[.codex] = AIUsageLimits(date: now, session: .init(used: 42, resets: now.addingTimeInterval(3600)),
                                            week: .init(used: 81, resets: now.addingTimeInterval(24 * 3600)))
        return sample
    }
}
