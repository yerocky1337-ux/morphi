import AppKit
import AVFoundation
import Speech
import UniformTypeIdentifiers
import CoreServices

/// Единый источник живых данных приложения.
///
/// Раз в секунду дёргает C-ядро (`nora_sample`), считает скорости сети через
/// C++ слой (`nora_net_rate`), читает громкость из CoreAudio и рассылает
/// обновление подписчикам.
final class Monitor {

    static let shared = Monitor()

    // MARK: - Состояние

    private(set) var snap = nora_snapshot()
    private(set) var cpuHistory: [Double] = []

    /// Сколько раз за работу опрошено ядро системы. Нужно служебному прогону,
    /// чтобы измерить расход, а не рассуждать о нём.
    private(set) var sampleCount = 0

    /// Открыт ли сейчас экран «Музыка». Чужой плеер спрашиваем только тогда:
    /// обращение к Music через AppleScript — самая дорогая операция в тике.
    var isMusicScreenVisible = false
    var visibleSection: (() -> Int?)?

    /// Сколько раз спрашивали чужой плеер — для служебного прогона.
    var nowPlayingQueries = 0
    private(set) var downloadMBs: Double = 0
    private(set) var uploadMBs: Double = 0
    private(set) var tickCount = 0

    private(set) var model = "—"
    private(set) var osVersion = "—"
    private(set) var hostName = "—"
    private(set) var localIP = "—"
    private(set) var uptimeText = "—"

    var observers: [(Monitor) -> Void] = []
    private var timer: Timer?

    // MARK: - Настройки (UserDefaults)

    let defaults = UserDefaults.standard

    var avatarAnimation: Bool {
        get { defaults.object(forKey: "avatarAnimation") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "avatarAnimation") }
    }
    var alwaysOnTop: Bool {
        get { defaults.object(forKey: "alwaysOnTop") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "alwaysOnTop") }
    }
    var prefixMode: Bool {
        get { defaults.object(forKey: "prefixMode") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "prefixMode") }
    }
    var silentMode: Bool {
        get { defaults.object(forKey: "silentMode") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "silentMode") }
    }
    var allowDangerous: Bool {
        get { defaults.object(forKey: "allowDangerous") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "allowDangerous") }
    }
    var micEnabled: Bool {
        get { defaults.object(forKey: "micEnabled") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "micEnabled") }
    }

    // MARK: - Виджеты на главной «Обзор»

    /// Какие блоки показывать на главной. Ключи рядов: hero, tiles, tiles2,
    /// service, activity. По умолчанию все видны.
    private static let defaultOverviewRows: Set<String> =
        ["hero", "tiles", "tiles2", "service", "activity"]

    private(set) var overviewRows: Set<String> {
        get {
            if let stored = defaults.array(forKey: "nora_overview_rows") as? [String], !stored.isEmpty {
                return Set(stored)
            }
            return Monitor.defaultOverviewRows
        }
        set {
            overviewRowsStorage = newValue.isEmpty ? Array(Monitor.defaultOverviewRows)
                                                   : Array(newValue).sorted()
        }
    }

    // Прямое хранилище без рекурсии getter/setter.
    private var overviewRowsStorage: [String]? {
        get { defaults.array(forKey: "nora_overview_rows") as? [String] }
        set { if let newValue { defaults.set(newValue, forKey: "nora_overview_rows") }
              else { defaults.removeObject(forKey: "nora_overview_rows") } }
    }

    func isOverviewRowOn(_ key: String) -> Bool { overviewRows.contains(key) }

    func setOverviewRow(_ key: String, _ on: Bool) {
        var rows = overviewRows
        if on { rows.insert(key) } else { rows.remove(key) }
        overviewRows = rows
        onOverviewRowsChanged?()
    }

    var onOverviewRowsChanged: (() -> Void)?

    // MARK: - Персонализация виджетов

    /// Все плитки экрана «Виджеты» по порядку по умолчанию.
    static let allWidgetKeys = ["timer", "nora", "player", "top", "person", "voice", "memory",
                                "ram", "disk", "volume", "net", "activity",
                                "weather", "rate", "tasks", "cal", "notes",
                                "clock", "uptime", "command", "news", "outlets",
                                "playlists", "gestures"]
    /// Плитки функций Норы (ассистент, топ, живой человек, голос, память, издания,
    /// плейлисты, жесты): на уже настроенных столах включаются один раз сами.
    static let featureWidgetKeys = ["timer", "nora", "top", "person", "voice", "memory", "outlets", "playlists", "gestures"]

    // MARK: - Свои столы (страницы виджетов)

    struct WidgetPage: Codable, Equatable {
        var name: String
        var order: [String]
        var sizes: [String: [Int]]
        var visible: [String]
    }

    private(set) var pages: [WidgetPage] = []
    private(set) var activePageIndex: Int = 0

    static func defaultPage(name: String = "Главная") -> WidgetPage {
        WidgetPage(name: name, order: Monitor.allWidgetKeys, sizes: [:],
                   visible: Monitor.allWidgetKeys)
    }

    private func loadPages() {
        if let data = defaults.data(forKey: "nora_widget_pages"),
           let stored = try? JSONDecoder().decode([WidgetPage].self, from: data),
           !stored.isEmpty {
            // Новые плитки показываем один раз: флажок с номером набора — при новом наборе снова.
            let addFeatures = defaults.integer(forKey: "nora_widgets_features_set") < 3
            pages = stored.map { page in
                var page = page
                let known = page.order.filter { Monitor.allWidgetKeys.contains($0) }
                let missing = Monitor.allWidgetKeys.filter { !known.contains($0) }
                // Новые плитки функций — в начало стола и сразу видны.
                let features = missing.filter { Monitor.featureWidgetKeys.contains($0) }
                page.order = features + known + missing.filter { !features.contains($0) }
                if addFeatures { page.visible += features }
                page.visible = page.visible.filter { Monitor.allWidgetKeys.contains($0) }
                if page.visible.isEmpty { page.visible = Monitor.allWidgetKeys }
                return page
            }
        } else {
            var page = Monitor.defaultPage()
            if let order = defaults.array(forKey: "nora_widget_order") as? [String], !order.isEmpty {
                page.order = order.filter { Monitor.allWidgetKeys.contains($0) }
                let missing = Monitor.allWidgetKeys.filter { !page.order.contains($0) }
                page.order += missing
            }
            if let visible = defaults.array(forKey: "nora_widgets") as? [String], !visible.isEmpty {
                page.visible = visible.filter { Monitor.allWidgetKeys.contains($0) }
            }
            if let sizes = defaults.dictionary(forKey: "nora_widget_sizes") as? [String: [Int]] {
                page.sizes = sizes
            }
            pages = [page]
        }
        // Служебные прогоны (демо, снимки) флажок не трогают — иначе у человека новые плитки не появятся.
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
            defaults.set(3, forKey: "nora_widgets_features_set")
        }
        if let stored = defaults.object(forKey: "nora_active_page") as? Int,
           pages.indices.contains(stored) {
            activePageIndex = stored
        } else {
            activePageIndex = 0
        }
    }

    private func savePages() {
        guard !Monitor.isDemo else { return }
        if let data = try? JSONEncoder().encode(pages) {
            defaults.set(data, forKey: "nora_widget_pages")
        }
        defaults.set(activePageIndex, forKey: "nora_active_page")
    }

    private var activePage: WidgetPage {
        if pages.indices.contains(activePageIndex) { return pages[activePageIndex] }
        return pages.first ?? Monitor.defaultPage()
    }

    private func updateActivePage(_ mutate: (inout WidgetPage) -> Void) {
        guard pages.indices.contains(activePageIndex) else { return }
        mutate(&pages[activePageIndex])
        savePages()
        onWidgetsChanged?()
    }

    func setActivePage(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        activePageIndex = index
        savePages()
        onWidgetsChanged?()
    }

    static let pageTemplates: [(title: String, visible: [String])] = [
        ("Свой", []),
        ("Работа", ["tasks", "cal", "notes", "command", "net"]),
        ("Утро", ["clock", "weather", "cal", "tasks"]),
        ("Учёба", ["notes", "tasks", "cal", "clock"]),
        ("Медиа", ["player", "top", "playlists", "volume"]),
        ("Нора", ["nora", "person", "voice", "memory", "gestures"]),
        ("Чтение", ["outlets", "news", "weather", "clock"]),
        ("Компьютер", ["ram", "disk", "activity", "uptime"]),
    ]

    func addPage(named name: String, templateVisible: [String]) {
        let visible = templateVisible.isEmpty ? ["clock"] : templateVisible
        let order = visible + Monitor.allWidgetKeys.filter { !visible.contains($0) }
        let page = WidgetPage(name: name, order: order, sizes: [:], visible: visible)
        pages.append(page)
        activePageIndex = pages.count - 1
        savePages()
        onWidgetsChanged?()
    }

    func removePage(at index: Int) {
        guard pages.count > 1, pages.indices.contains(index) else {
            toast("Должен остаться хотя бы один стол")
            return
        }
        pages.remove(at: index)
        activePageIndex = min(activePageIndex, pages.count - 1)
        savePages()
        onWidgetsChanged?()
    }

    // MARK: - Плитки активного стола

    func isWidgetOn(_ key: String) -> Bool { activePage.visible.contains(key) }

    var visibleWidgets: Set<String> { Set(activePage.visible) }

    var widgetOrder: [String] { activePage.order }

    func setWidget(_ key: String, _ on: Bool) {
        if !on, activePage.visible.count <= 1 {
            toast("Должен остаться хотя бы один виджет")
            return
        }
        updateActivePage { page in
            if on {
                if !page.visible.contains(key) { page.visible.append(key) }
            } else {
                page.visible.removeAll { $0 == key }
            }
        }
    }

    func moveWidget(_ key: String, before target: String, placeAfter: Bool = false) {
        guard key != target else { return }
        updateActivePage { page in
            guard let from = page.order.firstIndex(of: key),
                  let to = page.order.firstIndex(of: target) else { return }
            page.order.remove(at: from)
            let insertAt = to - (from < to ? 1 : 0) + (placeAfter ? 1 : 0)
            page.order.insert(key, at: insertAt)
        }
    }

    func widgetSize(_ key: String) -> (cols: Int, rows: Int) {
        if let value = activePage.sizes[key], value.count == 2 {
            // Строк 0 — «мини»: низкая плитка.
            return (max(1, min(3, value[0])), max(0, min(2, value[1])))
        }
        return (1, 1)
    }

    func setWidgetSize(_ key: String, cols: Int, rows: Int) {
        updateActivePage { page in
            page.sizes[key] = [max(1, min(3, cols)), max(0, min(2, rows))]
        }
    }

    func resetWidgetLayout() {
        guard pages.indices.contains(activePageIndex) else { return }
        pages[activePageIndex] = Monitor.defaultPage(name: pages[activePageIndex].name)
        savePages()
        onWidgetsChanged?()
    }

    func editWidgetLayoutWithUndo(_ message: String, edit: () -> Void) {
        let before = pages
        let previousIndex = activePageIndex
        edit()
        guard before != pages else { return }
        pushUndo(.widgetLayout(before: before, previousIndex: previousIndex, after: pages))
        toastWithUndo(message)
    }

    var onWidgetsChanged: (() -> Void)?

    // MARK: - Журнал команд

    private(set) var commands: [CommandEntry] = []
    private(set) var pinnedCommands: [PinnedCommand] = []

    /// Растёт при каждом изменении журнала — экраны перерисовывают список
    /// только когда он реально менялся, а не каждый тик таймера.
    private(set) var logVersion = 0

    var commandCount: Int { commands.count }

    // MARK: - Плеер

    var trackAlbum = ""
    var canSeekLyrics: Bool {
        trackDuration.isFinite && trackDuration > 1 && (player != nil || externalSource != nil || remoteTrackPath != nil)
    }

    var trackTitle = ""
    var trackArtist = ""
    var trackDuration: Double = 0
    var trackPosition: Double = 0
    var isPlaying = false
    /// Обложка текущего трека (artwork файла), если удалось извлечь.
    var trackArtwork: NSImage?

    /// Настоящий звук: файл, открытый пользователем.
    var player: LocalPlayer?
    var openedFileName: String?
    /// Полный путь открытого файла: нужен, чтобы добавить трек в избранное.
    var playbackRevision: UInt64 = 0
    var openedFileURL: URL? { didSet { playbackRevision &+= 1 } }

    /// Очередь плейлиста: пути треков. Если непусто — играем по очереди,
    /// и nextTrack/конец трека переводят на следующий элемент.
    var playlistQueue: [String] = []
    var playlistIndex = 0
    /// Имя плейлиста, который сейчас играет (для подписи).
    var playlistName: String? { didSet { radioActive = false } }
    var radioActive = false
    var recentMusic: [String] = []
    /// Следующий трек сервиса начать переходом поверх затихающего.
    var crossfadeNext = false

    /// Трек сервиса (Яндекс Музыка, Spotify, SoundCloud), который играет в Норе через их плеер.
    var remoteTrackPath: String? { didSet { playbackRevision &+= 1 } }
    var playingLink: String?

    /// Внешний плеер (Music или Spotify), если он сейчас играет сам.
    var externalSource: String?
    /// Когда внешний плеер в последний раз ответил «играет»: без свежего ответа
    /// время не считаем — вдруг его уже поставили на паузу.
    var externalSeenAt = Date.distantPast

    // MARK: - Статистика прослушивания

    /// Сколько слушали исполнителей: день «2026-10-28» → исполнитель → секунды.
    var listeningLog: [String: [String: Double]] = [:]
    /// То же по песням: день → «Название — Исполнитель» → секунды.
    var trackListeningLog: [String: [String: Double]] = [:]
    /// Растёт с каждой учтённой секундой — экран статистики знает, когда обновиться.
    var listeningRevision = 0
    /// Когда время прослушивания учитывалось в последний раз.
    var listenStamp: Date?
    /// Накопленные, но ещё не сохранённые секунды.
    var listenUnsaved: Double = 0

    // MARK: - Жизненный цикл

    let quietSettings = QuietModeSettings(defaults: .standard) {
        NotificationCenter.default.post(name: .noraQuietChanged, object: nil)
    }

    private init() {
        quietSettings.restore()
        readIdentity()
        loadCommands()
        loadNotes()
        loadShopping()
        loadReminders()
        loadSections()
        loadTimers()
        loadAlarms()
        loadTodos()
        loadEvents()
        loadPages()
        loadCustomConnections()
        refreshNoraData()
        loadNewsFeeds()
        loadNewsDigests()
        loadNewsOutlets()
        loadPlaylists()
        loadListening()
        loadMemoryItems()
        weatherCity = defaults.string(forKey: "nora_city") ?? "Москва"
        // Курсы валют подгружаем сразу при запуске: виджет «Курс» и конвертер
        // показывают актуальные данные без «курсы скоро» до первого открытия.
        DispatchQueue.main.async { [weak self] in
            self?.refreshRates()
        }
    }

    @MainActor
    func start() {
        guard timer == nil else { return }
        // Поставили или удалили голос в системе — список голосов спросим заново.
        if #available(macOS 14.0, *) {
            NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
                                                   object: nil, queue: .main) { _ in Monitor.forgetVoices() }
        }
        // Фоновое слушание — только в обычном запуске, не в служебных проверках.
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.startWakeSupervisor() }
            // Идущий таймер — капсула сверху экрана, как на iPhone.
            TimerIsland.shared.start()
            // Папка «Нора — видео»: новые видео улучшают аватар и голос.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { PersonFolderWatcher.shared.start() }
        }
        DeskRules.shared.start()
        tick()
        // Часы и таймеры продолжают работать во время прокрутки и изменения размера окна.
        let onTick: @MainActor @Sendable () -> Void = { [weak self] in self?.tick() }
        let t = Timer(timeInterval: 1.0, repeats: true) { _ in
            MainActor.assumeIsolated { onTick() }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func subscribe(_ block: @escaping (Monitor) -> Void) {
        observers.append(block)
    }

    // MARK: - Опрос

    @MainActor
    private func tick() {
        tickCount += 1

        let section = visibleSection?()
        let visible = section != nil
        let showsMetrics = section == 0 || section == 10
        if showsMetrics || sampleCount == 0 || tickCount % (visible ? 5 : 15) == 0 {
            var s = nora_snapshot()
            nora_sample(&s)
            snap = s
            sampleCount += 1
            downloadMBs = nora_net_rate(0, s.net_rx_bytes)
            uploadMBs = nora_net_rate(1, s.net_tx_bytes)
            cpuHistory.append(s.cpu_load)
            if cpuHistory.count > 60 { cpuHistory.removeFirst() }
        }

        /* Позицию берём у того, кто реально играет: у нашего AVAudioPlayer
           или у внешнего плеера (Music, Spotify). Демо-дорожка двигается
           сама только тогда, когда не открыт ни файл, ни внешний плеер. */
        if let player, player.isPlaying {
            trackPosition = player.currentTime
        } else if externalSource != nil, isPlaying {
            // Внешний плеер опрашивается раз в 5 секунд, поэтому позиция прыгает.
            // Плавно ведём её сами между опросами, чтобы полоса шла без рывков.
            trackPosition = min(trackDuration, trackPosition + 1)
        } else if externalSource == nil && player == nil && remoteTrackPath == nil && isPlaying {
            trackPosition = min(trackDuration, trackPosition + 1)
            if trackPosition >= trackDuration { trackPosition = 0 }
        }

        accountListening()

        checkReminders()
        checkTimers()
        if tickCount % 60 == 0 { DailyRoutine.handleMinute(self) }
        if tickCount % 15 == 1 { DeskRules.shared.tick() }
        checkAlarm()
        if visible || tickCount % 5 == 0 { petDecayTick() }

        if tickCount % (visible ? 5 : 15) == 0 { refreshIP() }
        // Начинаем опрос после открытия «Музыки». Дальше редкие проверки нужны для статистики.
        let backgroundPoll = nowPlayingQueries > 0
            && tickCount % (externalSource != nil ? 15 : 30) == 0
        if (visible && isMusicScreenVisible && tickCount % 5 == 0) || backgroundPoll { refreshNowPlaying() }

        if visible || isPlaying || isListening || tickCount % 5 == 0 { notifyObservers() }
    }

    private func readIdentity() {
        model = cString(64) { nora_machine_model($0, $1) }
        osVersion = cString(64) { nora_os_version($0, $1) }
        hostName = cString(256) { nora_hostname($0, $1) }
        refreshIP()
    }

    private func refreshIP() {
        localIP = cString(64) { nora_local_ip($0, $1) }
        uptimeText = cString(64) { nora_uptime_text($0, $1) }
    }

    private func cString(_ size: Int, _ body: (UnsafeMutablePointer<CChar>, Int32) -> Void) -> String {
        guard size > 0, let capacity = Int32(exactly: size) else { return "—" }
        var buffer = [CChar](repeating: 0, count: size + 1)
        buffer.withUnsafeMutableBufferPointer { ptr in
            if let address = ptr.baseAddress { body(address, capacity) }
        }
        let value = String(cString: buffer)
        return value.isEmpty ? "—" : value
    }

    // MARK: - Сеть: история из C++

    var netHistoryDown: [Double] {
        (0..<Int(nora_hist_count(0))).map { nora_hist_at(0, Int32($0)) }
    }
    var netHistoryUp: [Double] {
        (0..<Int(nora_hist_count(1))).map { nora_hist_at(1, Int32($0)) }
    }

    var musicSleepGain: Double = 1
    /// Все плейлисты, сохранённые пользователем.
    private(set) var playlistRevision: UInt64 = 0
    var playlists: [Playlist] = [] {
        didSet { playlistRevision &+= 1 }
    }

    /* Служебно: NORA_DEMO=1 (или прежний NORA_MUSIC_DEMO=1) — примерные заметки,
       покупки, дела, напоминания и плейлисты для снимков экрана и самотеста.
       Живут только в памяти: в этом режиме списки на диск не пишутся. */
    static let isDemo: Bool = {
        let env = ProcessInfo.processInfo.environment
        return DeveloperPreview.isEnabled || env["NORA_DEMO"] != nil || env["NORA_MUSIC_DEMO"] != nil
    }()

    /// Название плейлиста, который есть всегда.
    static let likesPlaylistName = "Мне нравится"
    /// Цвет «Мне нравится» по умолчанию: пока он не изменён, обложка фирменная.
    static let likesDefaultArtHex = "8A5CFF"

    /// Плейлист «Мне нравится» — как в Яндекс Музыке: он есть сразу и не удаляется.
    static let localLikesID = "nora-likes"

    let playlistWrites = MusicPlaylistWrites()
    var musicImportEpoch = UUID()

    /// Пресеты эквалайзера: ровно, бас, вокал, тише.
    static let equalizerPresets: [(String, [Float])] = [
        ("Ровно", [0, 0, 0, 0, 0]),
        ("Бас", [7, 4, 0, -1, 0]),
        ("Вокал", [-2, 0, 4, 3, 1]),
        ("Тише", [-3, -2, -1, 0, 0]),
    ]

    static let playbackDidUpdate = Notification.Name("nora_playbackDidUpdate")
    func notifyObservers() {
        NotificationCenter.default.post(name: Self.playbackDidUpdate, object: self)
        for observer in observers { observer(self) }
    }

    var moodRequest: UUID?

    static let monthKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    /// Когда музыка уснёт; nil — таймер выключен.
    var sleepTimerEnd: Date?
    /// Уснуть, когда закончится текущий трек.
    var sleepAfterTrack = false
    var sleepTimer: Timer?
    var sleepTrackPath: String?

    static let externalPlayers: [(name: String, bundle: String, durationFactor: Double)] = [
        ("Music", "com.apple.Music", 1.0),
        ("Spotify", "com.spotify.client", 0.001),
    ]

    var nowPlayingBusy = false

    /// Пояснение для экрана «Музыка»: почему чужого трека не видно.
    var nowPlayingNote = ""

    // MARK: - Обслуживание

    /// Очистка кэша памяти. `purge` требует прав администратора —
    /// поэтому честно сообщаем результат, а не делаем вид, что сработало.
    func flushMemoryCache() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/purge")
        process.arguments = []
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                logCommand("Сброс кэша памяти")
                return "Кэш памяти сброшен."
            }
            return "Нужны права администратора: запустите «sudo purge» в Терминале."
        } catch {
            return "Не удалось выполнить purge: \(error.localizedDescription)"
        }
    }

    var tempPath: String { NSTemporaryDirectory() }

    /* Обход каталога рекурсивный, поэтому держим результат в кэше:
       раньше размер считался заново каждую секунду. */
    private var tempCache: (value: Double, time: Date)?

    var tempSizeMB: Double {
        if let cached = tempCache, Date().timeIntervalSince(cached.time) < 30 {
            return cached.value
        }
        let value = nora_dir_size_mb(tempPath)
        tempCache = (value, Date())
        return value
    }

    func clearTemp() -> String {
        let freed = nora_dir_clear()
        tempCache = nil
        if freed < 0 { return "Временный каталог недоступен." }
        logCommand("Очистка временных файлов")
        return String(format: "Освобождено %.0f МБ.", Double(freed) / 1_048_576.0)
    }

    private func nora_dir_clear() -> Int64 {
        tempPath.withCString { nora_clear_dir($0) }
    }

    // MARK: - Журнал

    func logCommand(_ text: String, title: String? = nil, launch: JournalLaunch? = nil) {
        guard !Incognito.isOn else { return }
        commands.insert(CommandEntry(date: Date(), text: text, title: title, launch: launch), at: 0)
        if commands.count > ActionJournal.historyLimit {
            commands.removeLast(commands.count - ActionJournal.historyLimit)
        }
        saveCommands()
    }

    private func saveCommands() {
        logVersion += 1
        defaults.set(commands.map(\.record), forKey: "commandLog")
    }

    private func loadCommands() {
        let records = defaults.array(forKey: "commandLog") as? [[String: Any]] ?? []
        commands = records.prefix(ActionJournal.historyLimit).compactMap(CommandEntry.init(record:))
        pinnedCommands = defaults.data(forKey: "pinnedCommands").flatMap {
            try? JSONDecoder().decode([PinnedCommand].self, from: $0)
        } ?? []
    }

    func clearLog() {
        commands.removeAll()
        saveCommands()
    }

    func pinCommand(_ entry: CommandEntry, named name: String) -> String? {
        guard !pinnedCommands.contains(where: { $0.id == entry.id }) else { return "Действие уже закреплено." }
        var updated = pinnedCommands
        if let error = ActionJournal.pin(entry, named: name, in: &updated) { return error }
        savePinnedCommands(updated)
        return nil
    }

    func unpinCommand(_ id: UUID) {
        savePinnedCommands(pinnedCommands.filter { $0.id != id })
    }

    private func savePinnedCommands(_ entries: [PinnedCommand]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: "pinnedCommands")
        pinnedCommands = entries
        logVersion += 1
    }

    func openJournalFile(_ url: URL, title: String) -> Bool {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path), NSWorkspace.shared.open(url) else { return false }
        logCommand("Открыто: " + title, title: title, launch: .file(url))
        return true
    }

    func repeatCommand(_ launch: JournalLaunch) -> String {
        switch launch {
        case .browser:
            return perform(.openBrowser)
        case .website(let url):
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else {
                return "Адрес недоступен."
            }
            return perform(.openURL(url.absoluteString))
        case .file(let url):
            let title = FileManager.default.displayName(atPath: url.path)
            return openJournalFile(url, title: title) ? "Открыла «\(title)»." : "Не удалось открыть «\(title)»."
        case .shortcut(let id):
            return LaunchShortcutActions.open(id)
        case .catalog(let id):
            guard let command = CommandsCatalog.item(id) else { return "Команда больше недоступна." }
            return CommandsCatalog.open(command)
                ? "Открыла «\(command.title)»." : "Не удалось открыть «\(command.title)»."
        }
    }

    func repeatCommand(named name: String) -> String {
        guard !RemoteContext.fromTelegram else { return "Повтор закреплённой команды доступен в Норе на Mac." }
        guard !name.isEmpty else { return "Скажите «Повтори команду» и её название из журнала." }
        guard let command = ActionJournal.pinned(named: name, in: pinnedCommands) else {
            return "Закреплённая команда «\(name)» не найдена."
        }
        return repeatCommand(command.launch)
    }

    func actionJournalCheck() -> Bool {
        let keys = ["commandLog", "pinnedCommands"]
        let previous = keys.map { defaults.object(forKey: $0) }
        let wasIncognito = Incognito.isOn
        defer {
            for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) }
            loadCommands()
            _ = Incognito.command(wasIncognito ? "не записывай этот разговор" : "можешь записывать")
        }

        _ = Incognito.command("можешь записывать")
        defaults.set([["t": 12.0, "x": "Старая запись"]], forKey: "commandLog")
        defaults.removeObject(forKey: "pinnedCommands")
        loadCommands()
        guard commands.count == 1, commands[0].text == "Старая запись", commands[0].launch == nil else { return false }
        guard pinCommand(commands[0], named: "Старая запись") != nil else { return false }

        let missing = URL(fileURLWithPath: "/nonexistent-nora-test-" + UUID().uuidString)
        logCommand("Открыто: пример", title: "Пример", launch: .file(missing))
        guard let entry = commands.first, pinCommand(entry, named: "Мой пример") == nil else { return false }
        logCommand("Открыто: другое", title: "Другое", launch: .file(missing))
        guard let other = commands.first, pinCommand(other, named: "мой пример") != nil else { return false }
        loadCommands()
        guard commands.contains(where: { $0.id == entry.id && $0.launch == .file(missing) }) else { return false }

        _ = Incognito.command("не записывай этот разговор")
        let count = commands.count
        logCommand("Инкогнито", title: "Инкогнито", launch: .browser)
        guard Incognito.isOn, commands.count == count else { return false }
        _ = Incognito.command("можешь записывать")

        for index in 0..<ActionJournal.historyLimit { logCommand("Запись \(index)") }
        loadCommands()
        guard commands.count == ActionJournal.historyLimit, !commands.contains(where: { $0.id == entry.id }),
              pinnedCommands.first?.id == entry.id,
              handleTypedLocalCommand("Нора, повтори команду «мой пример»!"),
              spokenAnswer.contains("Не удалось открыть"),
              !shouldUseAgent("повтори команду мой пример"),
              repeatCommand(.shortcut(UUID())) == "Ярлык не найден.",
              CommandsScreen.actionJournalCheck() else { return false }
        unpinCommand(entry.id)
        loadCommands()
        return pinnedCommands.isEmpty && answer(for: "повтори команду Мой пример").contains("не найдена")
    }

    // MARK: - Форматирование

    static func gb(_ value: Double) -> String {
        String(format: "%.1f ГБ", value)
    }

    static func speed(_ value: Double) -> String {
        if value >= 1 { return String(format: "%.1f МБ/с", value) }
        return String(format: "%.0f КБ/с", value * 1024)
    }

    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - Фильтр по подстроке

    /// Отбор элементов по подстроке. Возвращает пары «настоящий номер — значение»,
    /// чтобы удаление и отметки работали по исходному списку, а не по отфильтрованному.
    static func filterIndices<T>(_ items: [T], query: String, text: (T) -> String) -> [(Int, T)] {
        let all = items.enumerated().map { ($0.offset, $0.element) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter { text($0.1).localizedCaseInsensitiveContains(trimmed) }
    }

    var noteLibrary = NoteLibrary()
    var notesReadOnly = false
    var noteSaveError: String?
    var customConnections: [CustomConnection] = []

    var shopping: [ShopItem] = []

    var reminders: [ReminderItem] = []

    enum ReminderChannel { case desktop, telegram }
    var reminderDrafts: [ReminderChannel: ReminderSchedule] = [:]

    var news: [NewsItem] = []
    var newsLoading = false
    var newsUpdated: Date?

    /// RSS-ленты новостей (несколько). Пустой список — набор по умолчанию
    /// (Лента, Хабр, Google News). Хранится массивом URL.
    var newsFeeds: [String] = []

    /// Нужно ли при следующем опросе перечитать источники.
    var pendingFeedChange = false

    /// Издания, добавленные по ссылке. У каждого — свои заголовки за день.
    var newsOutlets: [NewsOutlet] = []
    var outletHeadlines: [String: [NewsItem]] = [:]
    var outletLoading: Set<String> = []
    var outletUpdated: [String: Date] = [:]
    var outletErrors: [String: String] = [:]
    /// Только что добавленное издание: экран сразу его открывает.
    var lastAddedOutlet: String?
    let newsOutletKey = "nora_news_outlets"

    var articles: [String: NewsArticle] = [:]
    var articleLoading: Set<String> = []

    /// Добавленные издания: ссылка, заголовок и сводка с самой страницы.
    var newsDigests: [NewsDigest] = []
    let newsDigestKey = "nora_news_digests"

    // MARK: - Тосты
    var onToast: ((String, (() -> Void)?) -> Void)?

    /// Вызывается, когда пользователь сменил тему: цвета читаются при создании
    /// видов, поэтому окно нужно собрать заново.
    var onThemeChanged: (() -> Void)?
    /// Лёгкий сигнал: перерисовать фон новым цветом БЕЗ пересборки всего окна.
    var onBackgroundPainted: (() -> Void)?

    // MARK: - Оформление

    /// Тема: тёмная, светлая или как в системе. Меняется на экране «Устройство».
    var themeMode: Theme.Mode {
        get { Theme.mode }
        set {
            guard newValue != Theme.mode else { return }
            Theme.setMode(newValue)
            logCommand("Тема: \(newValue.title.lowercased())")
            onThemeChanged?()
        }
    }

    /// Оттенок фона. Меняется там же, где тема.
    var backgroundStyle: Theme.Background {
        get { Theme.background }
        set {
            guard newValue != Theme.background else { return }
            Theme.setBackground(newValue)
            logCommand("Фон: \(newValue.title.lowercased())")
            onThemeChanged?()
        }
    }

    /// Принудительно применить внешний вид. Нужно при смене своего цвета,
    /// когда оттенок фона уже выбран, а цвет поменялся.
    func refreshAppearance() {
        onThemeChanged?()
    }

    /// Тихая перерисовка фона новым цветом — без пересборки окна.
    /// Используем, пока человек двигает ползунок в цветовой палитре:
    /// полная пересборка на каждый тик тормозит и ломает выбор.
    func repaintBackground() {
        onBackgroundPainted?()
    }

    /// Сбрасывает подписчиков: при пересборке окна старый контроллер больше не нужен.
    func resetObservers() { observers.removeAll() }

    func toast(_ text: String) {
        onToast?(text, nil)
    }

    func toastWithUndo(_ text: String) {
        let revision = undoRevision
        onToast?(text, { [weak self] in
            guard let self, self.undoRevision == revision, let message = self.undo() else { return }
            self.toast(message)
        })
    }

    /// Громкость ответов Норы. Это внутренняя настройка приложения:
    /// системную громкость она не меняет — для неё есть отдельные регуляторы.
    var responseVolume: Double {
        get { defaults.object(forKey: "nora_response_volume") as? Double ?? 0.8 }
        set { defaults.set(min(max(newValue, 0), 1), forKey: "nora_response_volume") }
    }

    // MARK: - Разделы сайдбара

    /// По умолчанию показываем только основное, остальное пользователь
    /// добавляет галочками — иначе сайдбар выглядит громоздко.
    private static let defaultSections: Set<Int> = [0, 1, 2, 3, 4, 9, 10, 11, 12, 14, 16, 18, 19, 20, WorkspaceNavigation.home]

    private(set) var enabledSections: Set<Int> = InterfaceLayout.active == .pistachio ? Monitor.defaultSections.union([5, 6, 15]) : Monitor.defaultSections

    /// Вызывается, когда набор разделов поменялся — окно перестраивает сайдбар.
    var onSectionsChanged: (() -> Void)?

    func isSectionEnabled(_ screen: Int) -> Bool {
        enabledSections.contains(screen)
    }

    func setSectionEnabled(_ screen: Int, _ on: Bool) {
        if on {
            enabledSections.insert(screen)
        } else {
            // Последний раздел выключать нельзя — иначе некуда возвращаться.
            guard enabledSections.count > 1 else {
                toast("Нужен хотя бы один раздел")
                return
            }
            enabledSections.remove(screen)
        }
        defaults.set(Array(enabledSections).sorted(), forKey: "nora_sections")
        onSectionsChanged?()
    }

    private func loadSections() {
        let sectionsKey = "nora_sections"
        let migratedKey = "nora_device_sidebar_migrated"
        if let stored = defaults.array(forKey: sectionsKey) as? [Int] {
            let available = Set(kAllSections.map(\.screen))
            let saved = Set(stored).intersection(available)
            if !saved.isEmpty {
                enabledSections = saved
                if !defaults.bool(forKey: migratedKey), enabledSections.insert(10).inserted {
                    defaults.set(enabledSections.sorted(), forKey: sectionsKey)
                }
            }
        }
        defaults.set(true, forKey: migratedKey)
    }

    var weatherCity = "Москва"
    var weatherText = ""
    var weatherLoading = false
    var weatherUpdated: Date?
    var weatherError: String?
    /// Подробный прогноз (wttr.in, формат j1): сейчас, по часам и на три дня.
    var weatherReport: WeatherReport?

    var rates: [String: Double] = [:]
    var ratesUpdated: Date?
    var ratesLoading = false

    /// Валюта, к которой показываем курс в виджете «Курс». По умолчанию USD.
    static let rateCurrencies = ["USD", "EUR", "CNY", "KZT", "TRY", "PLN"]

    static let unitTable: [String: Double] = [
        "км": 1000, "километр": 1000, "километров": 1000, "километрах": 1000,
        "м": 1, "метр": 1, "метров": 1, "метрах": 1,
        "см": 0.01, "сантиметр": 0.01, "сантиметров": 0.01, "сантиметрах": 0.01,
        "мм": 0.001, "миллиметр": 0.001, "миллиметров": 0.001, "миллиметрах": 0.001,
        "миля": 1609.344, "мили": 1609.344, "миль": 1609.344, "милях": 1609.344,
        "кг": 1, "килограмм": 1, "килограммов": 1, "килограммах": 1,
        "г": 0.001, "грамм": 0.001, "граммов": 0.001, "граммах": 0.001,
        "фунт": 0.4535924, "фунта": 0.4535924, "фунтов": 0.4535924, "фунтах": 0.4535924,
    ]

    static let currencyTable: [String: String] = [
        "доллар": "USD", "доллара": "USD", "долларов": "USD", "долларах": "USD", "usd": "USD",
        "рубль": "RUB", "рубля": "RUB", "рублей": "RUB", "рублях": "RUB", "rub": "RUB",
        "евро": "EUR", "eur": "EUR",
        "юань": "CNY", "юаня": "CNY", "юаней": "CNY", "юанях": "CNY", "cny": "CNY",
        "тенге": "KZT", "лира": "TRY", "лир": "TRY", "лирах": "TRY", "try": "TRY",
        "злотый": "PLN", "pln": "PLN",
    ]

    // MARK: - Память Норы (brain.json)

    private(set) var memoryFacts: [(String, String)] = []
    private(set) var memoryPath: String?

    /// Где лежат данные Норы.
    ///
    /// Раньше путь был жёстко привязан к папке проекта (и даже к Chat-4):
    /// установленное из dmg приложение искало brain.json в /Applications
    /// и честно сообщало «память не найдена». Теперь сначала ищем папку data
    /// рядом с приложением и в рабочей папке, затем — в проекте, а если ничего
    /// нет — заводим своё хранилище в Application Support и работаем с ним.
    static let dataFolder: String = {
        let fm = FileManager.default
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["NORA_DATA_DIR"], !env.isEmpty {
            candidates.append(env)
        }
        let bundle = Bundle.main.bundlePath
        candidates += [bundle + "/../../data", bundle + "/../../../data",
                       bundle + "/../../../../data"]
        let cwd = fm.currentDirectoryPath
        candidates += [cwd + "/data", cwd + "/../data", cwd + "/../../data"]

        // Своё хранилище всегда доступно.
        let home = fm.homeDirectoryForCurrentUser.path
        let support = home + "/Library/Application Support/Nora/data"
        candidates.append(home + "/Documents/MultiTool/HomeChats/Chat-5/Nora/Nora/data")

        for path in candidates where fm.fileExists(atPath: path) {
            return path
        }

        try? fm.createDirectory(atPath: support, withIntermediateDirectories: true)
        let brain = support + "/brain.json"
        if !fm.fileExists(atPath: brain) {
            let empty: [String: Any] = [
                "facts": [String: Any](),
                "short_term": [Any](),
                "updated": ISO8601DateFormatter().string(from: Date()),
            ]
            if let data = try? JSONSerialization.data(withJSONObject: empty,
                                                      options: [.prettyPrinted]) {
                try? data.write(to: URL(fileURLWithPath: brain), options: .withoutOverwriting)
            }
        }
        return support
    }()

    private func brainCandidates() -> [String] {
        // Сначала общая папка данных (она всегда существует), затем старые места.
        var list = [Monitor.dataFolder + "/brain.json"]
        let bundle = Bundle.main.bundlePath
        list += [bundle + "/../../data/brain.json", bundle + "/../../../data/brain.json"]
        return list
    }

    func refreshMemory() {
        memoryFacts = []
        memoryPath = nil
        for path in brainCandidates() {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let facts = root["facts"] as? [String: Any] else { continue }

            var rows: [(String, String)] = []
            for (key, value) in facts where !key.hasPrefix("_") {
                if let dict = value as? [String: Any], let inner = dict["value"] {
                    rows.append((key, String(describing: inner)))
                } else {
                    rows.append((key, String(describing: value)))
                }
            }
            memoryFacts = rows.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
            memoryPath = path
            return
        }
    }

    // MARK: - Память: факты о владельце (как в Luxify «Помнит о тебе»)

    /// Факты о владельце, которые Нора запомнила в этом приложении. Хранятся отдельно
    /// от brain.json Норы: приложение помнит их всегда, даже если файла нет рядом.
    private(set) var factsAboutOwner: [(String, String)] = []
    /// Умная память: что Нора знает о человеке (см. Memory.swift).
    var memoryItems: [MemoryItem] = []
    var memoryStorageUnreadable = false
    let memorySummaryEngine = MemorySummaryEngine()
    var memorySummarySettings = MemorySummarySettings() {
        didSet {
            memorySummaryEngine.settings = memorySummarySettings
            if let data = try? JSONEncoder().encode(memorySummarySettings) {
                defaults.set(data, forKey: "nora_memory_summary_settings")
            }
        }
    }
    private(set) var lastMemorySummaryAddedIDs: [String] = []

    func loadMemorySummarySettings() {
        if let data = defaults.data(forKey: "nora_memory_summary_settings"),
           let decoded = try? JSONDecoder().decode(MemorySummarySettings.self, from: data) {
            memorySummarySettings = decoded
        }
    }

    func proposeMemorySummaryIfNeeded(chatID: String, turns: [MemorySummaryTurn]) -> MemorySummaryProposal? {
        guard !Monitor.isDemo, !memoryStorageUnreadable else { return nil }
        return memorySummaryEngine.propose(chatID: chatID, turns: turns, existing: memoryItems)
    }

    func applyMemorySummary(_ proposal: MemorySummaryProposal) {
        let result = memorySummaryEngine.apply(proposal, into: memoryItems)
        memoryItems = result.updated
        lastMemorySummaryAddedIDs = result.addedIDs
        saveMemoryItems()
    }

    func undoLastMemorySummary() {
        guard !lastMemorySummaryAddedIDs.isEmpty else { return }
        memoryItems = memorySummaryEngine.undo(addedIDs: lastMemorySummaryAddedIDs, from: memoryItems)
        lastMemorySummaryAddedIDs = []
        saveMemoryItems()
    }

    /// Перечитывает факты о владельце из настроек.
    func refreshOwnerFacts() {
        var rows: [(String, String)] = []
        if let list = defaults.array(forKey: "nora_owner_facts") as? [[String]] {
            for item in list where item.count == 2 {
                rows.append((item[0], item[1]))
            }
        }
        factsAboutOwner = rows
    }

    /// Добавляет или обновляет факт «о владельце». Вернёт, что сказать человеку.
    @discardableResult
    func setOwnerFact(_ fact: String) -> String {
        let text = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "Строка пустая, добавлять нечего" }
        // Если сказано как «наши имена» в форме «ключ: значение» — разбиваем, иначе строка целиком.
        var key = text
        var value = ""
        if let colon = text.firstIndex(of: ":") {
            key = String(text[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            value = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let existing = factsAboutOwner.firstIndex { $0.0.caseInsensitiveCompare(key) == .orderedSame }
        if let index = existing {
            factsAboutOwner[index] = (key, value)
        } else {
            factsAboutOwner.append((key, value))
        }
        factsAboutOwner.sort { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        saveOwnerFacts()
        return value.isEmpty ? "Запомнила: " + key : "Запомнила: \(key) — \(value)"
    }

    /// Удаляет факт о владельце. Вернёт, что сказать человеку.
    @discardableResult
    func removeOwnerFact(at index: Int) -> String {
        guard index >= 0, index < factsAboutOwner.count else { return "Нечего удалять" }
        let removed = factsAboutOwner.remove(at: index)
        saveOwnerFacts()
        return "Забыла: " + removed.0
    }

    private func saveOwnerFacts() {
        let list = factsAboutOwner.map { [$0.0, $0.1] }
        defaults.set(list, forKey: "nora_owner_facts")
    }

    // MARK: - Уведомления macOS

    var notificationsEnabled: Bool {
        get { defaults.object(forKey: "nora_notifications") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_notifications") }
    }

    /// Адрес списка обновлений (appcast.xml). Если свой не задан — берём из Info.plist.
    var updatesFeedURL: String {
        get {
            let saved = defaults.string(forKey: "nora_feed_url") ?? ""
            if !saved.isEmpty { return saved }
            return Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        }
        set { defaults.set(newValue, forKey: "nora_feed_url") }
    }

    /// Проверять обновления самим, без кнопки.
    /// Проверять обновления в iCloud Drive/Nora/Обновления (по умолчанию — да).
    var autoUpdateChecks: Bool {
        get { defaults.object(forKey: "nora_auto_update_v2") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_auto_update_v2") }
    }

    /// Найденную версию ставить самой, без вопросов (по умолчанию — да).
    var autoUpdateInstall: Bool {
        get { defaults.object(forKey: "nora_auto_update_install") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_auto_update_install") }
    }

    /// Системное уведомление через системный же osascript: так не нужны
    /// ни отдельные права, ни фреймворк UserNotifications.
    func notify(title: String, body: String) {
        guard notificationsEnabled else { return }
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "\\", with: " ")
                .replacingOccurrences(of: "\"", with: "'")
        }
        runAppleScript("display notification \"\(escape(body))\" with title \"\(escape(title))\"")
        TelegramBridge.shared.forward(title: title, body: body)

        /* Плагин «озвучка уведомлений»: то же самое, но голосом. В «Тихом режиме»
           и при выключенных голосовых ответах speak() сам промолчит. */
        if speakNotifications {
            speak("\(title). \(body)")
        }
    }

    /// Проговаривать уведомления вслух.
    var speakNotifications: Bool {
        get { defaults.object(forKey: "nora_speak_notifications") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_speak_notifications") }
    }

    // MARK: - Питомец

    /// Показывать ли аватара на рабочем столе. По умолчанию включено.
    var petEnabled: Bool {
        get { defaults.object(forKey: "nora_pet_enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_pet_enabled") }
    }

    /// Имя питомца. Меняется на экране «Ассистент».
    var petName: String {
        get { defaults.string(forKey: "nora_pet_name") ?? "Сяпа" }
        set { defaults.set(newValue, forKey: "nora_pet_name") }
    }

    /// Ласка: 0…100. Растёт от поглаживаний и ответов на реплики питомца.
    var petAffection: Int {
        get { defaults.object(forKey: "nora_pet_affection") as? Int ?? 50 }
        set { defaults.set(newValue, forKey: "nora_pet_affection") }
    }

    /// Когда гладили в последний раз.
    var petLastTouched: Date? {
        get { defaults.object(forKey: "nora_pet_touched") as? Date }
        set { defaults.set(newValue, forKey: "nora_pet_touched") }
    }

    /// Настроение питомца.
    enum PetMood: String {
        case sleeping = "спит"
        case waking = "просыпается"
        case cheerful = "бодрый"
        case tired = "устал"
        case lonely = "скучает"
    }

    /// Настроение по времени суток, ласке и тому, когда гладили последний раз.
    /// Чистая функция — её проверяет само-проверка, без магазина настроек.
    static func petMood(hour: Int, affection: Int, minutesSinceTouch: Int?) -> PetMood {
        if hour >= 23 || hour < 6 { return .sleeping }
        if hour < 10 { return affection >= 40 ? .waking : .lonely }
        if let minutes = minutesSinceTouch, minutes > 180, affection < 70 { return .lonely }
        if hour >= 21 { return .tired }
        return affection >= 60 ? .cheerful : .lonely
    }

    /// Текущее настроение.
    var petMoodNow: PetMood {
        let hour = Calendar.current.component(.hour, from: Date())
        let minutes = petLastTouched.map { Int(Date().timeIntervalSince($0) / 60) }
        return Monitor.petMood(hour: hour, affection: petAffection, minutesSinceTouch: minutes)
    }

    /// Что питомец «говорит» — по настроению.
    static func petLine(for mood: PetMood, name: String) -> String {
        switch mood {
        case .sleeping: return "\(name) сопит во сне."
        case .waking: return "\(name) потягивается и открывает глаза."
        case .cheerful: return "\(name) радуется тебе и крутится на месте."
        case .tired: return "\(name) зевает и устраивается рядом."
        case .lonely: return "\(name) скучает, погладь."
        }
    }

    /// Погладить. Возвращает, что сказать человеку.
    @discardableResult
    func petIt() -> String {
        let before = petMoodNow
        petAffection = min(100, petAffection + 8)
        petLastTouched = Date()
        let after = petMoodNow
        PetWindowController.syncAffectionVisibility()
        logCommand("Погладили \(petName): «\(before.rawValue)» → «\(after.rawValue)»")
        return after == .sleeping
            ? "\(petName) спит, но улыбнулся во сне"
            : "\(petName): мур!"
    }

    /// Последняя минута, когда ласка уже упала (чтобы не писать её в настройки
    /// каждую секунду — только когда реально изменилась).
    private var petLastDecayedMinute = -1

    /// Ласка уходит сама, если питомца долго не гладили: после 3 часов без
    /// ласки — по 1 очку в минуту, до нуля. На нуле аватар уходит с рабочего
    /// стола: без внимания он не остаётся на виду. Чистую логику держим
    /// в отдельной функции, чтобы проверить.
    static func decay(affection: Int, minutesSinceTouch: Int?) -> Int {
        guard let minutes = minutesSinceTouch, minutes >= 180 else { return affection }
        let hours = (minutes - 180) / 60
        let drop = min(hours, affection)
        return max(0, affection - drop)
    }

    private func petDecayTick() {
        guard let touched = petLastTouched else { return }
        let minutes = Int(Date().timeIntervalSince(touched) / 60)
        guard minutes >= 180 else { return }
        guard minutes != petLastDecayedMinute else { return }
        petLastDecayedMinute = minutes
        let after = Monitor.decay(affection: petAffection, minutesSinceTouch: minutes)
        guard after != petAffection else { return }
        petAffection = after
        PetWindowController.syncAffectionVisibility()
        logCommand("\(petName) заскучал, ласка упала до \(after)")
    }

    var timers: [TimerItem] = []
    var deadlines = TimerDeadlines()

    var alarms: [AlarmItem] = []
    var ringingAlarm: String?
    var volumeBeforeAlarm: Double?
    var alarmStart: Date?
    var alarmFade: Double = 20

    var alarmRampFrom: Double?
    var alarmRampTo: Double?

    var ringingMusic: String?

    var todos: [TodoItem] = []
    static let priorityNames = ["низкий", "обычный", "важное"]

    var events: [EventItem] = []

    /// Недавние документы: файлы из домашней папки, которые открывали за последнюю неделю.
    /// Раньше брались из LSSharedFileList — на современных macOS он всегда пустой, а опрашивался
    /// при каждом обновлении экрана. Теперь — Spotlight в фоне, не чаще раза в минуту; экран читает готовый список.
    func recentDocuments() -> [(path: String, name: String)] {
        if Date().timeIntervalSince(recentDocumentsStamp) > 60, !recentDocumentsLoading {
            recentDocumentsLoading = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let found = Monitor.spotlightRecentDocuments(limit: 12)
                DispatchQueue.main.async {
                    self?.recentDocumentsCache = found
                    self?.recentDocumentsStamp = Date()
                    self?.recentDocumentsLoading = false
                }
            }
        }
        return recentDocumentsCache
    }

    private var recentDocumentsCache: [(path: String, name: String)] = []
    private var recentDocumentsStamp = Date.distantPast
    private var recentDocumentsLoading = false

    /// Spotlight: файлы, открытые за 7 дней, новые сначала. Только чтение, без доступа к содержимому.
    static func spotlightRecentDocuments(limit: Int) -> [(path: String, name: String)] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["-onlyin", NSHomeDirectory(),
                             "kMDItemLastUsedDate >= $time.today(-7) && kMDItemContentTypeTree != public.folder && kMDItemContentTypeTree != com.apple.application"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let paths = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
            .filter { !$0.contains("/Library/") && !$0.contains("/.") }
        let dated = paths.prefix(400).compactMap { path -> (String, Date)? in
            let url = URL(fileURLWithPath: path)
            guard let date = (try? url.resourceValues(forKeys: [.contentAccessDateKey]))?.contentAccessDate else { return nil }
            return (path, date)
        }
        return dated.sorted { $0.1 > $1.1 }.prefix(limit).map { ($0.0, FileManager.default.displayName(atPath: $0.0)) }
    }

    /// Запущенные приложения: имя, значок, путь к бандлу. Упорядочено по имени.
    func runningApplications() -> [(name: String, icon: NSImage?, bundleId: String)] {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
        return apps.map {
            ($0.localizedName ?? $0.bundleIdentifier ?? "Приложение",
             $0.icon, $0.bundleIdentifier ?? "")
        }
    }

    // MARK: - Загрузка данных проекта

    /// Перечитывает факты и записи из папки `data` проекта Норы.
    func reloadProjectData() {
        refreshMemory()
        refreshNoraData()
    }

    // MARK: - Данные Норы из папки проекта

    /// Заметки, покупки и напоминания, которые ведёт сама Нора (`data/*.json`).
    /// Показываем их только для чтения — свои записи приложение хранит отдельно.
    private(set) var noraNotes: [String] = []
    private(set) var noraShopping: [String] = []
    private(set) var noraReminders: [String] = []
    private(set) var noraDataPath: String?

    private func noraDataCandidates() -> [String] {
        var list = [Monitor.dataFolder]
        let bundle = Bundle.main.bundlePath
        list += [bundle + "/../../data", bundle + "/../../../data"]
        return list
    }

    func refreshNoraData() {
        noraNotes = []
        noraShopping = []
        noraReminders = []
        noraDataPath = nil

        guard let dir = noraDataCandidates().first(where: {
            FileManager.default.fileExists(atPath: $0)
        }) else { return }
        noraDataPath = dir

        func rows(_ file: String) -> [[String: Any]] {
            let path = dir + "/" + file
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let parsed = try? JSONSerialization.jsonObject(with: data) else { return [] }
            return parsed as? [[String: Any]] ?? []
        }

        noraNotes = rows("notes.json").compactMap { $0["text"] as? String }.reversed()
        noraShopping = rows("shopping_list.json").compactMap {
            ($0["name"] as? String) ?? ($0["text"] as? String) ?? ($0["item"] as? String)
        }
        noraReminders = rows("reminders.json").compactMap {
            ($0["text"] as? String) ?? ($0["title"] as? String)
        }
    }

    // MARK: Правка записей Норы

    /// Запись Норы: заметка или напоминание из её файлов, с местом в файле.
    struct NoraRecord {
        let file: String
        let index: Int
        let key: String
        let text: String
        var isReminder: Bool { file == "reminders.json" }
    }

    /// Все записи Норы — сначала новые заметки, потом напоминания.
    var noraRecords: [NoraRecord] {
        guard let dir = noraDataPath else { return [] }
        func rows(_ file: String) -> [NoraRecord] {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: dir + "/" + file)),
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
            return list.enumerated().compactMap { index, row in
                for key in ["text", "title", "name"] {
                    if let text = row[key] as? String { return NoraRecord(file: file, index: index, key: key, text: text) }
                }
                return nil
            }
        }
        // Одинаковые записи (например, дважды сохранённая заметка) показываем один раз.
        var seen = Set<String>()
        return (rows("notes.json").reversed() + rows("reminders.json")).filter { seen.insert($0.file + "|" + $0.text).inserted }
    }

    /// Меняет текст записи прямо в файле Норы; остальные поля записи (дата, время) не трогает.
    /// newText == nil — удалить запись. Возвращает, получилось ли.
    @discardableResult
    func updateNoraRecord(_ record: NoraRecord, text newText: String?) -> Bool {
        guard let dir = noraDataPath else { return false }
        let url = URL(fileURLWithPath: dir + "/" + record.file)
        guard let data = try? Data(contentsOf: url),
              var list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              list.indices.contains(record.index),
              list[record.index][record.key] as? String == record.text else { return false }
        if let newText {
            let clean = newText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return false }
            list[record.index][record.key] = clean
        } else {
            list.remove(at: record.index)
        }
        guard let out = try? JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .withoutEscapingSlashes]),
              (try? out.write(to: url, options: .atomic)) != nil else { return false }
        refreshNoraData()
        logCommand((newText == nil ? "Удалена запись Норы: " : "Изменена запись Норы: ") + record.text.prefix(40))
        return true
    }

    // MARK: - Копия данных (экспорт и импорт)

    struct Backup: Codable {
        var version: Int = 1
        var exported: Date = Date()
        var notes: [String]
        var noteLibrary: NoteLibrary?
        var shopping: [ShopItem]
        var reminders: [ReminderItem]
        var todos: [TodoItem]
        var timers: [TimerItem]
        var alarms: [AlarmItem]
    }

    /// Пишет копию в файл. Вынесено отдельно от диалога — так это можно проверить.
    func writeBackup(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let backup = Backup(notes: notes, noteLibrary: noteLibrary, shopping: shopping, reminders: reminders,
                            todos: todos, timers: timers, alarms: alarms)
        try encoder.encode(backup).write(to: url)
    }

    /// Читает копию и заменяет данные приложения. Возвращает, сколько чего пришло.
    @discardableResult
    func readBackup(from url: URL) throws -> Backup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(Backup.self, from: Data(contentsOf: url))
        notesReadOnly = false
        noteSaveError = nil
        if let library = backup.noteLibrary { noteLibrary = library } else { noteLibrary = NoteLibrary(); notes = backup.notes }
        shopping = backup.shopping
        reminders = backup.reminders
        todos = backup.todos
        timers = backup.timers
        deadlines = TimerDeadlines()
        for item in timers { syncTimer(item) }
        alarms = backup.alarms
        saveNotes()
        saveShopping()
        saveReminders()
        saveTodos()
        saveTimers()
        saveAlarms()
        return backup
    }

    func exportBackup() -> String {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "nora-backup.json"
        panel.allowedContentTypes = [.json]
        panel.message = "Куда сохранить копию данных Норы"
        guard panel.runModal() == .OK, let url = panel.url else { return "Сохранение отменено." }
        do {
            try writeBackup(to: url)
            logCommand("Экспорт данных")
            return "Копия сохранена: " + url.lastPathComponent
        } catch {
            return "Не удалось сохранить: \(error.localizedDescription)"
        }
    }

    func importBackup() -> String {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Выберите файл копии данных Норы"
        guard panel.runModal() == .OK, let url = panel.url else { return "Импорт отменён." }
        do {
            let backup = try readBackup(from: url)
            logCommand("Импорт данных")
            return "Загружено: заметок \(backup.notes.count), покупок \(backup.shopping.count), "
                + "дел \(backup.todos.count)"
        } catch {
            return "Файл не подошёл: \(error.localizedDescription)"
        }
    }

    // MARK: - Отмена удаления (⌘Z)

    enum UndoRecord {
        case newsOutlet(item: NewsOutlet, index: Int, headlines: [NewsItem]?)
        case queue(before: [String], position: Int, after: [String])
        case playlistTrack(id: String, track: PlaylistTrack, index: Int, after: [PlaylistTrack])
        case playlist(item: Playlist, index: Int, cover: Data?, likesPreference: Bool?)
        case widgetLayout(before: [WidgetPage], previousIndex: Int, after: [WidgetPage])
        case note(id: UUID, index: Int)
        case shop(item: ShopItem, index: Int)
        case todo(item: TodoItem, index: Int, reminder: ReminderItem?)
        case reminder(item: ReminderItem, index: Int)
        case event(item: EventItem, index: Int)
        case alarm(item: AlarmItem, index: Int)
        case timer(item: TimerItem, index: Int)
    }

    private var undoStack: [UndoRecord] = []
    private let undoLimit = 30
    private var undoRevision = 0

    var canUndo: Bool { !undoStack.isEmpty }

    func pushUndo(_ record: UndoRecord) {
        undoRevision += 1
        undoStack.append(record)
        if undoStack.count > undoLimit {
            undoStack.removeFirst(undoStack.count - undoLimit)
        }
    }

    /// Сбрасывает историю отмены, ничего не восстанавливая.
    /// Нужно служебной само-проверке: `undo()` возвращает удалённое,
    /// поэтому «опустошить стек» через него нельзя.
    func clearUndo() {
        undoRevision += 1
        undoStack.removeAll()
    }

    /// Возвращает подпись отменённого действия, либо nil — если отменять нечего.
    @discardableResult
    func undo() -> String? {
        guard let record = undoStack.popLast() else { return nil }
        undoRevision += 1
        switch record {
        case let .newsOutlet(item, index, headlines):
            guard !newsOutlets.contains(where: { $0.id == item.id || $0.site == item.site }) else {
                return "Издание уже есть в списке"
            }
            newsOutlets.insert(item, at: min(index, newsOutlets.count))
            if outletHeadlines[item.id] == nil { outletHeadlines[item.id] = headlines }
            saveNewsOutlets()
            rebuildAllNews()
            notifyObservers()
            return "Издание восстановлено"
        case let .queue(before, position, after):
            guard playlistIndex == position, playlistQueue == after else { return "Очередь уже изменилась" }
            playlistQueue = before
            notifyObservers()
            return "Очередь восстановлена"
        case let .playlistTrack(id, track, index, after):
            guard let playlist = playlists.firstIndex(where: { $0.id == id }), playlists[playlist].tracks == after else {
                return "Плейлист уже изменился"
            }
            playlists[playlist].tracks.insert(track, at: index)
            savePlaylists()
            notifyObservers()
            return "Трек возвращён в плейлист"
        case let .playlist(item, index, cover, likesPreference):
            guard !playlists.contains(where: { $0.id == item.id }) else { return "Плейлист уже есть в медиатеке" }
            if let cover, let name = item.artImage {
                do {
                    let url = Monitor.coversFolder.appendingPathComponent(name)
                    try FileManager.default.createDirectory(at: Monitor.coversFolder, withIntermediateDirectories: true)
                    try cover.write(to: url, options: [.atomic])
                } catch {
                    undoStack.append(record)
                    return "Не удалось восстановить обложку. Повторите отмену."
                }
            }
            if let likesPreference { defaults.set(likesPreference, forKey: "nora_likes_removed") }
            playlists.insert(item, at: min(index, playlists.count))
            savePlaylists()
            notifyObservers()
            return "Плейлист восстановлен"
        case let .widgetLayout(before, previousIndex, after):
            guard pages == after else { return "Раскладка уже изменилась" }
            pages = before
            activePageIndex = previousIndex
            savePages()
            onWidgetsChanged?()
            return "Раскладка восстановлена"
        case let .note(id, index):
            let text = noteLibrary.documents.first { $0.id == id }?.text ?? ""
            noteLibrary.restore(id, at: index)
            saveNotes()
            logCommand("Отменено: заметка")
            return "Вернули заметку: " + String(text.prefix(24))
        case let .shop(item, index):
            shopping.insert(item, at: min(index, shopping.count))
            saveShopping()
            logCommand("Отменено: покупка")
            return "Вернули покупку: " + item.name
        case let .todo(item, index, reminder):
            if let reminder { reminders.append(reminder); saveReminders() }
            todos.insert(item, at: min(index, todos.count))
            sortTodos()
            saveTodos()
            logCommand("Отменено: дело")
            return "Вернули дело: " + item.text
        case let .reminder(item, index):
            reminders.insert(item, at: min(index, reminders.count))
            if let id = item.todoID, let task = todos.first(where: { $0.id == id }) {
                syncReminder(for: task, rescheduled: item.weekly == nil && task.due != item.due)
            } else { saveReminders() }
            return "Вернули напоминание: " + item.text
        case let .event(item, index):
            events.insert(item, at: min(index, events.count))
            saveEvents()
            return "Вернули событие: " + item.title
        case let .alarm(item, index):
            alarms.insert(item, at: min(index, alarms.count))
            saveAlarms()
            return "Вернули будильник: " + item.label
        case let .timer(item, index):
            timers.insert(item, at: min(index, timers.count))
            syncTimer(item)
            saveTimers()
            logCommand("Отменено: таймер")
            return "Вернули таймер: " + item.title
        }
    }

    let speaker = AVSpeechSynthesizer()
    /// Проигрыватель для нейроголоса: речь приходит готовым файлом.
    var neuralPlayer: AVAudioPlayer?
    /// Номер текущего ответа: старый синтез не должен перебивать новый.
    var voiceGeneration = 0
    let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))
    var audioEngine: AVAudioEngine?
    /// Новый движок распознавания (macOS 26+): на свежих системах старый
    /// SFSpeechRecognizer часто возвращает пустоту — Нора «не слышала».
    var modernSpeech: AnyObject?
    /// Копия PCM потока для окончательной локальной расшифровки Whisper.
    var whisperRecorder: WhisperSpeech.Recorder?
    /// Ждём финальный результат распознавания после остановки.
    var pendingCompletion = false
    var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    var recognitionTask: SFSpeechRecognitionTask?
    /// Ставился ли тап на микрофон: снимать его можно только если он был.
    var tapInstalled = false
    /// Наблюдатель за сменой аудиовхода — чтобы не копились при перезапусках.
    var configObserver: NSObjectProtocol?

    var isListening = false
    var activeFileSearch: UUID?
    private(set) var voiceHistoryRevision = 0
    var voiceHistory: [VoiceExchange] = Monitor.demoVoiceHistory {
        didSet { voiceHistoryRevision += 1 }
    }

    var voiceHistoryGeneration = UUID()
    var textChatTask: Task<Void, Never>?

    /// Что Нора сказала сама, вне разговора, и когда. На это можно ответить у аватара.
    var remark: (text: String, date: Date)?

    /// Настроение следующей реплики — для интонации голоса (берётся один раз).
    var nextMood: Mood?
    var agentRunning = false
    var agent: NoraAgent?
    var activeAgentRemote = false

    var telegramLocalReply: ((String) -> Void)?
    var telegramLocalDeferred = false

    var heardText = "" {
        didSet {
            if heardText != oldValue {
                lastSpeechActivity = ProcessInfo.processInfo.systemUptime
            }
        }
    }
    /// Куски, которые старый движок уже закрыл. Новый кусок дописывается к ним,
    /// а не заменяет всю фразу — иначе после короткой паузы Нора слышала только хвост.
    var committedHeard = ""
    var autoStopTimer: Timer?

    /// Тишина после последнего слова, после которой фраза считается законченной.
    static let autoStopPause: TimeInterval = SpeechInput.minimumPause
    /// Последний голосовой кадр или изменение распознанного текста.
    var lastSpeechActivity = ProcessInfo.processInfo.systemUptime

    var spokenAnswer = ""
    var voiceStatus = "готова слушать"

    /// Все русские голоса, что есть в системе, лучшие по качеству — первыми.
    /// Список голосов системы — дорогой запрос (80–90 мс): его спрашивали каждую секунду ради подписи
    /// на плитке и перед каждой фразой. Храним 10 минут; система сменила голоса — спрашиваем заново.
    static var voicesCache: (at: Date, list: [AVSpeechSynthesisVoice])?

    /// Ключи читаются один раз и держатся в памяти; после сохранения читаем заново.
    var speechkitCache: [String: String]?

    /// Русские голоса SpeechKit. Нора молодая, поэтому по умолчанию берём молодой
    /// женский голос, а остальные — на выбор: «молодость» и «скромность» на слух
    /// каждый слышит по-своему, и решать это владельцу, а не программе.
    static let cloudVoices: [(name: String, title: String)] = [
        ("dasha", "Даша"),
        ("julia", "Юлия"),
        ("lera", "Лера"),
        ("jane", "Джейн"),
        ("alena", "Алёна"),
    ]

    /// Все известные русские голоса SpeechKit — в том числе мужские,
    /// если владелец захочет другой тембр.
    static let otherCloudVoices = ["marina", "omazh", "amira",
                                   "filipp", "ermil", "zahar", "madirus",
                                   "alexander", "kirill", "anton"]

    static let sileroVoices: [(id: String, title: String, note: String)] = [
        ("xenia", "Ксения", "мягкий и тёплый, похож на живого человека"),
        ("kseniya", "Ксюша", "звонкий и молодой"),
        ("baya", "Бая", "спокойный, чуть ниже"),
    ]

    static let speechRates: [(title: String, value: String)] = [
        ("Спокойно", "slow"), ("Обычно", "medium"), ("Быстрее", "fast"),
    ]

    /// Отвечает голосом. Если путь не сработал, Нора переходит к следующему.
    /// Отвечать без голоса — пока открыто окно «Жесты» и голос там выключен.
    var quietReplies = false

    var speechStartHandler: (() -> Void)?

    /// Уровень сигнала с микрофона: по нему видно, доходит ли звук вообще.
    /// Пишется из аудиопотока, читается в интерфейсе — для индикатора это
    /// безопасно, значение живёт один тик.
    var inputLevel: Double = 0

    var listeningRequestID = UUID()
    var permissionRequestPending = false
    var composerTranscript: ((String) -> Void)?
    /// Явная голосовая сессия. После ответа микрофон включается снова.
    var conversationMode = false

    /// Текущее слушание — фоновое (ждёт «Нора»), а не по кнопке.
    var wakeMode = false
    /// После одного «Нора» следующая фраза — просьба, даже без имени.
    var awaitingCommandUntil = Date.distantPast
    var wakeSupervisor: Timer?
    var wakeCaptureStarted = Date.distantPast

    var wakeBackoffUntil = Date.distantPast

    var lastSpeakRequest = Date.distantPast
    var sawSpeechSinceRequest = true
    var voiceSynthesisPending = false

    var levelNotifyCounter = 0

    var restartCount = 0
    /// Микрофон, который слушаем: если системный вход молчит, переходим
    /// на встроенный и запоминаем это до конца работы приложения.
    var preferredInputDevice: AudioDeviceID?
    var switchedToBuiltIn = false
    /// Сколько кадров подряд микрофон молчит и показывали ли подсказку.
    var quietTicks = 0
    var quietHintShown = false
    /// Новый движок не поддерживает русский на этой системе — второй раз не пробуем.
    var modernSpeechBlocked = false
    /// Последняя ошибка распознавания: показываем причину, а не «не расслышала».
    var lastSpeechError: String?
    /// Ждём финальный текст старого движка после остановки.
    var pendingLegacyCompletion = false
    /// Номер текущей задачи распознавания. Ответ от уже закрытой задачи
    /// не должен затирать фразу и запускать распознавание заново.
    var recognitionGeneration = 0
    var lastTaskRestart = Date.distantPast

    /// Позвать экран, когда что-то изменилось в связи.
    var onMQTTChanged: (() -> Void)?

    let mqtt = MqttClient()

    var mqttStatus = MqttClient.State.off.rawValue
    var mqttReply = ""
    var mqttLog: [String] = []

}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

