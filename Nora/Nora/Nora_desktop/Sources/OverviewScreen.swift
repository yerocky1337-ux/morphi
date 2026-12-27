import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class DashboardScreen: ScreenView {
    static let quickStartDismissedKey = "nora_quick_start_dismissed"

    private let overview = OverviewState()
    private var board: PistachioOverview?
    var onSubmit: ((String) -> Bool)?
    private var dashboard: NSHostingView<OverviewDashboard>?
    private var screenWidth: CGFloat?
    private var lastMetricSample: Int?
    private var memoryHistory: [Double] = []
    private var diskHistory: [Double] = []

    init() {
        super.init(title: "Обзор", subtitle: "Дела на сегодня и состояние Mac", useScaffold: true)
        if InterfaceLayout.active == .pistachio {
            preparePistachioPage()
            let board = PistachioOverview(frame: .zero)
            self.board = board
            board.onSubmit = { [weak self] text in self?.onSubmit?(text) == true }
            addRow(board)
            return
        }
        hideScaffoldHeader()
        configureScaffoldAction(title: "Спросить Нору", symbol: "waveform", creation: false) { [weak self] in
            self?.openAssistant()
        }
        let hosting = NSHostingView(rootView: makeDashboard())
        if #available(macOS 13, *) { hosting.sizingOptions = [.intrinsicContentSize] }
        hosting.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hosting.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        dashboard = hosting
        addRow(hosting)
        Monitor.shared.onOverviewRowsChanged = { [weak self] in self?.refresh(Monitor.shared) }
        refresh(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func layout() {
        super.layout()
        guard let dashboard, dashboard.bounds.width > 1,
              abs(dashboard.bounds.width - (screenWidth ?? 0)) > 0.5 else { return }
        screenWidth = dashboard.bounds.width
        dashboard.rootView = makeDashboard()
        dashboard.invalidateIntrinsicContentSize()
    }

    private func makeDashboard() -> OverviewDashboard {
        OverviewDashboard(state: overview, width: screenWidth, perform: { [weak self] in self?.perform($0) })
    }

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if let board { board.refresh(monitor); return }
        let sample = monitor.snap
        if lastMetricSample != monitor.sampleCount {
            lastMetricSample = monitor.sampleCount
            memoryHistory = Array((memoryHistory + [sample.ram_used_ratio]).suffix(60))
            diskHistory = Array((diskHistory + [1 - min(1, max(0, sample.disk_used_ratio))]).suffix(60))
        }

        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let date = now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(.init(identifier: "ru_RU")))
        let clock = now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(.init(identifier: "ru_RU")))
        let tasks = monitor.todos.filter { !$0.done && ($0.due.map { $0 < tomorrow } ?? false) }
        let events = monitor.events(on: now)
        let mic = monitor.micEnabled
        let voice: String
        switch monitor.conversation {
        case .listening: voice = "Слушает"
        case .thinking: voice = "Думает"
        case .speaking: voice = "Отвечает"
        case .idle: voice = mic ? "Готова слушать" : "Микрофон выключен"
        }
        let reminders = monitor.reminders.filter { !$0.done && $0.due < tomorrow }.count
        let purchases = monitor.shopping.filter { !$0.done }.count

        let metrics = [
            OverviewMetric(title: "Процессор", value: Self.percent(sample.cpu_load), detail: "Загрузка",
                           icon: "cpu", samples: monitor.cpuHistory),
            OverviewMetric(title: "Память", value: Self.localized(Monitor.gb(sample.ram_used_gb)),
                           detail: "Из " + Self.localized(Monitor.gb(sample.ram_total_gb)),
                           icon: "memorychip", samples: memoryHistory),
            OverviewMetric(title: "Диск", value: Self.localized(Monitor.gb(sample.disk_free_gb)), detail: "Свободно",
                           icon: "internaldrive", samples: diskHistory),
            OverviewMetric(title: "Сеть", value: Self.localized(Monitor.speed(monitor.downloadMBs)),
                           detail: "Входящий трафик", icon: "wifi", samples: monitor.netHistoryDown)
        ]
        let network = [
            OverviewMetric(title: "Загрузка", value: Self.localized(Monitor.speed(monitor.downloadMBs)),
                           detail: "Приём данных", icon: "arrow.down", samples: monitor.netHistoryDown),
            OverviewMetric(title: "Отдача", value: Self.localized(Monitor.speed(monitor.uploadMBs)),
                           detail: "Отправка данных", icon: "arrow.up", samples: monitor.netHistoryUp)
        ]
        let value = OverviewReadout(
            greeting: hour < 5 ? "Доброй ночи" : hour < 12 ? "Доброе утро" : hour < 18 ? "Добрый день" : "Добрый вечер",
            date: date.prefix(1).uppercased() + date.dropFirst(),
            clock: clock, host: monitor.hostName + " · " + monitor.uptimeText,
            tasks: tasks.prefix(3).map {
                .init(id: $0.id, title: $0.text,
                      detail: $0.due.map { calendar.isDateInToday($0) ? "Сегодня" : "Просрочено" } ?? "")
            },
            events: events.prefix(3).map {
                .init(id: $0.id, title: $0.title,
                      detail: $0.allDay ? "Весь день" : $0.start.formatted(.dateTime.hour().minute().locale(.init(identifier: "ru_RU"))))
            },
            metrics: metrics, network: network,
            commands: String(monitor.commandCount), voice: voice, micEnabled: mic,
            reminders: reminders, purchases: purchases, temporaryFiles: Instrument.number(monitor.tempSizeMB, decimals: 1) + " МБ")
        overview.update(readout: value,
                        visible: Set(OverviewSection.allCases.filter { include($0, monitor: monitor) }))
    }

    private func include(_ section: OverviewSection, monitor: Monitor) -> Bool {
        guard let filter = ProcessInfo.processInfo.environment["NORA_OVERVIEW_ROWS"], !filter.isEmpty else {
            return monitor.isOverviewRowOn(section.rawValue)
        }
        return filter.split(separator: ",").contains(Substring(section.rawValue))
    }

    func showQuickStart() {
        if let board { board.showQuickStart(); return }
        overview.presentQuickStart()
        enclosingScrollView?.contentView.scroll(to: .zero)
    }

    private func openAssistant() {
        NotificationCenter.default.post(name: .noraOpenVoiceDock, object: nil)
    }

    private func perform(_ action: OverviewAction) {
        let monitor = Monitor.shared
        switch action {
        case .route(let route):
            NotificationCenter.default.post(name: .noraOpenScreen, object: route)
        case .complete(let id):
            guard let index = monitor.todos.firstIndex(where: { $0.id == id && !$0.done }) else { return }
            monitor.toggleTodo(index, done: true)
        case .visibility(let section):
            monitor.setOverviewRow(section.rawValue, !monitor.isOverviewRowOn(section.rawValue))
        case .localCommand:
            NotificationCenter.default.post(name: .noraOpenScreen, object: 9)
            monitor.handleTranscript("Который час?")
        case .gestures: GesturesWindow.show()
        case .avatar:
            NotificationCenter.default.post(name: .noraOpenScreen, object: InterfaceLayout.active.avatarScreen)
        case .aiSettings: SettingsWindow.shared.show(tab: "ИИ")
        case .flushCache: monitor.toast(monitor.flushMemoryCache())
        case .clearTemp: monitor.toast(monitor.clearTemp())
        case .lockScreen: lockScreen()
        case .screenshot: takeScreenshot()
        case .finder: NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()))
        }
        refresh(monitor)
    }

    private static func percent(_ value: Double) -> String {
        Int((max(0, min(1, value)) * 100).rounded()).description + " %"
    }

    private static func localized(_ text: String) -> String {
        text.replacingOccurrences(of: ".", with: ",")
    }

    private func lockScreen() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "tell application \"System Events\" to keystroke \"q\" using {control down, command down}"]
        try? process.run()
        Monitor.shared.logCommand("Экран заблокирован")
        Monitor.shared.toast("Экран заблокирован")
    }

    private func takeScreenshot() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        let name = "Nora-\(formatter.string(from: Date())).png"
        let path = (NSHomeDirectory() as NSString).appendingPathComponent("Desktop/\(name)")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", path]
        try? process.run()
        Monitor.shared.logCommand("Скриншот: \(name)")
        Monitor.shared.toast("Скриншот: \(name)")
    }
}

private enum OverviewSection: String, CaseIterable {
    case day = "hero"
    case mac = "tiles"
    case network = "tiles2"
    case activity
    case service

    var title: String {
        switch self {
        case .day: return "Сегодня"
        case .mac: return "Состояние Mac"
        case .network: return "Сеть"
        case .activity: return "Активность"
        case .service: return "Обслуживание"
        }
    }
}

private enum OverviewAction {
    case route(Int), complete(String), visibility(OverviewSection)
    case localCommand, gestures, avatar, aiSettings
    case flushCache, clearTemp, lockScreen, screenshot, finder
}

private struct OverviewMetric: Equatable, Identifiable {
    var id: String { icon }
    let title: String
    let value: String
    let detail: String
    let icon: String
    let samples: [Double]
}

private struct OverviewReadout: Equatable {
    struct Entry: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
    }

    var greeting = "Привет"
    var date = ""
    var clock = "—"
    var host = ""
    var tasks: [Entry] = []
    var events: [Entry] = []
    var metrics: [OverviewMetric] = []
    var network: [OverviewMetric] = []
    var commands = "0"
    var voice = "Микрофон выключен"
    var micEnabled = false
    var reminders = 0
    var purchases = 0
    var temporaryFiles = "—"
}

private final class OverviewState: ObservableObject {
    @Published private(set) var data = OverviewReadout()
    @Published private(set) var visible = Set(OverviewSection.allCases)
    @Published private(set) var order: [OverviewSection]
    @Published private(set) var compact: Set<OverviewSection>
    @Published private(set) var quickStart: Bool
    @Published private(set) var quickStartAtTop = false

    private let defaults: UserDefaults
    private static let orderKey = "nora_overview_section_order"
    private static let compactKey = "nora_overview_section_compact"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var seen = Set<OverviewSection>()
        let saved = (defaults.stringArray(forKey: Self.orderKey) ?? []).compactMap(OverviewSection.init(rawValue:))
        order = (saved + OverviewSection.allCases).filter { seen.insert($0).inserted }
        compact = Set((defaults.stringArray(forKey: Self.compactKey) ?? []).compactMap(OverviewSection.init(rawValue:)))
        quickStart = !defaults.bool(forKey: DashboardScreen.quickStartDismissedKey)
            && ProcessInfo.processInfo.environment["NORA_OVERVIEW_ROWS"] == nil
    }

    func update(readout: OverviewReadout, visible: Set<OverviewSection>) {
        if data != readout { data = readout }
        if self.visible != visible { self.visible = visible }
    }

    func presentQuickStart() {
        quickStartAtTop = true
        setQuickStart(true)
    }

    func setQuickStart(_ on: Bool) {
        if !on { quickStartAtTop = false }
        quickStart = on
        defaults.set(!on, forKey: DashboardScreen.quickStartDismissedKey)
    }

    func toggleCompact(_ section: OverviewSection) {
        if compact.contains(section) { compact.remove(section) } else { compact.insert(section) }
        defaults.set(compact.map(\.rawValue), forKey: Self.compactKey)
    }

    func move(_ source: OverviewSection, to target: OverviewSection) {
        guard source != target, let from = order.firstIndex(of: source),
              let to = order.firstIndex(of: target) else { return }
        var copy = order
        copy.remove(at: from)
        copy.insert(source, at: to)
        order = copy
        defaults.set(copy.map(\.rawValue), forKey: Self.orderKey)
    }

    func move(_ section: OverviewSection, offset: Int) {
        let shown = order.filter(visible.contains)
        guard let index = shown.firstIndex(of: section), shown.indices.contains(index + offset) else { return }
        move(section, to: shown[index + offset])
    }
}

private struct OverviewDashboard: View {
    private static let bannerHeight: CGFloat = NoraUI.Space.page * 6
    private static let metricWidth: CGFloat = NoraUI.Space.page * 5
    private static let agendaWidth: CGFloat = NoraUI.Space.page * 7
    private static let wallpaper = Bundle.main.url(forResource: "TahoeWallpaper", withExtension: "jpg")
        .flatMap(NSImage.init(contentsOf:))

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject var state: OverviewState
    let width: CGFloat?
    let perform: (OverviewAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.section) {
            if state.quickStart && state.quickStartAtTop { quickStart }
            ForEach(state.order.filter(state.visible.contains), id: \.self) { section in
                VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
                    if section == .day { hero }
                    sectionHeading(section)
                    sectionContent(section)
                }
                .onDrop(of: [.text], isTargeted: nil) { providers in
                    guard let provider = providers.first else { return false }
                    _ = provider.loadObject(ofClass: NSString.self) { value, _ in
                        guard let raw = value as? String, raw.hasPrefix("nora-overview:"),
                              let source = OverviewSection(rawValue: String(raw.dropFirst("nora-overview:".count)))
                        else { return }
                        DispatchQueue.main.async { state.move(source, to: section) }
                    }
                    return true
                }
            }
            if state.quickStart && !state.quickStartAtTop { quickStart }
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var hero: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                Label(state.data.date, systemImage: "calendar").font(.callout.weight(.medium))
                Text(state.data.greeting).font(NoraUI.title)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: NoraUI.Space.medium)
            VStack(alignment: .trailing, spacing: NoraUI.Space.half) {
                Text(state.data.clock).font(NoraUI.metric).monospacedDigit()
                Text(state.data.host).font(NoraUI.caption).multilineTextAlignment(.trailing)
                HStack(spacing: NoraUI.Space.small) {
                    overviewOptions
                    Button {
                        NotificationCenter.default.post(name: .noraOpenVoiceDock, object: nil)
                    } label: {
                        Label("Спросить Нору", systemImage: "waveform")
                            .font(NoraUI.body.weight(.semibold))
                            .padding(.horizontal, NoraUI.Space.control)
                            .padding(.vertical, NoraUI.Space.small)
                            .background(NoraUI.accent(.dark), in: Capsule())
                            .foregroundStyle(NoraUI.accentInk(.dark))
                    }
                    .buttonStyle(.plain)
                    .help("Открыть голосовую панель")
                }
            }.foregroundStyle(.white.opacity(0.9))
        }
        .foregroundStyle(.white)
        .padding(NoraUI.Space.page)
        .frame(maxWidth: .infinity, minHeight: state.compact.contains(.day)
               ? Self.bannerHeight / 2 : Self.bannerHeight, alignment: .leading)
        .background {
            GeometryReader { geometry in
                ZStack {
                    Color(red: 0.16, green: 0.12, blue: 0.19)
                    if !reduceTransparency, contrast != .increased, let wallpaper = Self.wallpaper {
                        Image(nsImage: wallpaper).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                        Color.black.opacity(0.45)
                    }
                }
            }.accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: NoraUI.Radius.panel))
    }

    private var overviewOptions: some View {
        Menu {
            ForEach(OverviewSection.allCases, id: \.self) { section in
                Button {
                    perform(.visibility(section))
                } label: {
                    if state.visible.contains(section) {
                        Label(section.title, systemImage: "checkmark")
                    } else {
                        Text(section.title)
                    }
                }
            }
        } label: {
            Label("Настроить обзор", systemImage: "slider.horizontal.3")
                .labelStyle(.iconOnly)
                .frame(width: NoraUI.controlHeight, height: NoraUI.controlHeight)
                .background(.white.opacity(0.16), in: Circle())
                .foregroundStyle(.white)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Настроить обзор")
    }

    private func sectionHeading(_ section: OverviewSection) -> some View {
        HStack {
            Text(section.title).font(NoraUI.headline).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Menu {
                Button(state.compact.contains(section) ? "Развернуть" : "Свернуть") {
                    state.toggleCompact(section)
                }
                Button("Переместить выше") { state.move(section, offset: -1) }
                Button("Переместить ниже") { state.move(section, offset: 1) }
            } label: {
                Label("Настроить «\(section.title)»", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }.menuStyle(.borderlessButton).fixedSize()
            Image(systemName: "line.3.horizontal")
                .font(NoraUI.caption)
                .foregroundStyle(NoraUI.secondaryInk)
                .padding(NoraUI.Space.small)
                .help("Перетащите, чтобы изменить порядок")
                .accessibilityHidden(true)
                .onDrag { NSItemProvider(object: "nora-overview:\(section.rawValue)" as NSString) }
        }
    }

    @ViewBuilder private func sectionContent(_ section: OverviewSection) -> some View {
        switch section {
        case .day:
            LazyVGrid(columns: columns(for: 2, minimum: Self.agendaWidth, spacing: NoraUI.Space.control),
                      alignment: .leading, spacing: NoraUI.Space.control) {
                agenda(title: "Делишки", symbol: "checklist", entries: state.data.tasks,
                       empty: "На сегодня нет дел", route: 14, canComplete: true, section: section)
                agenda(title: "Календарь", symbol: "calendar", entries: state.data.events,
                       empty: "На сегодня нет событий", route: 15, canComplete: false, section: section)
            }
            if !state.compact.contains(section), state.data.reminders > 0 || state.data.purchases > 0 {
                GlassToolbar {
                    HStack(spacing: NoraUI.Space.small) {
                        if state.data.reminders > 0 {
                            ChipButton(title: "Напоминания · \(state.data.reminders)", symbol: "bell") { perform(.route(4)) }
                        }
                        if state.data.purchases > 0 {
                            ChipButton(title: "Покупки · \(state.data.purchases)", symbol: "cart") { perform(.route(3)) }
                        }
                    }
                }
            }
        case .mac: metrics(state.data.metrics, section: section)
        case .network: metrics(state.data.network, section: section)
        case .activity:
            if state.compact.contains(section) {
                MetricTile(title: "Микрофон", value: state.data.voice, symbol: state.data.micEnabled ? "mic" : "mic.slash",
                           detail: state.data.commands + " команд за сессию")
            } else {
                metrics([
                    OverviewMetric(title: "Команды", value: state.data.commands, detail: "За сессию", icon: "bolt", samples: []),
                    OverviewMetric(title: "Голос", value: state.data.voice, detail: "Состояние микрофона",
                                   icon: state.data.micEnabled ? "mic" : "mic.slash", samples: [])
                ], section: section)
            }
        case .service:
            if state.compact.contains(section) {
                MetricTile(title: "Временные файлы", value: state.data.temporaryFiles, symbol: "internaldrive")
            } else {
                SolidCard {
                    HStack {
                        VStack(alignment: .leading, spacing: NoraUI.Space.half) {
                            Text(state.data.temporaryFiles).font(NoraUI.metric)
                            Text("Временные файлы").font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                        }
                        Spacer(minLength: NoraUI.Space.small)
                        Menu("Действия") {
                            Button("Сбросить кэш") { perform(.flushCache) }
                            Button("Очистить временные") { perform(.clearTemp) }
                            Button("Заблокировать") { perform(.lockScreen) }
                            Button("Сделать снимок экрана") { perform(.screenshot) }
                            Button("Открыть Finder") { perform(.finder) }
                        }.fixedSize()
                    }
                }
            }
        }
    }

    private func agenda(title: String, symbol: String, entries: [OverviewReadout.Entry],
                        empty: String, route: Int, canComplete: Bool, section: OverviewSection) -> some View {
        SolidCard {
            VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                HStack {
                    Label(title, systemImage: symbol).font(NoraUI.headline)
                    Spacer(minLength: 0)
                    Button { perform(.route(route)) } label: {
                        Label("Открыть «\(title)»", systemImage: "arrow.up.right").labelStyle(.iconOnly)
                    }.buttonStyle(NoraControlStyle())
                }
                if entries.isEmpty {
                    Text(empty).font(NoraUI.body).foregroundStyle(NoraUI.secondaryInk)
                }
                ForEach(entries.prefix(state.compact.contains(section) ? 1 : 3)) { entry in
                    ListRow(title: entry.title, subtitle: entry.detail, symbol: canComplete ? "circle" : "calendar") {
                        if canComplete {
                            Button { perform(.complete(entry.id)) } label: {
                                Label("Отметить выполненным", systemImage: "checkmark")
                            }.buttonStyle(NoraControlStyle())
                        }
                    }
                }
            }
        }
    }

    private func columns(for itemCount: Int, minimum: CGFloat, spacing: CGFloat) -> [GridItem] {
        let available = (width ?? minimum) + spacing
        let capacity = max(1, Int(available / (minimum + spacing)))
        let count = max(1, min(itemCount, capacity))
        return Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: count)
    }

    private func metrics(_ metrics: [OverviewMetric], section: OverviewSection) -> some View {
        LazyVGrid(columns: columns(for: metrics.count, minimum: Self.metricWidth, spacing: NoraUI.Space.medium),
                  alignment: .leading, spacing: NoraUI.Space.medium) {
            ForEach(metrics) { metric in
                if state.compact.contains(section) || metric.samples.count < 2 {
                    MetricTile(title: metric.title, value: metric.value, symbol: metric.icon, detail: metric.detail)
                } else {
                    SolidCard {
                        VStack(alignment: .leading, spacing: NoraUI.Space.small) {
                            Label {
                                Text(metric.title)
                            } icon: {
                                Image(systemName: metric.icon).font(NoraUI.icon)
                            }
                                .font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                            Text(metric.value).font(NoraUI.metric)
                            OverviewSparkline(samples: metric.samples).stroke(NoraUI.secondaryInk, lineWidth: 1)
                                .frame(height: NoraUI.Space.section).accessibilityHidden(true)
                            Text(metric.detail).font(NoraUI.caption).foregroundStyle(NoraUI.secondaryInk)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var quickStart: some View {
        SolidCard {
            HStack {
                VStack(alignment: .leading, spacing: NoraUI.Space.half) {
                    Text("Быстрый старт").font(NoraUI.headline)
                    Text("Попробуйте локальную команду или настройте помощника.")
                        .font(NoraUI.body).foregroundStyle(NoraUI.secondaryInk)
                }
                Spacer(minLength: NoraUI.Space.small)
                Menu("Действия") {
                    Button("Который час?") { perform(.localCommand) }
                    Button("Открыть заметки") { perform(.route(2)) }
                    Button("Найти музыку") { perform(.route(1)) }
                    Button("Открыть жесты") { perform(.gestures) }
                    Button("Добавить аватар") { perform(.avatar) }
                    Button("Подключить ИИ") { perform(.aiSettings) }
                    Button("Скрыть быстрый старт") { state.setQuickStart(false) }
                }.fixedSize()
            }
        }
    }
}

private struct OverviewSparkline: Shape {
    let samples: [Double]

    func path(in rect: CGRect) -> Path {
        let values = samples.map { $0.isFinite ? $0 : 0 }
        let low = values.min() ?? 0
        let span = max((values.max() ?? 0) - low, 0.001)
        return Path { path in
            for (index, value) in values.enumerated() {
                let x = rect.width * CGFloat(index) / CGFloat(max(1, values.count - 1))
                let y = rect.height * CGFloat(0.9 - 0.8 * (value - low) / span)
                if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
        }
    }
}

struct OverviewDashboard_Previews: PreviewProvider {
    static var previews: some View {
        let defaults = UserDefaults(suiteName: "nora.overview.preview") ?? .standard
        let state = OverviewState(defaults: defaults)
        state.update(readout: OverviewReadout(greeting: "Добрый вечер", date: "Понедельник, 30 ноября",
                                             clock: "18:25", host: "MacBook Air",
                                             tasks: [.init(id: "preview", title: "Проверить заметки", detail: "Сегодня")],
                                             metrics: [.init(title: "Процессор", value: "28 %", detail: "Загрузка",
                                                             icon: "cpu", samples: [0.2, 0.3, 0.28, 0.4])]),
                     visible: [.day, .mac, .activity])
        return Group {
            ScrollView { OverviewDashboard(state: state, width: 720) { _ in } }
                .preferredColorScheme(.light)
            ScrollView { OverviewDashboard(state: state, width: 720) { _ in } }
                .preferredColorScheme(.dark)
        }.frame(width: 720, height: 640)
    }
}
