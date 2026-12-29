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
    private(set) var nowPlayingQueries = 0
    private(set) var downloadMBs: Double = 0
    private(set) var uploadMBs: Double = 0
    private(set) var tickCount = 0

    private(set) var model = "—"
    private(set) var osVersion = "—"
    private(set) var hostName = "—"
    private(set) var localIP = "—"
    private(set) var uptimeText = "—"

    private var observers: [(Monitor) -> Void] = []
    private var timer: Timer?

    // MARK: - Настройки (UserDefaults)

    private let defaults = UserDefaults.standard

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

    private(set) var trackAlbum = ""
    var canSeekLyrics: Bool {
        trackDuration.isFinite && trackDuration > 1 && (player != nil || externalSource != nil || remoteTrackPath != nil)
    }

    private(set) var trackTitle = ""
    private(set) var trackArtist = ""
    private(set) var trackDuration: Double = 0
    private(set) var trackPosition: Double = 0
    private(set) var isPlaying = false
    /// Обложка текущего трека (artwork файла), если удалось извлечь.
    private(set) var trackArtwork: NSImage?

    /// Настоящий звук: файл, открытый пользователем.
    private var player: LocalPlayer?
    private(set) var openedFileName: String?
    /// Полный путь открытого файла: нужен, чтобы добавить трек в избранное.
    private var playbackRevision: UInt64 = 0
    private(set) var openedFileURL: URL? { didSet { playbackRevision &+= 1 } }

    /// Очередь плейлиста: пути треков. Если непусто — играем по очереди,
    /// и nextTrack/конец трека переводят на следующий элемент.
    private var playlistQueue: [String] = []
    private var playlistIndex = 0
    /// Имя плейлиста, который сейчас играет (для подписи).
    private(set) var playlistName: String? { didSet { radioActive = false } }
    private var radioActive = false
    private(set) var recentMusic: [String] = []
    private func rememberMusic(_ path: String) {
        recentMusic.removeAll { $0 == path }
        recentMusic.insert(path, at: 0)
        if recentMusic.count > 30 { recentMusic.removeLast() }
    }

    func shuffleUpcoming() {
        guard playlistIndex < playlistQueue.count else { return }
        playlistQueue[playlistIndex...].shuffle()
        notifyObservers()
    }

    func importMatched(_ tracks: [PlaylistTrack]) -> String {
        let id = UUID().uuidString
        playlists.insert(Playlist(id: id, name: "Из списка", tracks: tracks), at: 0)
        savePlaylists()
        notifyObservers()
        return id
    }

    /// Следующий трек сервиса начать переходом поверх затихающего.
    private var crossfadeNext = false

    /// Трек сервиса (Яндекс Музыка, Spotify, SoundCloud), который играет в Норе через их плеер.
    private(set) var remoteTrackPath: String? { didSet { playbackRevision &+= 1 } }
    private var playingLink: String?

    /// Откуда то, что сейчас играет: Music/Spotify, сервис в Норе или файл; nil — ничего не открыто.
    var nowPlayingSource: String? {
        externalSource
            ?? remoteTrackPath.map { MusicImport.service(for: playingLink ?? $0)?.title ?? "Музыка" }
            ?? (openedFileName != nil ? "Файл" : nil)
    }

    var lyricsPlaybackPosition: TimeInterval {
        if externalSource == nil, remoteTrackPath == nil, let player { return player.currentTime }
        return trackPosition
    }

    /// Внешний плеер (Music или Spotify), если он сейчас играет сам.
    private(set) var externalSource: String?
    /// Когда внешний плеер в последний раз ответил «играет»: без свежего ответа
    /// время не считаем — вдруг его уже поставили на паузу.
    private var externalSeenAt = Date.distantPast

    // MARK: - Статистика прослушивания

    /// Сколько слушали исполнителей: день «2026-10-28» → исполнитель → секунды.
    private(set) var listeningLog: [String: [String: Double]] = [:]
    /// То же по песням: день → «Название — Исполнитель» → секунды.
    private(set) var trackListeningLog: [String: [String: Double]] = [:]
    /// Растёт с каждой учтённой секундой — экран статистики знает, когда обновиться.
    private(set) var listeningRevision = 0
    /// Когда время прослушивания учитывалось в последний раз.
    private var listenStamp: Date?
    /// Накопленные, но ещё не сохранённые секунды.
    private var listenUnsaved: Double = 0

    // MARK: - Жизненный цикл

    private let quietSettings = QuietModeSettings(defaults: .standard) {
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

    // MARK: - Звук

    var volume: Double { max(0, nora_audio_volume()) }
    var isMuted: Bool { nora_audio_muted() == 1 }

    @discardableResult
    func setVolume(_ value: Double) -> Bool {
        nora_audio_set_volume(value) == 0
    }

    @discardableResult
    func setMuted(_ muted: Bool) -> Bool {
        nora_audio_set_muted(muted ? 1 : 0) == 0
    }

    var musicVolume: Double { defaults.object(forKey: "nora_music_player_volume") as? Double ?? 1 }
    var isMusicMuted: Bool { defaults.bool(forKey: "nora_music_player_muted") }

    private var musicSleepGain: Double = 1
    private var musicPlaybackGain: Double { isMusicMuted ? 0 : musicVolume * musicSleepGain }

    func setMusicVolume(_ value: Double) {
        guard value.isFinite else { return }
        defaults.set(min(max(value, 0), 1), forKey: "nora_music_player_volume")
        applyMusicGain()
    }

    func setMusicMuted(_ muted: Bool) {
        defaults.set(muted, forKey: "nora_music_player_muted")
        applyMusicGain()
    }

    private func applyMusicGain() {
        player?.volume = Float(musicPlaybackGain)
        if remoteTrackPath != nil { ServicePlayer.shared.setPlaybackGain(musicPlaybackGain) }
    }

    // MARK: - Плеер

    /// Плейлист: название, треки, закреплён ли и цвет обложки (RGB hex).
    struct Playlist: Codable {
        var id: String
        var name: String
        var tracks: [PlaylistTrack]
        /// Закреплённый плейлист показывается вверху списка.
        var isPinned: Bool = false
        /// Цвет обложки (RRGGBB). Пусто — акцентный градиент по умолчанию.
        var artHex: String = ""
        /// Своя картинка обложки: имя файла в папке обложек. Важнее цвета.
        var artImage: String?
        var remoteCover: String?
        var hiddenRemoteArt: Bool?

        var coverLinks: [String] {
            guard hiddenRemoteArt != true, artHex.isEmpty, artImage == nil else { return [] }
            if let remoteCover { return [remoteCover] }
            var links = [String]()
            for track in tracks.prefix(16) {
                guard let link = track.coverURL, !links.contains(link) else { continue }
                links.append(link)
                if links.count == 4 { break }
            }
            return links.count == 4 ? links : Array(links.prefix(1))
        }
        /// Ссылка на плейлист в Яндекс Музыке, Spotify или SoundCloud, из которого он импортирован.
        var source: String?
        var syncedAt: Date?
        /// Своё описание плейлиста — под названием.
        var note: String?
        /// Название дал человек: обновление из сервиса его не перезаписывает.
        var renamed: Bool?

        /// Импортирован из сервиса (а не собран из файлов).
        var isImported: Bool { source != nil }
        var service: MusicService? { source.flatMap(MusicImport.service(for:)) }
    }

    struct PlaylistTrack: Codable, Equatable {
        var path: String
        var displayName: String
        /// «Мне нравится» и «Мне не нравится» прямо в плейлисте.
        var liked: Bool = false
        var disliked: Bool = false
        /// Исполнитель и длительность из тегов файла (для строки как в сервисах).
        var artist: String?
        var duration: Double?
        /// Исходная ссылка остаётся ключом для синхронизации, очереди и отметок.
        var coverURL: String?
        var explicit: Bool?
        var unavailable: Bool?
        var alternate: MusicVersion?
        var preferOriginal: Bool?
        var album: String?

        var versionQuery: MusicVersion.Query {
            MusicVersion.Query(title:displayName,artist:artist ?? "",seconds:duration ?? 0)
        }

        var explicitPlayback: MusicVersion? {
            guard isRemote, preferOriginal != true, explicit != true, let alternate,
                  alternate.source == .yandex, alternate.matches(versionQuery) else { return nil }
            return alternate
        }

        var skipInQueue: Bool { disliked || (unavailable == true && explicitPlayback == nil) }

        init(path: String, displayName: String, liked: Bool = false, disliked: Bool = false,
             artist: String? = nil, duration: Double? = nil, coverURL: String? = nil, album: String? = nil) {
            self.album = album
            self.path = path
            self.displayName = displayName
            self.liked = liked
            self.disliked = disliked
            self.artist = artist
            self.duration = duration
            self.coverURL = coverURL
        }

        /// Трек из сервиса (Яндекс Музыка, Spotify, SoundCloud): вместо пути к файлу — ссылка.
        var isRemote: Bool { path.hasPrefix("http") }

        /// Старые сохранения не знают этих полей — читаем их как «нет».
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            path = try container.decode(String.self, forKey: .path)
            displayName = try container.decode(String.self, forKey: .displayName)
            liked = try container.decodeIfPresent(Bool.self, forKey: .liked) ?? false
            disliked = try container.decodeIfPresent(Bool.self, forKey: .disliked) ?? false
            artist = try container.decodeIfPresent(String.self, forKey: .artist)
            duration = try container.decodeIfPresent(Double.self, forKey: .duration)
            coverURL = try container.decodeIfPresent(String.self, forKey: .coverURL)
            explicit = try container.decodeIfPresent(Bool.self, forKey: .explicit)
            unavailable = try container.decodeIfPresent(Bool.self, forKey: .unavailable)
            preferOriginal = try container.decodeIfPresent(Bool.self, forKey: .preferOriginal)
            if let stored = try? container.decode(MusicVersion.self, forKey:.alternate), stored.matches(versionQuery) {
                alternate = stored
            }
        }
    }

    /// Все плейлисты, сохранённые пользователем.
    private(set) var playlistRevision: UInt64 = 0
    private(set) var playlists: [Playlist] = [] {
        didSet { playlistRevision &+= 1 }
    }

    func loadPlaylists() {
        /* Служебно: NORA_MUSIC_DEMO=1 — примерные плейлисты для снимков экрана.
           Только в памяти: пока их не трогают, на диск ничего не пишется. */
        if Monitor.isDemo {
            func t(_ name: String, _ artist: String, _ sec: Double, liked: Bool = false,
                   disliked: Bool = false) -> PlaylistTrack {
                PlaylistTrack(path: "/tmp/nora-demo/\(name).mp3", displayName: name,
                              liked: liked, disliked: disliked, artist: artist, duration: sec)
            }
            playlists = [
                Playlist(id: "nora-likes", name: Monitor.likesPlaylistName, tracks: [
                    t("Северное сияние", "Лёгкий ветер", 214, liked: true),
                    t("Ночной город", "Огни", 187, liked: true),
                    t("Тёплый дождь", "Лёгкий ветер", 243, liked: true),
                    t("Дорога домой", "Маяк", 199, liked: true),
                    t("Старый двор", "Огни", 176, disliked: true),
                    t("Полёт", "Высота", 265, liked: true),
                ], isPinned: true, artHex: Monitor.likesDefaultArtHex),
                Playlist(id: "demo-run", name: "Тренировка", tracks: [
                    t("Пульс", "Высота", 201), t("Быстрее", "Маяк", 189),
                ], artHex: "2BB673"),
                Playlist(id: "demo-focus", name: "Для работы", tracks: [
                    t("Тишина", "Лёгкий ветер", 300),
                ], artHex: "3E7BFA"),
            ]
            // Служебно: NORA_DEMO_COVER=<картинка> — обложка «Тренировки» для снимков.
            if let cover = ProcessInfo.processInfo.environment["NORA_DEMO_COVER"] {
                setPlaylistCover(imageAt: URL(fileURLWithPath: cover), at: 1)
            }
            return
        }
        guard let data = defaults.data(forKey: "nora_playlists"),
              let list = try? JSONDecoder().decode([Playlist].self, from: data) else {
            playlists = []
            return
        }
        playlists = list
        repairDuplicateLocalLikesIDs()
        // Свой «Мне нравится» удалили — при запуске не возвращаем; появится снова с первым лайком.
        if !defaults.bool(forKey: "nora_likes_removed") { ensureLikesPlaylist() }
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
    private static let localLikesID = "nora-likes"

    private func ensureLikesPlaylist() {
        defaults.set(false, forKey: "nora_likes_removed")
        guard !playlists.contains(where: { $0.id == Self.localLikesID && !$0.isImported }),
              !playlists.contains(where: { $0.name == Self.likesPlaylistName && !$0.isImported }) else { return }
        playlists.insert(Playlist(id: Self.localLikesID,
                                  name: Monitor.likesPlaylistName,
                                  tracks: [],
                                  isPinned: true,
                                  artHex: Monitor.likesDefaultArtHex), at: 0)
        savePlaylists()
    }

    private func repairDuplicateLocalLikesIDs() {
        let duplicates = playlists.indices.filter { playlists[$0].id == Self.localLikesID }
        guard duplicates.count > 1, let canonical = duplicates.first(where: {
            !playlists[$0].isImported && playlists[$0].name == Self.likesPlaylistName
        }) ?? duplicates.first else { return }
        // Preserve the tracks, cover and title of both preexisting lists.
        for index in duplicates where index != canonical { playlists[index].id = UUID().uuidString }
        savePlaylists()
    }

    let playlistWrites = MusicPlaylistWrites()
    private var musicImportEpoch = UUID()

    private func savePlaylists() {
        guard !Monitor.isDemo else { return }
        let library = playlists
        playlistWrites.submit { [defaults] in
            if let data = try? JSONEncoder().encode(library) {
                defaults.set(data,forKey:"nora_playlists")
            }
        }
    }

    func prepareForMusicRemoval() {
        musicImportEpoch = UUID()
        playlistWrites.flush()
    }

    // MARK: - Импорт музыки

    /// A profile may contain several playlists. Report every successfully installed
    /// ID so an explicitly requested edition lookup includes all of them.
    func importMusic(_ link: String, progress: ((Int,Int) -> Void)? = nil,
                     completion: @escaping (Result<(id:String,note:String?,ids:[String]),Error>) -> Void) {
        let epoch = musicImportEpoch
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            do {
                let (fetched,total) = try MusicImportPlan.fetch(link) { done,total in
                    DispatchQueue.main.async { progress?(done,total) }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.prepareMusic(fetched,total:total,epoch:epoch,completion:completion)
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func prepareMusic(_ fetched: [MusicImportPlan.Fetched], total: Int, epoch: UUID,
                              completion: @escaping (Result<(id:String,note:String?,ids:[String]),Error>) -> Void) {
        guard musicImportEpoch == epoch else { completion(.failure(CancellationError())); return }
        let library = playlists, revision = playlistRevision
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let plans = MusicImportPlan.prepare(fetched,library:library)
            DispatchQueue.main.async {
                guard let self, self.musicImportEpoch == epoch, let first = plans.first else {
                    completion(.failure(CancellationError()))
                    return
                }
                // A like, title edit or edition choice may have arrived while preparing.
                // Rebase on the new library, without fetching a second time.
                guard revision == self.playlistRevision else {
                    self.prepareMusic(fetched,total:total,epoch:epoch,completion:completion)
                    return
                }
                var updated = self.playlists
                var positions = [String:Int]()
                for (i,p) in updated.enumerated() { positions[p.id] = i }
                var new = [Playlist]()
                for plan in plans {
                    if let i = positions[plan.list.id] { updated[i] = plan.list }
                    else { new.append(plan.list) }
                }
                updated.insert(contentsOf:new,at:updated.firstIndex { !$0.isPinned } ?? updated.count)
                self.playlists = updated
                self.savePlaylists()
                let ids = plans.map { $0.list.id }
                let service = first.list.service?.title ?? "Музыка"
                let note = total > 1 ? "Добавлено плейлистов \(ids.count) из \(total)" : first.note
                self.logCommand("\(service): импорт «\(first.list.name)»" + (total > 1 ? ", плейлистов \(ids.count)" : ""))
                completion(.success((first.list.id,note,ids)))
            }
        }
    }

    func importVK(_ remote: VKMusic.Playlist, from source: String, completion: @escaping (String?) -> Void) {
        guard let link = VKMusic.canonical(source), !remote.tracks.isEmpty else { completion(nil); return }
        let epoch = musicImportEpoch
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let item = MusicImportPlan.Fetched(link:link,remote:MusicImport.importedVK(remote))
            DispatchQueue.main.async {
                self?.prepareMusic([item],total:1,epoch:epoch) { result in completion(try? result.get().id) }
            }
        }
    }

    /// Reject stale lookup results and update duplicate entries together. Save one batch at a time.
    @discardableResult
    func applyVersions(_ matches: [String:MusicVersion], manually: Bool = false) -> Int {
        guard !matches.isEmpty else { return 0 }
        var changed = Set<String>()
        for p in playlists.indices {
            let entries = playlists[p].tracks
            var edits = [(Int,PlaylistTrack)]()
            for (i,track) in entries.enumerated() {
                guard let choice = matches[track.path], track.isRemote, track.explicit != true,
                      choice.matches(track.versionQuery), choice.link != track.path else { continue }
                var value = track
                if !manually && (value.preferOriginal == true || value.alternate != nil) { continue }
                value.alternate = choice
                value.preferOriginal = nil
                guard value != track else { continue }
                changed.insert(track.path)
                edits.append((i,value))
            }
            if !edits.isEmpty {
                var copy = entries
                for (i,track) in edits { copy[i] = track }
                playlists[p].tracks = copy
            }
        }
        if !changed.isEmpty { savePlaylists() }
        return changed.count
    }

    func chooseOriginal(path: String, preferred: Bool) {
        for p in playlists.indices {
            for i in playlists[p].tracks.indices where playlists[p].tracks[i].path == path {
                playlists[p].tracks[i].preferOriginal = preferred
            }
        }
        savePlaylists()
    }

    /// Новое название и описание плейлиста (пустое описание — убрать).
    func editPlaylist(_ id: String, name: String, note: String) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty, clean != playlists[index].name {
            playlists[index].name = clean
            playlists[index].renamed = true
        }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        playlists[index].note = text.isEmpty ? nil : text
        savePlaylists()
    }

    /// Создаёт плейлист с заданным названием. Дубли id не создаём.
    @discardableResult
    func addPlaylist(name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "Введите название плейлиста." }
        playlists.insert(Playlist(id: UUID().uuidString, name: clean, tracks: []), at: 0)
        savePlaylists()
        logCommand("Плейлист: создан «\(clean)»")
        return "Плейлист «\(clean)» создан."
    }

    /// Исполнитель и длительность из тегов аудиофайла.
    static func trackMetadata(_ url: URL) -> (artist: String?, duration: Double?, album: String?) {
        let asset = AVURLAsset(url: url)
        var artist: String?
        var duration: Double?
        var album: String?
        for item in asset.commonMetadata {
            if item.commonKey == .commonKeyAlbumName { album = item.stringValue }
            if item.commonKey == .commonKeyArtist, let v = item.value as? String {
                artist = v
            }
        }
        let seconds = CMTimeGetSeconds(asset.duration)
        if seconds.isFinite, seconds > 0 { duration = seconds }
        return (artist, duration, album)
    }

    /// Добавляет трек (файл) в плейлист по индексу.
    @discardableResult
    func addTrack(_ url: URL, toPlaylist index: Int, title: String? = nil, artist: String? = nil) -> String {
        guard playlists.indices.contains(index) else { return "Плейлист не найден." }
        guard !playlists[index].tracks.contains(where: { $0.path == url.path }) else { return "Трек уже есть в плейлисте." }
        let name = title ?? url.deletingPathExtension().lastPathComponent
        let meta = Monitor.trackMetadata(url)
        playlists[index].tracks.append(PlaylistTrack(path: url.path, displayName: name,
                                                     artist: artist ?? meta.artist, duration: meta.duration, album: meta.album))
        savePlaylists()
        logCommand("Плейлист: трек +\(name)")
        return "Добавлен трек: \(name)"
    }

    @discardableResult
    func appendAlbum(_ tracks: [PlaylistTrack], to id: String) -> String {
        guard !AppLock.shared.isLocked,
              let index = playlists.firstIndex(where: { $0.id == id && !$0.isImported })
        else { return "Плейлист недоступен." }
        let fresh = MusicImportPlan.newTracks(tracks, in: playlists[index])
        guard !fresh.isEmpty else { return "Все треки уже в плейлисте." }
        playlists[index].tracks.append(contentsOf: fresh)
        savePlaylists()
        notifyObservers()
        return "Добавлено в «\(playlists[index].name)» · \(fresh.count)"
    }

    func copyTrackToPlaylist(_ track: PlaylistTrack, at index: Int) -> String {
        guard playlists.indices.contains(index), !playlists[index].isImported else { return "Выберите свой плейлист." }
        guard !playlists[index].tracks.contains(where: { $0.path == track.path }) else { return "Трек уже есть в плейлисте." }
        playlists[index].tracks.append(track)
        savePlaylists()
        return "Добавлен трек: \(track.displayName)"
    }

    /// Ищет трек «Мне нравится» по пути файла.
    private func likesIndex() -> Int? {
        playlists.firstIndex { $0.id == Self.localLikesID && !$0.isImported }
            ?? playlists.firstIndex { $0.name == Self.likesPlaylistName && !$0.isImported }
            ?? playlists.firstIndex { $0.name == Monitor.likesPlaylistName }
    }

    /// Добавляет текущий трек в «Мне нравится». Внешние плееры (Music, Spotify)
    /// не отдают файл, поэтому для них честно говорим, что добавить нечего.
    @discardableResult
    func addCurrentToLikes() -> String {
        guard let path = openedFileURL?.path else {
            return "Этот трек играет другой плеер, файл добавить нельзя."
        }
        ensureLikesPlaylist()
        guard let index = likesIndex() else { return "Плейлист «\(Monitor.likesPlaylistName)» не найден." }
        if playlists[index].tracks.contains(where: { $0.path == path }) {
            return "Трек уже в «\(Monitor.likesPlaylistName)»."
        }
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        playlists[index].tracks.append(PlaylistTrack(path: path, displayName: name, liked: true))
        savePlaylists()
        logCommand("Музыка: в избранное +" + name)
        return "Добавлено в «\(Monitor.likesPlaylistName)»: \(name)"
    }

    /// «Мне нравится» из плеера: текущий файл попадает в избранное.
    @discardableResult
    func markCurrentLiked() -> String {
        guard let path = openedFileURL?.path else {
            return "Этот трек играет другой плеер, отметить его нельзя."
        }
        ensureLikesPlaylist()
        guard let index = likesIndex() else { return "Плейлист «\(Monitor.likesPlaylistName)» не найден." }
        if let trackIndex = playlists[index].tracks.firstIndex(where: { $0.path == path }) {
            playlists[index].tracks[trackIndex].liked = true
            playlists[index].tracks[trackIndex].disliked = false
            savePlaylists()
            return "Снова в «\(Monitor.likesPlaylistName)»."
        }
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        playlists[index].tracks.append(PlaylistTrack(path: path, displayName: name, liked: true))
        savePlaylists()
        logCommand("Музыка: в избранное +" + name)
        return "Добавлено в «\(Monitor.likesPlaylistName)»: \(name)"
    }

    /// «Мне не нравится»: трек гаснет в плейлистах и теряет обложку.
    @discardableResult
    func markCurrentDisliked() -> String {
        guard let path = openedFileURL?.path else {
            return "Этот трек играет другой плеер, отметить его нельзя."
        }
        var found = false
        for (playlistIndex, playlist) in playlists.enumerated() {
            for (trackIndex, track) in playlist.tracks.enumerated() where track.path == path {
                playlists[playlistIndex].tracks[trackIndex].disliked = true
                playlists[playlistIndex].tracks[trackIndex].liked = false
                found = true
            }
        }
        if !found, let index = likesIndex() {
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            playlists[index].tracks.append(PlaylistTrack(path: path, displayName: name, disliked: true))
            found = true
        }
        savePlaylists()
        return found ? "Трек скрыт в плейлистах" : "Не нашла трек в плейлистах"
    }

    /// Переключает «нравится» у трека плейлиста.
    func toggleLiked(playlist: Int, track: Int) {
        guard playlists.indices.contains(playlist),
              playlists[playlist].tracks.indices.contains(track) else { return }
        playlists[playlist].tracks[track].liked.toggle()
        if playlists[playlist].tracks[track].liked {
            playlists[playlist].tracks[track].disliked = false
        }
        savePlaylists()
    }

    /// «Нравится» по пути файла: сердечко одинаково во всех плейлистах,
    /// а сам трек появляется в «Мне нравится» (сверху) или уходит оттуда.
    @discardableResult
    func setTrackLiked(path: String, _ liked: Bool) -> String {
        ensureLikesPlaylist()
        var source: PlaylistTrack?
        for p in playlists.indices {
            for t in playlists[p].tracks.indices where playlists[p].tracks[t].path == path {
                playlists[p].tracks[t].liked = liked
                if liked { playlists[p].tracks[t].disliked = false }
                if source == nil { source = playlists[p].tracks[t] }
            }
        }
        let name = source?.displayName
            ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        if let index = likesIndex() {
            if liked, !playlists[index].tracks.contains(where: { $0.path == path }) {
                var copy = source ?? PlaylistTrack(path: path, displayName: name)
                copy.liked = true
                copy.disliked = false
                playlists[index].tracks.insert(copy, at: 0)
            } else if !liked {
                playlists[index].tracks.removeAll { $0.path == path }
            }
        }
        savePlaylists()
        logCommand("Музыка: " + (liked ? "нравится " : "не в избранном ") + name)
        return liked ? "Добавлено в «\(Monitor.likesPlaylistName)»: \(name)"
                     : "Убрано из «\(Monitor.likesPlaylistName)»: \(name)"
    }

    /// Отмечен ли трек сердечком.
    func isTrackLiked(path: String) -> Bool {
        playlists.contains { $0.tracks.contains { $0.path == path && $0.liked } }
    }

    /// One preference for every copy of a song. Skipping is reversible and
    /// leaves the files, links and each playlist's order intact.
    func toggleCurrentDislike() -> String {
        guard let path = currentTrackPath, externalSource == nil else {
            return "Для этого трека отметки недоступны."
        }
        let hidden = !playlists.contains { $0.tracks.contains { $0.path == path && $0.disliked } }
        var found = false
        for p in playlists.indices {
            for i in playlists[p].tracks.indices where playlists[p].tracks[i].path == path {
                found = true
                playlists[p].tracks[i].disliked = hidden
                if hidden { playlists[p].tracks[i].liked = false }
            }
        }
        guard found else { return markCurrentDisliked() }
        savePlaylists()
        return hidden ? "Буду пропускать этот трек в подборках." : "Вернула трек в подборки."
    }

    /// Переключает «не нравится»: трек остаётся в списке, но гаснет и теряет обложку.
    func toggleDisliked(playlist: Int, track: Int) {
        guard playlists.indices.contains(playlist),
              playlists[playlist].tracks.indices.contains(track) else { return }
        playlists[playlist].tracks[track].disliked.toggle()
        if playlists[playlist].tracks[track].disliked {
            playlists[playlist].tracks[track].liked = false
        }
        savePlaylists()
    }

    // MARK: - Повтор трека

    /// Выключен / повторять один трек / повторять всё.
    enum RepeatMode: String {
        case off, one, all

        var title: String {
            switch self {
            case .off: return "Повтор выключен"
            case .one: return "Повторять трек"
            case .all: return "Повторять всё"
            }
        }

        var symbol: String {
            switch self {
            case .off, .all: return "repeat"
            case .one: return "repeat.1"
            }
        }
    }

    var repeatMode: RepeatMode {
        get { RepeatMode(rawValue: defaults.string(forKey: "nora_repeat_mode") ?? "off") ?? .off }
        set {
            defaults.set(newValue.rawValue, forKey: "nora_repeat_mode")
            applyRepeatToExternal(newValue)
        }
    }

    /// Переключает по кругу: выкл → трек → всё → выкл.
    @discardableResult
    func cycleRepeat() -> String {
        switch repeatMode {
        case .off: repeatMode = .one
        case .one: repeatMode = .all
        case .all: repeatMode = .off
        }
        return repeatMode.title
    }

    private func applyRepeatToExternal(_ mode: RepeatMode) {
        guard let external = externalSource else { return }
        if external == "Music" {
            let value = mode == .off ? "off" : (mode == .one ? "one" : "all")
            runAppleScript("tell application \"Music\" to set song repeat to \(value)")
        } else if external == "Spotify" {
            runAppleScript("tell application \"Spotify\" to set repeating to \(mode == .all ? "true" : "false")")
            runAppleScript("tell application \"Spotify\" to set repeating track to \(mode == .one ? "true" : "false")")
        }
    }

    /// Дошёл конец трека, который играет сама Нора.
    private func handleLocalTrackFinished() {
        switch repeatMode {
        case .one:
            replayCurrentFile()
        case .all:
            if !playlistQueue.isEmpty {
                _ = advanceInQueue()
            } else {
                replayCurrentFile()
            }
        case .off:
            // Очередь без повтора доигрывается до конца: в ней могут быть треки «играть следующим».
            if !playlistQueue.isEmpty, radioActive || playlistIndex < playlistQueue.count {
                _ = advanceInQueue()
            } else {
                isPlaying = false
                trackPosition = 0
            }
        }
    }

    // MARK: - Треки сервисов в Норе

    /// Включает трек сервиса через его официальный плеер внутри Норы.
    private func playRemote(_ path: String, original: Bool = false) -> String {
        prepareMediaKeys()
        let track = playlists.lazy.flatMap(\.tracks).first { $0.path == path }
        let blend = crossfadeNext
        crossfadeNext = false
        let service = ServicePlayer.shared
        service.setPlaybackGain(musicPlaybackGain)
        let edition = original ? nil : track?.explicitPlayback
        let actualLink = edition?.link ?? path
        guard service.play(actualLink, duration: edition?.seconds ?? track?.duration ?? 0, crossfade: blend) else {
            // VK открывает свою страницу в Норе и сам запрашивает доступ к аудио.
            if MusicImport.service(for:path) == .vk {
                stopRemote()
                player?.pause()
                if player != nil { isPlaying = false }
                DispatchQueue.main.async { VKMusicPanel.show(path) }
                return "Открываю в VK Музыке · \(track?.displayName ?? "трек")"
            }
            MusicImport.service(for: path)?.open(path)
            return "Открываю: \(track?.displayName ?? path)"
        }
        player?.stop()
        player = nil
        openedFileName = nil
        openedFileURL = nil
        externalSource = nil
        remoteTrackPath = path
        service.onStarted = { [weak self] in
            guard let self, self.remoteTrackPath == path else { return }
            self.rememberMusic(path)
        }
        playingLink = actualLink
        trackAlbum = ""
        trackTitle = edition?.title ?? track?.displayName ?? "Трек"
        trackArtist = edition?.artist ?? track?.artist ?? MusicImport.service(for:path)?.title ?? ""
        trackDuration = max(edition?.seconds ?? track?.duration ?? 0, 1)
        trackPosition = 0
        isPlaying = true
        trackArtwork = nil
        if let cover = track?.coverURL {
            // Сначала маленькая из кэша — сразу, потом та же обложка в 1000×1000 для плеера и большой обложки.
            YandexMusic.loadCover(cover) { [weak self] image in
                guard let self, self.remoteTrackPath == path, self.trackArtwork == nil else { return }
                self.trackArtwork = image
                self.notifyObservers()
            }
            if let big = YandexMusic.bigCover(cover) {
                YandexMusic.loadCover(big) { [weak self] image in
                    guard let self, self.remoteTrackPath == path, let image else { return }
                    self.trackArtwork = image
                    self.notifyObservers()
                }
            }
        }
        service.onState = { [weak self] playing, position, length in
            guard let self, self.remoteTrackPath == path else { return }
            self.isPlaying = playing
            // Длина и время — прямо у плеера, а не из плейлиста: полоса идёт ровно со звуком.
            if let length { self.trackDuration = length }
            if let position { self.trackPosition = min(position, self.trackDuration) }
        }
        service.onPreview = { [weak self] length in
            guard let self, self.remoteTrackPath == path else { return }
            self.toast("Без входа Яндекс даёт только \(Int(length)) секунд трека. Войдите: «Музыка» → источники → «Войти в Яндекс Музыка»")
        }
        service.onEnded = { [weak self] in
            guard let self, self.remoteTrackPath == path else { return }
            self.remoteTrackFinished()
        }
        // Как в Spotify: следующий трек плавно входит, пока этот затихает.
        service.onNearEnd = { [weak self] in
            guard let self, self.remoteTrackPath == path, self.repeatMode != .one,
                  !self.playlistQueue.isEmpty, self.repeatMode == .all || self.playlistIndex < self.playlistQueue.count
            else { return }
            let next = self.playlistQueue[self.playlistIndex < self.playlistQueue.count ? self.playlistIndex : 0]
            guard next.hasPrefix("http") else { return }
            self.crossfadeNext = true
            _ = self.advanceInQueue()
        }
        service.onFailed = { [weak self] in
            guard let self, self.remoteTrackPath == path else { return }
            self.remoteTrackPath = nil
            self.playingLink = nil
            self.isPlaying = false
            guard !AppLock.shared.isLocked else { return }
            if edition != nil {
                self.toast("Версия Explicit недоступна. Пробую исходную запись.")
                _ = self.playRemote(path,original:true)
                return
            }
            if let track, let local = MusicImportPlan.replacement(track,in:self.playlists),
               FileManager.default.isReadableFile(atPath:local.path) {
                let revision = self.playlistRevision, playback = self.playbackRevision
                let dialog = NSAlert()
                dialog.messageText = "Сервис недоступен. Включить файл с Mac?"
                dialog.informativeText = MusicImport.textList([local]) + "\n" + local.path
                dialog.addButton(withTitle:"Играть локально")
                dialog.addButton(withTitle:"Открыть сервис")
                dialog.addButton(withTitle:"Отмена")
                let answer = dialog.runModal()
                guard !AppLock.shared.isLocked, self.currentTrackPath == nil,
                      self.playlistRevision == revision, self.playbackRevision == playback,
                      answer == .alertFirstButtonReturn || answer == .alertSecondButtonReturn else { return }
                if answer == .alertFirstButtonReturn {
                    self.toast("Файл с Mac · " + self.playFile(at:URL(fileURLWithPath:local.path)))
                    return
                }
            }
            self.toast("Трек не заиграл в Норе. Открываю страницу сервиса.")
            MusicImport.service(for: path)?.open(path)
        }
        logCommand("Плеер: \(trackArtist) — \(trackTitle)")
        return "Играет: \(trackTitle)"
    }

    private func remoteTrackFinished() {
        switch repeatMode {
        case .one:
            if let path = remoteTrackPath { _ = playRemote(path) }
        case .all, .off:
            // Плейлист из сервиса идёт дальше по очереди, как в самом сервисе.
            if !playlistQueue.isEmpty, radioActive || repeatMode == .all || playlistIndex < playlistQueue.count {
                _ = advanceInQueue()
            } else {
                isPlaying = false
                trackPosition = 0
            }
        }
    }

    private func stopRemote() {
        guard remoteTrackPath != nil else { return }
        ServicePlayer.shared.stop()
        remoteTrackPath = nil
        playingLink = nil
    }

    private func replayCurrentFile() {
        guard let url = openedFileURL else { return }
        _ = playFile(at: url)
    }

    // MARK: - Эквалайзер (только для файлов, которые играет сама Нора)

    /// Полосы: бас, низ, середина, верх, «воздух». Значения в децибелах.
    var equalizerEnabled: Bool {
        get { defaults.bool(forKey: "nora_eq_enabled") }
        set {
            defaults.set(newValue, forKey: "nora_eq_enabled")
            player?.applyEqualizer(enabled: newValue, gains: equalizerGains)
        }
    }

    var equalizerGains: [Float] {
        let stored = (defaults.array(forKey: "nora_eq_gains") as? [Double]) ?? []
        guard stored.count == LocalPlayer.bandFrequencies.count else {
            return Array(repeating: 0, count: LocalPlayer.bandFrequencies.count)
        }
        return stored.map { Float($0) }
    }

    func setEqualizerGain(band: Int, value: Float) {
        var gains = equalizerGains
        guard gains.indices.contains(band) else { return }
        gains[band] = min(12, max(-12, value))
        defaults.set(gains.map { Double($0) }, forKey: "nora_eq_gains")
        player?.applyEqualizer(enabled: equalizerEnabled || true, gains: gains)
    }

    /// Пресеты эквалайзера: ровно, бас, вокал, тише.
    static let equalizerPresets: [(String, [Float])] = [
        ("Ровно", [0, 0, 0, 0, 0]),
        ("Бас", [7, 4, 0, -1, 0]),
        ("Вокал", [-2, 0, 4, 3, 1]),
        ("Тише", [-3, -2, -1, 0, 0]),
    ]

    func applyEqualizerPreset(_ index: Int) {
        guard Monitor.equalizerPresets.indices.contains(index) else { return }
        let gains = Monitor.equalizerPresets[index].1
        defaults.set(gains.map { Double($0) }, forKey: "nora_eq_gains")
        equalizerEnabled = true
        player?.applyEqualizer(enabled: true, gains: gains)
    }

    /// Перемешивание: у внешних плееров это их собственная настройка.
    var shuffleEnabled: Bool {
        get { defaults.bool(forKey: "nora_player_shuffle") }
        set {
            defaults.set(newValue, forKey: "nora_player_shuffle")
            applyShuffleToExternal(newValue)
        }
    }

    private func applyShuffleToExternal(_ on: Bool) {
        if let external = externalSource {
            let value = on ? "true" : "false"
            runAppleScript("tell application \"\(external)\" to set shuffle enabled to \(value)")
        }
    }

    /// Убирает трек из плейлиста.
    @discardableResult
    func removeTrack(fromPlaylist index: Int, trackIndex: Int, undoable: Bool = false) -> Bool {
        guard playlists.indices.contains(index),
              playlists[index].tracks.indices.contains(trackIndex) else { return false }
        let track = playlists[index].tracks.remove(at: trackIndex)
        savePlaylists()
        if undoable {
            pushUndo(.playlistTrack(id: playlists[index].id, track: track, index: trackIndex, after: playlists[index].tracks))
            toastWithUndo("Трек убран из плейлиста")
        }
        return true
    }

    /// Закрепляет/открепляет плейлист. Закреплённые держатся вверху списка.
    func togglePin(at index: Int) {
        guard playlists.indices.contains(index) else { return }
        playlists[index].isPinned.toggle()
        playlists.sort { ($0.isPinned ? 1 : 0) > ($1.isPinned ? 1 : 0) }
        savePlaylists()
    }

    /// Задаёт цвет обложки плейлиста (RRGGBB). Пустая строка — сброс.
    func setPlaylistArt(_ hex: String, at index: Int) {
        guard playlists.indices.contains(index) else { return }
        playlists[index].artHex = hex
        savePlaylists()
    }

    /// Папка своих обложек плейлистов. В демо-режиме — временная.
    static var coversFolder: URL {
        let base = Monitor.isDemo
            ? FileManager.default.temporaryDirectory.appendingPathComponent("nora-demo")
            : FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Nora")
        return base.appendingPathComponent("covers", isDirectory: true)
    }

    /// Картинка обложки плейлиста, если её задали.
    func coverImage(of playlist: Playlist) -> NSImage? {
        guard let name = playlist.artImage, !name.isEmpty else { return nil }
        return NSImage(contentsOf: Monitor.coversFolder.appendingPathComponent(name))
    }

    /// Ставит картинку обложкой: квадрат из середины, до 600 точек, в JPEG.
    /// Копию держим у себя — исходный файл можно потом удалить или переместить.
    @discardableResult
    func setPlaylistCover(imageAt url: URL, at index: Int, save: Bool = true) -> String {
        guard playlists.indices.contains(index) else { return "Плейлист не найден." }
        guard let source = NSImage(contentsOf: url),
              let rep = source.representations.first, rep.pixelsWide > 0 || source.size.width > 0 else {
            return "Не получилось открыть картинку."
        }
        let pixels = NSSize(width: rep.pixelsWide > 0 ? CGFloat(rep.pixelsWide) : source.size.width,
                            height: rep.pixelsHigh > 0 ? CGFloat(rep.pixelsHigh) : source.size.height)
        let side = min(pixels.width, pixels.height)
        let target = min(600, side)
        let crop = NSRect(x: (pixels.width - side) / 2, y: (pixels.height - side) / 2,
                          width: side, height: side)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(target),
                                            pixelsHigh: Int(target), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return "Не получилось обработать картинку." }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        // Исходник рисуем в пиксельных координатах: так кадр не зависит от DPI файла.
        source.size = pixels
        source.draw(in: NSRect(x: 0, y: 0, width: target, height: target),
                    from: crop, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.88])
        else { return "Не получилось сохранить картинку." }

        let folder = Monitor.coversFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Новое имя каждый раз: экран узнаёт смену обложки по имени файла.
        let name = playlists[index].id + "-" + UUID().uuidString.prefix(8) + ".jpg"
        do {
            try data.write(to: folder.appendingPathComponent(name))
        } catch {
            return "Не получилось сохранить картинку: \(error.localizedDescription)"
        }
        removeCoverFile(playlists[index].artImage)
        playlists[index].artImage = name
        if save { savePlaylists() }
        return "Обложка «\(playlists[index].name)» обновлена"
    }

    /// Убирает свою картинку — обложка снова цветная.
    func clearPlaylistCover(at index: Int) {
        guard playlists.indices.contains(index) else { return }
        removeCoverFile(playlists[index].artImage)
        playlists[index].artImage = nil
        playlists[index].hiddenRemoteArt = true
        savePlaylists()
    }

    private func removeCoverFile(_ name: String?) {
        guard let name, !name.isEmpty else { return }
        try? FileManager.default.removeItem(at: Monitor.coversFolder.appendingPathComponent(name))
    }

    /// Удаляет плейлист целиком.
    @discardableResult
    func removePlaylist(at index: Int, undoable: Bool = false) -> Bool {
        guard playlists.indices.contains(index) else { return false }
        let playlist = playlists[index]
        var cover: Data?
        if undoable, let name = playlist.artImage, name == (name as NSString).lastPathComponent {
            let url = Monitor.coversFolder.appendingPathComponent(name)
            do {
                cover = try Data(contentsOf: url)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                // Older playlists can reference an image that is already missing.
            } catch {
                toast("Не удалось прочитать обложку. Плейлист сохранён.")
                return false
            }
        }
        let likesPreference = (playlist.id == Self.localLikesID || playlist.name == Self.likesPlaylistName) && !playlist.isImported
            ? defaults.bool(forKey: "nora_likes_removed") : nil
        if likesPreference != nil { defaults.set(true, forKey: "nora_likes_removed") }
        if let name = playlist.artImage, name == (name as NSString).lastPathComponent { removeCoverFile(name) }
        playlists.remove(at: index)
        savePlaylists()
        if undoable {
            pushUndo(.playlist(item: playlist, index: index, cover: cover, likesPreference: likesPreference))
            toastWithUndo("Плейлист «\(playlist.name)» удалён")
        }
        return true
    }

    /// Открывает звуковой файл с диска и сразу включает его.
    func openAudioFile() -> String {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.audio]
        panel.message = "Выберите звуковой файл для Норы"
        panel.prompt = "Играть"
        guard panel.runModal() == .OK, let url = panel.url else { return "Файл не выбран." }
        return playFile(at: url)
    }

    /// Жесты наушников Нора ловит сама (MediaKeys): музыка из сервисов звучит внутри
    /// страницы, и система отдаёт команды ей, а не Норе. Без «Мониторинга ввода»
    /// жесты до Норы не доходят — просим доступ один раз и объясняем, что включить.
    private func prepareMediaKeys() {
        guard !MediaKeys.shared.isListening else { return }
        MediaKeys.shared.requestAccess()
        guard !defaults.bool(forKey: "nora_media_keys_hint") else { return }
        defaults.set(true, forKey: "nora_media_keys_hint")
        toast("Чтобы наушники переключали треки, разрешите Норе «Мониторинг ввода» "
              + "в Системных настройках → «Конфиденциальность и безопасность»")
    }

    func playFile(at url: URL) -> String {
        prepareMediaKeys()
        do {
            let fresh = LocalPlayer()
            try fresh.load(url)
            fresh.applyEqualizer(enabled: equalizerEnabled, gains: equalizerGains)
            fresh.volume = Float(musicPlaybackGain)
            fresh.onFinished = { [weak self] in self?.handleLocalTrackFinished() }
            player?.stop()
            player = fresh
            externalSource = nil
            stopRemote()
            openedFileName = url.lastPathComponent
            openedFileURL = url
            trackArtwork = nil
            loadArtwork(for: url)
            trackAlbum = ""
            trackTitle = url.deletingPathExtension().lastPathComponent
            trackArtist = "Файл на этом Mac"
            trackDuration = max(fresh.duration, 1)
            trackPosition = 0
            fresh.play()
            rememberMusic(url.path)
            isPlaying = true
            logCommand("Плеер: открыт файл " + url.lastPathComponent)
            toast("Играет: " + url.lastPathComponent)
            return "Играет: " + url.lastPathComponent
        } catch {
            return "Не удалось открыть файл: \(error.localizedDescription)"
        }
    }

    /// Вытаскивает обложку (artwork) и имя/исполнителя из метаданных файла
    /// в фоне — чтение больших файлов занимает время и не должно вешать UI.
    private func loadArtwork(for url: URL) {
        let asset = AVURLAsset(url: url)
        asset.loadValuesAsynchronously(forKeys: ["commonMetadata"]) { [weak self] in
            var art: NSImage?
            var title: String?
            var artist: String?
            var album: String?
            for item in asset.commonMetadata {
                switch item.commonKey?.rawValue ?? "" {
                case AVMetadataKey.commonKeyArtwork.rawValue:
                    if let data = item.dataValue, let img = NSImage(data: data) { art = img }
                case AVMetadataKey.commonKeyTitle.rawValue:
                    title = item.stringValue
                case AVMetadataKey.commonKeyAlbumName.rawValue:
                    album = item.stringValue
                case AVMetadataKey.commonKeyArtist.rawValue:
                    artist = item.stringValue
                default: break
                }
            }
            DispatchQueue.main.async {
                guard let self, self.openedFileURL == url else { return }
                self.trackAlbum = album ?? ""
                if let art { self.trackArtwork = art }
                if let title, !title.isEmpty { self.trackTitle = title }
                if let artist, !artist.isEmpty { self.trackArtist = artist }
                self.notifyObservers()
            }
        }
    }

    /// Обложка из Music: берём artwork текущего трека через AppleScript.
    /// Best-effort — если приложение не отдаёт данные, остаётся градиент.
    private func loadExternalArtwork() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let script = "tell application \"Music\"\n"
                + "if player state is playing then\n"
                + "return data of artwork 1 of current track\n"
                + "end if\nend tell"
            guard let appleScript = NSAppleScript(source: script) else { return }
            var error: NSDictionary?
            let result = appleScript.executeAndReturnError(&error)
            guard error == nil else { return }
            let data = result.data
            guard !data.isEmpty, let img = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.externalSource == "Music" else { return }
                self.trackArtwork = img
                self.notifyObservers()
            }
        }
    }

    static let playbackDidUpdate = Notification.Name("nora_playbackDidUpdate")
    private func notifyObservers() {
        NotificationCenter.default.post(name: Self.playbackDidUpdate, object: self)
        for observer in observers { observer(self) }
    }

    /// Закрывает открытый файл и возвращает плеер в исходное «ничего не играет».
    func closeAudioFile() {
        player?.stop()
        player = nil
        stopRemote()
        openedFileName = nil
        openedFileURL = nil
        externalSource = nil
        trackAlbum = ""
        trackTitle = ""
        trackArtist = ""
        trackDuration = 0
        trackPosition = 0
        isPlaying = false
        trackArtwork = nil
        logCommand("Плеер: файл закрыт")
    }

    private var moodRequest: UUID?

    func playMood(_ mood: DailyPlan.Mood) {
        let id = UUID()
        moodRequest = id
        let library = playlists
        let revision = playlistRevision
        let snapshot = currentTrackPath
        let heard = Dictionary(uniqueKeysWithValues: ListeningStats.top(listeningLog, period: .month).map { ($0.artist, $0.seconds) })
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var scores: [String: Double] = [:]
            let disliked = Set(library.flatMap { $0.tracks.filter(\.skipInQueue).map(\.path) })
            for list in library {
                for track in list.tracks where !disliked.contains(track.path) {
                    let artist = track.artist ?? ""
                    let score = mood.score(list.name + " " + track.displayName + " " + artist,
                                           liked: track.liked, heard: heard[artist] ?? 0)
                    if score > 0 { scores[track.path] = max(score, scores[track.path] ?? 0) }
                }
            }
            let order = scores.shuffled().sorted { $0.value > $1.value }.prefix(32).map(\.key)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.moodRequest == id, revision == self.playlistRevision,
                      self.currentTrackPath == snapshot, !AppLock.shared.isLocked else { return }
                guard !order.isEmpty else { self.toast("Нет подходящих треков. Добавьте музыку в плейлисты."); return }
                self.playlistQueue = order
                self.playlistIndex = 0
                self.playlistName = mood.rawValue
                self.toast(self.advanceInQueue())
            }
        }
    }

    private func isPersonalAction(_ raw: String) -> Bool {
        guard !RemoteContext.fromTelegram else { return false }
        let text = LocalRequest.body(raw).lowercased()
        return text.hasPrefix("поставь встречу ") || DailyPlan.mood(text) != nil || DailyRoutine.habit(text) != nil
            || ["что я делал сегодня", "что я делала сегодня", "мои привычки", "сколько потратил сегодня",
                "сколько потратила сегодня", "сколько токенов сегодня", "статистика фокуса"].contains(text)
    }

    private func personalAction(_ raw: String) -> String? {
        guard isPersonalAction(raw), !AppLock.shared.isLocked else { return nil }
        let text = LocalRequest.body(raw).lowercased()
        if text.hasPrefix("поставь встречу ") {
            let phrase = String(LocalRequest.body(raw).dropFirst("поставь встречу ".count))
            guard case .scheduled(let event) = ReminderSchedule.parse(phrase, now: Date(), calendar: .current),
                  !event.text.isEmpty, event.weekly == nil else { return "Скажите, например, «поставь встречу завтра в 15 обсуждение проекта»." }
            DispatchQueue.main.async {
                guard !AppLock.shared.isLocked else { return }
                if !AppleEventsCalendar.shared.confirm(event.text, on: event.due, allDay: false, allowLocal: true) {
                    self.addEvent(event.text, on: event.due, allDay: false)
                }
            }
            return AppleEventsCalendar.shared.enabled ? "Проверьте встречу в окне подтверждения." : "Добавляю встречу в календарь Норы."
        }
        if let mood = DailyPlan.mood(text) {
            playMood(mood)
            return "Собираю подборку «\(mood.rawValue)» из медиатеки."
        }
        if let name = DailyRoutine.habit(text) { return DailyRoutine.mark(name) }
        switch text {
        case "мои привычки":
            DispatchQueue.main.async { DailyRoutine.showHabits() }
            return "Открываю привычки за неделю."
        case "что я делал сегодня", "что я делала сегодня":
            DispatchQueue.main.async { DayStory.show() }
            return DailyRoutine.summary(Date())
        case "статистика фокуса": return DailyRoutine.summary(Date())
        default:
            return deferredAnswer(said: raw, placeholder: "Считаю расход за сегодня…") {
                UsageBudget.summary(AIUsageReader.read(), now: Date())
            }
        }
    }

    /// Запускает плейлист по индексу с начала очереди. Сообщает тост поэтому
    /// возвращает строку, как playFile.
    @discardableResult
    func playMusicPage(_ tracks: [PlaylistTrack], name: String) -> String {
        let known = Set(playlists.flatMap { $0.tracks.map(\.path) })
        let paths = tracks.enumerated().compactMap { index, track in
            known.contains(track.path) && (index == 0 || !track.skipInQueue) ? track.path : nil
        }
        guard !paths.isEmpty else { return "Сначала добавьте запись в медиатеку" }
        moodRequest = nil
        radioActive = false
        playlistName = name
        playlistQueue = paths
        playlistIndex = 0
        return advanceInQueue()
    }

    func playPlaylist(at index: Int, startingAt start: Int = 0) -> String {
        moodRequest = nil
        guard playlists.indices.contains(index), !playlists[index].tracks.isEmpty else {
            return "В плейлисте нет треков."
        }
        let tracks = playlists[index].tracks
        // Треки сервисов играют в Норе так же, как файлы: очередь общая (см. advanceInQueue).
        let first = tracks.indices.contains(start) ? start : 0
        // «Не нравится» в очередь не попадают — как в музыкальных сервисах.
        // Трек, выбранный явно, играет всё равно.
        var rest = tracks.indices.filter { $0 != first && !tracks[$0].skipInQueue }
        if shuffleEnabled {
            rest.shuffle()
        } else {
            // Без перемешивания очередь идёт по порядку, начиная с выбранного трека.
            rest = rest.filter { $0 > first } + rest.filter { $0 < first }
        }
        playlistQueue = ([first] + rest).map { tracks[$0].path }
        playlistIndex = 0
        playlistName = playlists[index].name
        return advanceInQueue()
    }

    // MARK: - Мой топ: слушать и плейлисты месяцев

    /// Трек из плейлистов Норы по строке топа «Название — Исполнитель»; nil — такого трека в плейлистах нет
    /// (например, он играл в Music или Spotify).
    func libraryTrack(forTop key: String) -> PlaylistTrack? {
        guard let range = key.range(of: " — ", options: .backwards) else { return nil }
        let title = key[..<range.lowerBound].lowercased(), artist = key[range.upperBound...].lowercased()
        var byTitle: PlaylistTrack?
        for playlist in playlists {
            for track in playlist.tracks where track.displayName.lowercased() == title {
                if (track.artist?.lowercased() ?? artist) == artist { return track }
                if byTitle == nil { byTitle = track }
            }
        }
        return byTitle
    }

    /// Включить топ с выбранной песни: дальше — остальные песни топа, что есть в плейлистах.
    @discardableResult
    func playTop(_ keys: [String], startingAt index: Int) -> String {
        guard !keys.isEmpty else { return "Топ пока пуст." }
        let start = keys.indices.contains(index) ? index : 0
        let picked = keys[start]
        guard let first = libraryTrack(forTop: picked) else {
            // Трека нет в плейлистах — ищем его в Яндекс Музыке.
            let query = picked.replacingOccurrences(of: " — ", with: " ")
            if let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let url = URL(string: "https://music.yandex.ru/search?text=\(encoded)") {
                NSWorkspace.shared.open(url)
            }
            toast("«\(picked)» нет в плейлистах Норы, поэтому я открыла поиск в Яндекс Музыке")
            return "Открываю поиск: \(picked)"
        }
        let after: [String] = Array(keys[(start + 1)...])
        let before: [String] = Array(keys[..<start])
        var order: [String] = [first.path]
        for key in after + before {
            if let path = libraryTrack(forTop: key)?.path, !order.contains(path) { order.append(path) }
        }
        playlistQueue = order
        playlistIndex = 0
        playlistName = "Мой топ"
        return advanceInQueue()
    }

    private static let monthKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    /// Песни месяца «2026-10» по убыванию времени.
    static func monthTop(_ log: [String: [String: Double]], month: String) -> [ListeningEntry] {
        var sums: [String: Double] = [:]
        for (day, songs) in log where day.hasPrefix(month + "-") {
            for (song, seconds) in songs { sums[song, default: 0] += seconds }
        }
        return sums.filter { $0.value >= 30 }.map { ListeningEntry(artist: $0.key, seconds: $0.value) }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.artist < $1.artist }
    }

    /// «Топ · Октябрь 2026» для «2026-10».
    static func monthTitle(_ month: String) -> String {
        guard let date = monthKeyFormatter.date(from: month) else { return "Топ · \(month)" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "LLLL yyyy"
        let name = f.string(from: date)
        return "Топ · " + name.prefix(1).uppercased() + name.dropFirst()
    }

    /// «Топ · 2026» для «2026».
    static func yearTitle(_ year: String) -> String { "Топ · \(year)" }

    /// Пора ли собирать топ периода: месяц или год закончился, или идёт его последний день после 21:00.
    /// Возвращает true и для «вечера последнего дня» — тогда плейлист потом уточняется, когда период закончится.
    static func topIsDue(_ period: String, now: Date, calendar: Calendar = .current) -> (due: Bool, final: Bool) {
        let current = period.count == 4 ? String(monthKeyFormatter.string(from: now).prefix(4))
                                        : monthKeyFormatter.string(from: now)
        if period < current { return (true, true) }
        guard period == current, calendar.component(.hour, from: now) >= 21,
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return (false, false) }
        let lastDay = period.count == 4 ? calendar.component(.year, from: tomorrow) != calendar.component(.year, from: now)
                                        : calendar.component(.month, from: tomorrow) != calendar.component(.month, from: now)
        return (lastDay, false)
    }

    /// Каждый месяц и каждый год — свой плейлист из топа песен: собирается вечером последнего дня (после 21:00)
    /// и уточняется, когда период закончился. Месяц — до 30 треков, год — до 50, только треки из плейлистов Норы.
    func makeMonthlyTopPlaylists(now: Date = Date()) {
        var done = Set(defaults.stringArray(forKey: "nora_month_tops_done") ?? [])
        var drafts = defaults.dictionary(forKey: "nora_month_tops_draft") as? [String: String] ?? [:]
        let months = Set(trackListeningLog.keys.map { String($0.prefix(7)) })
        let years = Set(months.map { String($0.prefix(4)) })
        var made: [String] = []
        var changed = false
        for period in (months.sorted() + years.sorted()) where !done.contains(period) {
            let (due, final) = Self.topIsDue(period, now: now)
            guard due else { continue }
            if !final, drafts[period] != nil { continue }
            let isYear = period.count == 4
            var sums: [String: Double] = [:]
            for (day, songs) in trackListeningLog where day.hasPrefix(period + "-") {
                for (song, seconds) in songs { sums[song, default: 0] += seconds }
            }
            let top = sums.filter { $0.value >= 30 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            var seen = Set<String>()
            let tracks = top.compactMap { libraryTrack(forTop: $0.key) }.filter { seen.insert($0.path).inserted }
                .prefix(isYear ? 50 : 30)
            if final { done.insert(period) }
            let title = isYear ? Self.yearTitle(period) : Self.monthTitle(period)
            if let draftID = drafts[period], let index = playlists.firstIndex(where: { $0.id == draftID }) {
                // Вечерний черновик: дополняем тем, что дослушали до конца периода.
                if !tracks.isEmpty { playlists[index].tracks = Array(tracks) }
                if final { drafts[period] = nil }
                changed = true
                continue
            }
            guard !tracks.isEmpty else { continue }
            var playlist = Playlist(id: UUID().uuidString, name: title, tracks: Array(tracks))
            playlist.artHex = isYear ? "F5A623" : "1DB954"
            playlist.note = isYear ? "Самое слушаемое за \(period) год. Нора собрала сама"
                                   : "Самое слушаемое за \(title.dropFirst(6).lowercased()). Нора собрала сама"
            playlists.insert(playlist, at: 0)
            if !final { drafts[period] = playlist.id }
            made.append(title)
            changed = true
        }
        defaults.set(Array(done), forKey: "nora_month_tops_done")
        defaults.set(drafts, forKey: "nora_month_tops_draft")
        guard changed else { return }
        savePlaylists()
        notifyObservers()
        guard let last = made.last else { return }
        logCommand("Плейлист топа: " + made.joined(separator: ", "))
        toast("Готов плейлист «\(last)». Это самое слушаемое за \(last.dropFirst(6).count == 4 ? "год" : "месяц")")
    }

    /// Путь трека, который сейчас играет сама Нора (для подсветки строки).
    var currentTrackPath: String? { openedFileURL?.path ?? remoteTrackPath }

    /// Переводит очередь на следующий трек. Возвращает строку-сообщение.
    private func advanceInQueue() -> String {
        guard !playlistQueue.isEmpty else { return "Плейлист пуст." }
        if playlistIndex >= playlistQueue.count {
            if radioActive {
                let last = playlistQueue.last
                playlistQueue.shuffle()
                if playlistQueue.first == last, let other = playlistQueue.firstIndex(where: { $0 != last }) {
                    playlistQueue.swapAt(0, other)
                }
            }
            playlistIndex = 0
        }
        let path = playlistQueue[playlistIndex]
        playlistIndex += 1
        return path.hasPrefix("http") ? playRemote(path) : playFile(at: URL(fileURLWithPath: path))
    }

    // MARK: - Волна: бесконечная подборка по треку

    /// Порядок «Волны» от трека-затравки: тот же исполнитель, исполнители, которых слушают в те же дни,
    /// любимые и часто слушаемые песни. Чистая функция — самотест проверяет её без звука.
    static func waveOrder(seedArtist: String?, seedPath: String?, tracks: [PlaylistTrack],
                          artistLog: [String: [String: Double]], songLog: [String: [String: Double]],
                          limit: Int = 60, random: Bool = true) -> [String] {
        let seed = seedArtist?.lowercased() ?? ""
        // С кем слушают вместе: в дни, когда играл исполнитель-затравка.
        // Без затравки («Моя волна») — просто кого вы слушаете больше всего.
        var together: [String: Double] = [:]
        for (_, artists) in artistLog where seed.isEmpty || artists.keys.contains(where: { $0.lowercased() == seed }) {
            for (artist, seconds) in artists where artist.lowercased() != seed { together[artist.lowercased(), default: 0] += seconds }
        }
        let maxTogether = max(together.values.max() ?? 1, 1)
        var songTotals: [String: Double] = [:]
        for (_, songs) in songLog { for (song, seconds) in songs { songTotals[song.lowercased(), default: 0] += seconds } }
        let maxSong = max(songTotals.values.max() ?? 1, 1)

        var seen = Set<String>()
        var scored: [(path: String, score: Double)] = []
        for track in tracks where !track.skipInQueue && track.path != seedPath && seen.insert(track.path).inserted {
            let artist = (track.artist ?? "").lowercased()
            var score = 0.0
            if !seed.isEmpty, !artist.isEmpty, artist.contains(seed) || seed.contains(artist) { score += 3 }
            score += 2.5 * (together[artist] ?? 0) / maxTogether
            score += 1.5 * (songTotals["\(track.displayName) — \(track.artist ?? "")".lowercased()] ?? 0) / maxSong
            if track.liked { score += 1.2 }
            // Немного случайности: каждая «Волна» звучит по-своему.
            if random { score += Double.random(in: 0...1.2) }
            scored.append((track.path, score))
        }
        return scored.sorted { $0.score > $1.score }.prefix(limit).map(\.path)
    }

    /// Включить «Волну» по треку (по умолчанию — по тому, что играет; ничего не играет — по любимому исполнителю).
    @discardableResult
    func startWave(from path: String? = nil) -> String {
        let seedTrack = (path ?? currentTrackPath).flatMap { track(at: $0) }
        let topArtist = listeningLog.values.reduce(into: [String: Double]()) { sums, day in
            for (artist, seconds) in day { sums[artist, default: 0] += seconds }
        }.max { $0.value < $1.value }?.key
        let artist = seedTrack?.artist ?? (trackArtist.isEmpty ? topArtist : trackArtist)
        let all = playlists.flatMap(\.tracks)
        let order = Self.waveOrder(seedArtist: artist, seedPath: seedTrack?.path, tracks: all,
                                   artistLog: listeningLog, songLog: trackListeningLog)
        guard !order.isEmpty else { return "Для «Волны» нужны треки в плейлистах Норы." }
        // Затравку оставляем играть, если это она сейчас; выбрали другой трек — он идёт первым.
        if let seed = seedTrack, seed.path != currentTrackPath {
            playlistQueue = [seed.path] + order
        } else if let current = currentTrackPath, nowPlayingSource != nil, externalSource == nil {
            // Сразу включаем первое похожее — раньше кнопка только тихо меняла очередь и казалась сломанной.
            playlistQueue = [current] + order
            playlistIndex = 1
            playlistName = "Волна"; radioActive = true
            logCommand("Волна: " + (artist ?? "мой вкус"))
            _ = advanceInQueue()
            return "Волна по «\(seedTrack?.displayName ?? "этому треку")», играет похожее"
        } else {
            playlistQueue = order
        }
        playlistIndex = 0
        playlistName = "Волна"; radioActive = true
        logCommand("Волна: " + (artist ?? "мой вкус"))
        _ = advanceInQueue()
        return seedTrack.map { "Волна по «\($0.displayName)»" } ?? "Волна по вашему вкусу"
    }

    /// The banner must react immediately even for very large libraries. Do
    /// not take over playback after another selection or an app lock.
    func startStream() {
        let request = UUID(), library = playlists, revision = playlistRevision
        let path = currentTrackPath, playing = isPlaying
        let artists = listeningLog, songs = trackListeningLog
        moodRequest = request
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let order = Self.waveOrder(seedArtist:nil,seedPath:nil,tracks:library.flatMap(\.tracks),
                                       artistLog:artists,songLog:songs,limit:80)
            DispatchQueue.main.async {
                guard let self, self.moodRequest == request, self.currentTrackPath == path,
                      self.isPlaying == playing, !AppLock.shared.isLocked else { return }
                self.moodRequest = nil
                guard revision == self.playlistRevision else {
                    self.toast("Медиатека обновилась. Включите поток ещё раз.")
                    return
                }
                guard !order.isEmpty else { self.toast("Добавьте треки в медиатеку, чтобы включить поток."); return }
                self.playlistQueue = order
                self.playlistIndex = 0
                self.playlistName = "Моя волна"; self.radioActive = true
                self.logCommand("Мой поток")
                self.toast(self.advanceInQueue())
            }
        }
    }

    /// «Моя волна» — по вашим трекам целиком: любимые исполнители, любимые и часто слушаемые песни.
    @discardableResult
    func startMyWave() -> String {
        let order = Self.waveOrder(seedArtist: nil, seedPath: nil, tracks: playlists.flatMap(\.tracks),
                                   artistLog: listeningLog, songLog: trackListeningLog, limit: 80)
        guard !order.isEmpty else { return "Для «Моей волны» нужны треки в плейлистах Норы." }
        playlistQueue = order
        playlistIndex = 0
        playlistName = "Моя волна"; radioActive = true
        logCommand("Моя волна")
        _ = advanceInQueue()
        return "Моя волна по вашим трекам"
    }

    // MARK: - Очередь: «играть следующим» и «в очередь»

    /// Что заиграет дальше — пути треков после текущего.
    var upNext: [String] { playlistIndex < playlistQueue.count ? Array(playlistQueue[playlistIndex...]) : [] }

    /// Трек плейлистов Норы по пути (для подписи строк очереди).
    func track(at path: String) -> PlaylistTrack? {
        playlists.lazy.flatMap(\.tracks).first { $0.path == path }
    }

    /// Поставить трек сразу после текущего. Ничего не играет — включаем его сейчас.
    @discardableResult
    func playNext(_ path: String) -> String {
        let name = track(at: path)?.displayName ?? "Трек"
        guard nowPlayingSource != nil, externalSource == nil else {
            playlistQueue = [path]
            playlistIndex = 0
            playlistName = nil
            return advanceInQueue()
        }
        if playlistQueue.isEmpty {
            // Играет одиночный трек: очередь начинается с него, чтобы «назад» к нему вернул.
            playlistQueue = [currentTrackPath].compactMap { $0 }
            playlistIndex = playlistQueue.count
        }
        playlistQueue.insert(path, at: min(playlistIndex, playlistQueue.count))
        notifyObservers()
        return "«\(name)» заиграет следующим"
    }

    /// Добавить трек в конец очереди.
    @discardableResult
    func addToQueue(_ path: String) -> String {
        let name = track(at: path)?.displayName ?? "Трек"
        guard nowPlayingSource != nil, externalSource == nil else { return playNext(path) }
        if playlistQueue.isEmpty {
            playlistQueue = [currentTrackPath].compactMap { $0 }
            playlistIndex = playlistQueue.count
        }
        playlistQueue.append(path)
        notifyObservers()
        return "«\(name)» добавлен в очередь"
    }

    /// Убрать трек из очереди: offset — номер в upNext.
    func removeFromQueue(_ offset: Int) {
        let index = playlistIndex + offset
        guard playlistQueue.indices.contains(index), offset >= 0 else { return }
        playlistQueue.remove(at: index)
        notifyObservers()
    }

    /// Переставить трек очереди на шаг вверх или вниз.
    func moveInQueue(_ offset: Int, by step: Int) {
        let from = playlistIndex + offset, to = from + step
        guard offset >= 0, playlistQueue.indices.contains(from), playlistQueue.indices.contains(to),
              to >= playlistIndex else { return }
        let moved = playlistQueue.remove(at: from)
        playlistQueue.insert(moved, at: to)
        notifyObservers()
    }

    /// Сразу включить трек из очереди; те, что были перед ним, пропускаются.
    func playFromQueue(_ offset: Int) {
        let index = playlistIndex + offset
        guard offset >= 0, playlistQueue.indices.contains(index) else { return }
        playlistIndex = index
        _ = advanceInQueue()
    }

    /// Очистить то, что ещё не играло.
    func clearUpNext() {
        radioActive = false
        guard playlistIndex < playlistQueue.count else { return }
        playlistQueue.removeSubrange(playlistIndex...)
        notifyObservers()
    }

    func editQueueWithUndo(_ message: String, edit: () -> Void) {
        let before = playlistQueue
        let position = playlistIndex
        edit()
        guard before != playlistQueue, position == playlistIndex else { return }
        pushUndo(.queue(before: before, position: position, after: playlistQueue))
        toastWithUndo(message)
    }

    // MARK: - Таймер сна

    /// Когда музыка уснёт; nil — таймер выключен.
    private(set) var sleepTimerEnd: Date?
    /// Уснуть, когда закончится текущий трек.
    private(set) var sleepAfterTrack = false
    private var sleepTimer: Timer?
    private var sleepTrackPath: String?

    var sleepTimerActive: Bool { sleepTimerEnd != nil || sleepAfterTrack }

    /// Остаток таймера сна для подписи: «24 мин», «до конца трека» или nil.
    var sleepTimerLeft: String? {
        if sleepAfterTrack { return "до конца трека" }
        guard let end = sleepTimerEnd else { return nil }
        let minutes = max(1, Int((end.timeIntervalSinceNow / 60).rounded(.up)))
        return "\(minutes) мин"
    }

    /// Включить таймер сна: minutes > 0 — через столько минут, 0 — после текущего трека, nil — выключить.
    func setSleepTimer(minutes: Int?) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerEnd = nil
        sleepAfterTrack = false
        sleepTrackPath = nil
        if let minutes {
            if minutes > 0 {
                sleepTimerEnd = Date().addingTimeInterval(Double(minutes) * 60)
            } else {
                sleepAfterTrack = true
                sleepTrackPath = currentTrackPath ?? trackTitle
            }
            // Проверка раз в несколько секунд: последние 15 секунд музыка мягко стихает.
            sleepTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.sleepTick() }
            logCommand(minutes > 0 ? "Таймер сна: \(minutes) мин" : "Таймер сна: до конца трека")
        } else {
            restoreSleepVolume()
            logCommand("Таймер сна выключен")
        }
        notifyObservers()
    }

    private func sleepTick() {
        let left: Double
        if sleepAfterTrack {
            // Трек сменился — значит, прошлый доиграл: пора спать.
            if (currentTrackPath ?? trackTitle) != sleepTrackPath { left = 0 }
            else { left = trackDuration > 1 ? trackDuration - trackPosition : 60 }
        } else {
            left = sleepTimerEnd?.timeIntervalSinceNow ?? 0
        }
        if left <= 15, left > 0, isPlaying, externalSource == nil {
            musicSleepGain = left / 15
            applyMusicGain()
        }
        guard left <= 0.5 else { return }
        if isPlaying { togglePlay() }
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerEnd = nil
        sleepAfterTrack = false
        restoreSleepVolume()
        logCommand("Таймер сна: музыка остановлена")
        toast("Таймер сна: музыка выключена. Спокойной ночи")
        notifyObservers()
    }

    private func restoreSleepVolume() {
        guard musicSleepGain != 1 else { return }
        musicSleepGain = 1
        applyMusicGain()
    }

    func togglePlay() {
        if remoteTrackPath != nil {
            if isPlaying { ServicePlayer.shared.pause() } else { ServicePlayer.shared.resume() }
            isPlaying.toggle()
            logCommand(isPlaying ? "Плеер: воспроизведение" : "Плеер: пауза")
            return
        }
        if let external = externalSource {
            runAppleScript("tell application \"\(external)\" to playpause")
            isPlaying.toggle()
            logCommand(isPlaying ? "Плеер \(external): воспроизведение" : "Плеер \(external): пауза")
            return
        }
        if let player {
            if player.isPlaying {
                player.pause()
                isPlaying = false
                logCommand("Плеер: пауза")
            } else {
                player.play()
                isPlaying = true
                logCommand("Плеер: воспроизведение")
            }
            return
        }
        isPlaying.toggle()
        logCommand(isPlaying ? "Плеер: воспроизведение" : "Плеер: пауза")
    }

    func nextTrack() {
        if let external = externalSource {
            runAppleScript("tell application \"\(external)\" to next track")
            logCommand("Плеер: следующий трек")
            return
        }
        if !playlistQueue.isEmpty {
            _ = advanceInQueue()
            return
        }
        if player != nil {
            player?.seek(to: 0)
            trackPosition = 0
        } else {
            trackPosition = 0
        }
        logCommand("Плеер: следующий трек")
    }

    func previousTrack() {
        if let external = externalSource {
            runAppleScript("tell application \"\(external)\" to previous track")
        } else if !playlistQueue.isEmpty, trackPosition < 3, playlistIndex >= 2 {
            // В начале трека «назад» ведёт к предыдущему в очереди,
            // дальше трёх секунд — к началу текущего.
            playlistIndex -= 2
            _ = advanceInQueue()
        } else if player != nil {
            player?.seek(to: 0)
            trackPosition = 0
        } else {
            trackPosition = 0
        }
        logCommand("Плеер: предыдущий трек")
    }

    func seek(to value: Double) {
        guard value.isFinite, trackDuration.isFinite, trackDuration > 0 else { return }
        defer { NotificationCenter.default.post(name: Self.playbackDidUpdate, object: self) }
        let target = max(0, min(trackDuration, value))
        if remoteTrackPath != nil {
            ServicePlayer.shared.seek(to: target)
            trackPosition = target
            return
        }
        if let external = externalSource {
            runAppleScript("tell application \"\(external)\" to set player position to \(Int(target))")
        } else if let player {
            player.seek(to: target)
        }
        trackPosition = target
    }

    // MARK: - Учёт прослушивания

    /// Исполнитель, которого сейчас реально слышно, или nil, если ничего не играет.
    private var listeningArtist: String? {
        guard isPlaying, !trackTitle.isEmpty else { return nil }
        if externalSource != nil {
            guard Date().timeIntervalSince(externalSeenAt) < 40 else { return nil }
        } else if player?.isPlaying != true && remoteTrackPath == nil {
            return nil
        }
        var artist = trackArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        if artist == "Файл на этом Mac" { artist = "" }
        // У файла без тега исполнителя он мог быть записан в плейлисте.
        if artist.isEmpty, let path = currentTrackPath {
            artist = playlists.lazy.flatMap { $0.tracks }
                .first { $0.path == path && !($0.artist ?? "").isEmpty }?.artist ?? ""
        }
        return artist.isEmpty ? ListeningStats.unknownArtist : artist
    }

    /// Прибавляет прошедшее с прошлого тика время исполнителю, который играет.
    /// Считаем по часам, а не по числу тиков: в фоне тик бывает раз в 5 секунд.
    private func accountListening() {
        let now = Date()
        defer { listenStamp = now }
        guard let last = listenStamp, let artist = listeningArtist else { return }
        let delta = now.timeIntervalSince(last)
        // Большой разрыв — Mac спал или приложение висело: такое время не слушали.
        guard delta > 0, delta < 15 else { return }
        let song = trackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        addListening(artist: artist, track: song.isEmpty ? nil : "\(song) — \(artist)", seconds: delta, on: now)
    }

    func addListening(artist: String, track: String? = nil, seconds: Double, on date: Date) {
        let day = ListeningStats.dayKey(date)
        listeningLog[day, default: [:]][artist, default: 0] += seconds
        if let track { trackListeningLog[day, default: [:]][track, default: 0] += seconds }
        listeningRevision += 1
        listenUnsaved += seconds
        if listenUnsaved >= 30 { saveListening() }
    }

    private func loadListening() {
        if Monitor.isDemo {
            listeningLog = ListeningStats.demoLog(now: Date())
            return
        }
        if let data = defaults.data(forKey: "nora_listening_tracks"),
           let log = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
            trackListeningLog = log
        }
        guard let data = defaults.data(forKey: "nora_listening"),
              let log = try? JSONDecoder().decode([String: [String: Double]].self, from: data) else { return }
        listeningLog = log
    }

    /// Сохраняет накопленное. Вызывается сама каждые 30 секунд звука и при выходе.
    func saveListening() {
        listenUnsaved = 0
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(listeningLog) {
            defaults.set(data, forKey: "nora_listening")
        }
        if let data = try? JSONEncoder().encode(trackListeningLog) {
            defaults.set(data, forKey: "nora_listening_tracks")
        }
    }

    // MARK: - Внешний плеер (Music, Spotify)

    private static let externalPlayers: [(name: String, bundle: String, durationFactor: Double)] = [
        ("Music", "com.apple.Music", 1.0),
        ("Spotify", "com.spotify.client", 0.001),
    ]

    /// Результат опроса чужого плеера.
    private enum PlayerQuery {
        case playing(name: String, title: String, artist: String, duration: Double, position: Double)
        case idle(String)
        case denied(String)
        case nobody
    }

    private var nowPlayingBusy = false

    /// Пояснение для экрана «Музыка»: почему чужого трека не видно.
    private(set) var nowPlayingNote = ""

    /// Опрос идёт в фоне. `NSAppleScript` умеет ждать ответа на запрос разрешения,
    /// а раньше он вызывался в главном потоке каждые три секунды — окно подвисало,
    /// и трек так и не появлялся. Вдобавок обращение к незапущенному плееру
    /// его запускает, поэтому сначала проверяем, что он вообще работает.
    func refreshNowPlaying() {
        guard !nowPlayingBusy else { return }
        nowPlayingBusy = true
        nowPlayingQueries += 1
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Monitor.queryExternalPlayer()
            DispatchQueue.main.async {
                guard let self else { return }
                self.nowPlayingBusy = false
                self.applyPlayerQuery(result)
            }
        }
    }

    private static func queryExternalPlayer() -> PlayerQuery {
        // Запоминаем первого «простойного» плеера: если ни у кого не идёт трек,
        // вернём «idle» первого встреченного. Но idle НЕ прерывает цикл:
        // если Music запущен и молчит, а из Spotify играет трек — должны показать Spotify.
        var firstIdle: String?
        var denied: String?
        for candidate in externalPlayers {
            let running = !NSRunningApplication
                .runningApplications(withBundleIdentifier: candidate.bundle).isEmpty
            guard running else { continue }

            // Строку собираем склейкой: у многострочного литерала Swift
            // придирается к отступам, а перенос внутри ломает их.
            let script = "tell application \"\(candidate.name)\"\n"
                + "if player state is playing then\n"
                + "return (name of current track) & \"\\n\" & (artist of current track)"
                + " & \"\\n\" & (duration of current track) & \"\\n\" & (player position)\n"
                + "end if\n"
                + "end tell"

            guard let appleScript = NSAppleScript(source: script) else { continue }
            var error: NSDictionary?
            let result = appleScript.executeAndReturnError(&error)

            if let error {
                // -1743 — пользователь не разрешил управление этим приложением.
                let code = (error["NSAppleScriptErrorNumber"] as? Int) ?? 0
                if code == -1743 {
                    denied = denied ?? candidate.name
                } else {
                    firstIdle = firstIdle ?? candidate.name
                }
                continue
            }

            let raw = result.stringValue ?? ""
            guard let parsed = Monitor.parseNowPlaying(raw, durationFactor: candidate.durationFactor)
            else {
                // Плеер работает, но вернул пусто — значит ничего не играет.
                firstIdle = firstIdle ?? candidate.name
                continue
            }

            return .playing(name: candidate.name, title: parsed.title, artist: parsed.artist,
                            duration: parsed.duration, position: parsed.position)
        }
        if let denied { return .denied(denied) }
        if let idle = firstIdle { return .idle(idle) }
        return .nobody
    }

    /// Разбор ответа чужого плеера: четыре строки — название, исполнитель,
    /// длительность и позиция. Вынесено отдельно от опроса, чтобы проверять
    /// без запуска самого плеера.
    static func parseNowPlaying(_ raw: String, durationFactor: Double)
        -> (title: String, artist: String, duration: Double, position: Double)? {
        let parts = raw.components(separatedBy: "\n")
        guard parts.count >= 4 else { return nil }

        func number(_ text: String) -> Double {
            Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
        }

        let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return (title,
                parts[1].trimmingCharacters(in: .whitespacesAndNewlines),
                max(number(parts[2]) * durationFactor, 1),
                number(parts[3]))
    }

    private func applyPlayerQuery(_ query: PlayerQuery) {
        switch query {
        case let .playing(name, title, artist, duration, position):
            let newTitle = title.isEmpty ? name : title
            // Сменился трек или плеер — старая обложка больше не актуальна.
            if newTitle != trackTitle || name != externalSource {
                trackArtwork = nil
                if name == "Music" { loadExternalArtwork() }
            }
            externalSource = name
            externalSeenAt = Date()
            trackAlbum = ""
            trackTitle = newTitle
            trackArtist = artist
            trackDuration = duration
            trackPosition = position
            isPlaying = true
            nowPlayingNote = ""
        case let .idle(name):
            if externalSource != nil { restoreDemoTrack() }
            nowPlayingNote = "\(name) запущен, но сейчас ничего не играет"
        case let .denied(name):
            if externalSource != nil { restoreDemoTrack() }
            nowPlayingNote = "Нет разрешения управлять \(name): включите Нору в «Системных настройках» "
                + "→ «Конфиденциальность и безопасность» → «Автоматизация»"
        case .nobody:
            if externalSource != nil { restoreDemoTrack() }
            nowPlayingNote = "Music и Spotify не запущены. Включите плеер или откройте файл"
        }
    }

    private func restoreDemoTrack() {
        externalSource = nil
        trackAlbum = ""
        trackTitle = ""
        trackArtist = ""
        trackDuration = 0
        trackPosition = 0
        isPlaying = false
        trackArtwork = nil
    }

    @discardableResult
    private func runAppleScript(_ source: String) -> NSAppleScript? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        return script
    }

    private func runAppleScriptString(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if error != nil { return nil }
        return result.stringValue
    }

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

    private func repeatCommand(named name: String) -> String {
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

    // MARK: - Заметки

    private var noteLibrary = NoteLibrary()
    private(set) var notesReadOnly = false
    private(set) var noteSaveError: String?
    var noteDocuments: [NoteDocument] { noteLibrary.documents }
    var noteFolders: [String] { noteLibrary.folders }
    private var noteLibraryURL: URL {
        NoteLibrary.storageURL
    }
    private(set) var notes: [String] {
        get { noteLibrary.active.map(\.text) }
        set { noteLibrary.replaceTexts(newValue) }
    }

    var smartFolders: [SmartNoteFolder] { noteLibrary.smart ?? [] }

    @discardableResult
    func changeNoteLibrary(_ mutate: (inout NoteLibrary) -> Bool) -> Bool {
        guard !notesReadOnly, !AppLock.shared.isLocked else { return false }
        var copy = noteLibrary
        guard mutate(&copy) else { return false }
        let previous = noteLibrary
        noteLibrary = copy
        saveNotes()
        guard noteSaveError == nil else { noteLibrary = previous; return false }
        notifyObservers()
        return true
    }

    func saveCapturedNote(_ text: String, inbox: Bool = false) -> Bool {
        guard !text.isEmpty else { return false }
        return changeNoteLibrary {
            $0.documents.insert(NoteDocument(text: text, inbox: inbox ? true : nil), at: 0)
            return true
        }
    }

    func addNote(_ text: String) {
        guard !notesReadOnly else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        noteLibrary.documents.insert(NoteDocument(text: value), at: 0)
        saveNotes()
        logCommand("Заметка: " + value)
    }

    func removeNote(at index: Int) {
        guard !notesReadOnly else { return }
        guard noteLibrary.active.indices.contains(index) else { return }
        let document = noteLibrary.active[index]
        noteLibrary.trash(document.id)
        pushUndo(.note(id: document.id, index: index))
        saveNotes()
        logCommand("Заметка перемещена в корзину")
        toastWithUndo("Заметка в корзине")
    }

    func updateNote(at index: Int, text: String) {
        guard noteLibrary.active.indices.contains(index) else { return }
        updateNoteDocument(noteLibrary.active[index].id, text: text, richText: nil)
    }

    func updateNoteDocument(_ id: UUID, text: String, richText: Data?) {
        guard !notesReadOnly else { return }
        guard let index = noteLibrary.documents.firstIndex(where: { $0.id == id && $0.deleted == nil }) else { return }
        guard noteLibrary.documents[index].text != text || noteLibrary.documents[index].richText != richText else { return }
        noteLibrary.documents[index].text = text
        noteLibrary.documents[index].richText = richText
        noteLibrary.documents[index].modified = Date()
        saveNotes()
    }

    func setNoteFolder(_ id: UUID, folder: String?) {
        guard !notesReadOnly else { return }
        guard let index = noteLibrary.documents.firstIndex(where: { $0.id == id && $0.deleted == nil }),
              folder.map(noteLibrary.folders.contains) ?? true else { return }
        noteLibrary.documents[index].folder = folder
        saveNotes()
    }

    func setNotePinned(_ id: UUID, pinned: Bool) {
        guard !notesReadOnly else { return }
        guard let index = noteLibrary.documents.firstIndex(where: { $0.id == id && $0.deleted == nil }) else { return }
        noteLibrary.documents[index].pinned = pinned
        saveNotes()
    }

    func addNoteFolder(_ name: String) {
        guard !notesReadOnly else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80, !noteLibrary.folders.contains(clean) else { return }
        noteLibrary.folders.append(clean)
        saveNotes()
    }

    func removeNoteFolder(_ name: String) { guard !notesReadOnly else { return }; noteLibrary.removeFolder(name); saveNotes() }
    func restoreNote(_ id: UUID) { guard !notesReadOnly else { return }; noteLibrary.restore(id); saveNotes() }
    func permanentlyDeleteNote(_ id: UUID) {
        guard !notesReadOnly else { return }
        noteLibrary.documents.removeAll { $0.id == id && $0.deleted != nil }
        saveNotes()
    }

    func discardEmptyNote(at index: Int) {
        guard !notesReadOnly else { return }
        guard noteLibrary.active.indices.contains(index) else { return }
        let document = noteLibrary.active[index]
        guard document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, document.richText == nil else { return }
        noteLibrary.documents.removeAll { $0.id == document.id }
        saveNotes()
    }

    func addEmptyNote() {
        guard !notesReadOnly else { return }
        noteLibrary.documents.insert(NoteDocument(text: ""), at: 0)
        saveNotes()
    }

    @discardableResult
    func addNote(text: String) -> UUID? {
        guard !notesReadOnly else { return nil }
        let document = NoteDocument(text: text)
        noteLibrary.documents.insert(document, at: 0)
        saveNotes()
        return document.id
    }

    func openDailyNote(template: Bool) -> UUID? {
        guard !notesReadOnly else {
            toast("Не удалось открыть хранилище заметок.")
            return nil
        }
        let before = noteLibrary
        let result = noteLibrary.dailyNote(at: Date(), template: template)
        if result.changed {
            saveNotes()
            if noteSaveError != nil, !Monitor.isDemo {
                noteLibrary = before
                return nil
            }
        }
        return result.id
    }

    private func dailyNoteReply(template: Bool) -> String {
        guard !RemoteContext.fromTelegram else { return "Заметку дня можно открыть в Норе на Mac." }
        guard let id = openDailyNote(template: template) else { return "Не удалось открыть заметку дня." }
        if !Self.isDemo {
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                NotificationCenter.default.post(name: .noraOpenScreen, object: 2, userInfo: ["noteID": id])
            }
        }
        return "Открыла заметку дня."
    }

    private func saveNotes() {
        if Monitor.isDemo { return }
        guard !notesReadOnly else {
            let message = "Хранилище заметок не удалось прочитать. Исходный файл сохранён без изменений."
            noteSaveError = message
            toast(message)
            return
        }
        do {
            try noteLibrary.write(to: noteLibraryURL)
            defaults.set(notes, forKey: "nora_notes")
            defaults.set(Date(), forKey: "nora_notes_modified")
            noteSaveError = nil
        } catch {
            noteSaveError = error.localizedDescription
            toast("Не удалось сохранить заметки: " + error.localizedDescription)
        }
    }
    private func loadNotes() {
        if Monitor.isDemo {
            if InterfaceLayout.active == .pistachio {
                let samples = [
                    "Голос Норы\nКак звучит помощник\n\nКогда я занят, мне хватает короткого подтверждения.\nЕсли Нора не уверена, лучше задать один вопрос.\n\nПримеры ответов\n\n▎  «Выключила свет в гостиной».\n▎  «Тебе открыть макет для Mac или для телефона?»\n\nПроверить на этой неделе\n\n☑  Паузы между фразами\n☐  Громкость ответа вечером\n☐  Произношение названий приложений",
                    "Идеи для рабочего стола\nБыстрые команды и виджеты",
                    "Сценарии для дома\nСвет, музыка и температура", "Вопросы к встрече\nСроки и первый прототип",
                    "Книги на январь\nДизайн привычных вещей", "Что купить в студию\nМикрофон и наушники"
                ]
                noteLibrary.documents = samples.enumerated().map { i, sample in
                    NoteDocument(text: sample, pinned: i < 2, modified: Date().addingTimeInterval(-Double(i) * 60))
                }
                return
            }
            notes = ["Список дел на выходные\nЗабрать посылку, позвонить бабушке, полить цветы.",
                     "Идеи подарков\nМаме — шарф и книгу, папе — термокружку.",
                     "Пароль от Wi-Fi на даче — на холодильнике", "Фильмы посмотреть\nДюна, Интерстеллар."]
        } else if let saved = try? NoteLibrary.read(from: noteLibraryURL) {
            noteLibrary = saved
        } else {
            if FileManager.default.fileExists(atPath: noteLibraryURL.path) {
                notesReadOnly = true
                noteSaveError = "Не удалось прочитать хранилище. Исходный файл не изменён."
            }
            if let legacy = defaults.array(forKey: "nora_notes") as? [String] { notes = legacy }
        }
    }

    // MARK: - Свои подключения

    /// Пользовательский сервис в библиотеке: имя, иконка и чем открывать.
    struct CustomConnection: Codable {
        var title: String
        var symbol: String
        /// Схема приложения (spotify://) или http(s)-ссылка сайта.
        var url: String
    }

    private(set) var customConnections: [CustomConnection] = []

    func loadCustomConnections() {
        guard let data = defaults.data(forKey: "nora_custom_connections"),
              let list = try? JSONDecoder().decode([CustomConnection].self, from: data) else {
            customConnections = []
            return
        }
        customConnections = list
    }

    private func saveCustomConnections() {
        if let data = try? JSONEncoder().encode(customConnections) {
            defaults.set(data, forKey: "nora_custom_connections")
        }
    }

    @discardableResult
    func addCustomConnection(title: String, symbol: String, url: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !u.isEmpty else { return "Укажите имя и адрес." }
        customConnections.append(CustomConnection(title: t, symbol: symbol, url: u))
        saveCustomConnections()
        logCommand("Подключение: " + t)
        return "Добавлено: " + t
    }

    func removeCustomConnection(at index: Int) {
        guard customConnections.indices.contains(index) else { return }
        let removed = customConnections.remove(at: index)
        saveCustomConnections()
        logCommand("Подключение убрано: " + removed.title)
    }

    // MARK: - Покупки

    struct ShopItem: Codable { var name: String; var done: Bool = false }
    private(set) var shopping: [ShopItem] = []

    func addShopItem(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        shopping.append(ShopItem(name: value))
        saveShopping()
        logCommand("В список покупок: " + value)
        toast("Добавлено: " + value)
    }

    func toggleShopItem(_ index: Int, done: Bool) {
        guard shopping.indices.contains(index) else { return }
        shopping[index].done = done
        saveShopping()
    }

    func removeShopItem(_ index: Int) {
        guard shopping.indices.contains(index) else { return }
        let removed = shopping.remove(at: index)
        pushUndo(.shop(item: removed, index: index))
        saveShopping()
        toastWithUndo("Покупка удалена: " + removed.name)
    }

    private func saveShopping() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(shopping) { defaults.set(data, forKey: "nora_shopping") }
    }
    private func loadShopping() {
        if Monitor.isDemo {
            shopping = [ShopItem(name: "Молоко"), ShopItem(name: "Хлеб"),
                        ShopItem(name: "Яблоки, 1 кг"), ShopItem(name: "Сыр", done: true),
                        ShopItem(name: "Кофе в зёрнах"), ShopItem(name: "Батарейки АА", done: true)]
            return
        }
        if let data = defaults.data(forKey: "nora_shopping"),
           let items = try? JSONDecoder().decode([ShopItem].self, from: data) {
            shopping = items
        }
    }

    // MARK: - Напоминания

    struct ReminderItem: Codable {
        var id: String
        var text: String
        var due: Date
        var done: Bool = false
        var weekly: ReminderSchedule.Weekly?
        // Старые и самостоятельные напоминания не связываем по совпадению текста.
        var todoID: String?
        var pausedByTodo: Bool?
    }
    private(set) var reminders: [ReminderItem] = []

    private enum ReminderChannel { case desktop, telegram }
    private var reminderDrafts: [ReminderChannel: ReminderSchedule] = [:]

    private func handleReminder(_ command: ReminderSchedule.Command, channel: ReminderChannel,
                                now: Date = Date(), calendar: Calendar = .current) -> String {
        switch command {
        case .draft(let body):
            reminderDrafts.removeValue(forKey: channel)
            guard !body.isEmpty else { return "Что напомнить? Например, «напомни завтра в 9 позвонить»." }
            let schedule: ReminderSchedule
            switch ReminderSchedule.parse(body, now: now, calendar: calendar) {
            case .scheduled(let parsed):
                schedule = parsed
            case .unspecified:
                schedule = .init(text: body, due: now.addingTimeInterval(300), weekly: nil)
            case .invalid:
                return "Уточните время и текст напоминания. Например, «напомни завтра в 9 позвонить»."
            }
            reminderDrafts[channel] = schedule
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ru_RU")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "EEEE, d MMMM 'в' HH:mm"
            let repeatInfo = schedule.weekly == nil ? "" : " Повторять каждую неделю."
            return "Напоминание: \(schedule.text). Срок: \(formatter.string(from: schedule.due)).\(repeatInfo) Скажите или напишите «Сохрани напоминание» либо «Отмени напоминание»."
        case .save:
            guard let schedule = reminderDrafts.removeValue(forKey: channel) else {
                return "Нет напоминания для сохранения."
            }
            guard schedule.due > now else {
                return "Время напоминания прошло. Назовите новый срок."
            }
            addReminder(schedule.text, at: schedule.due, weekly: schedule.weekly)
            return "Напоминание сохранено: \(schedule.text)."
        case .cancel:
            return reminderDrafts.removeValue(forKey: channel) == nil
                ? "Нет напоминания для отмены." : "Напоминание отменено."
        }
    }

    func clearTelegramReminderDraft() {
        reminderDrafts.removeValue(forKey: .telegram)
    }

    @discardableResult
    func handleTypedLocalCommand(_ text: String) -> Bool {
        let direct = localRequest(text)
        let previousTimer = timers.last?.id
        let reply: String
        if let daily = personalAction(text) {
            reply = daily
        } else if let command = ReminderSchedule.command(text) {
            reply = handleReminder(command, channel: .desktop)
        } else if let template = DailyNoteCommand.parse(text) {
            reply = dailyNoteReply(template: template)
        } else if let request = direct {
            reply = performLocalRequest(request)
        } else if let section = requestedSection(text) {
            reply = openSection(section)
        } else if let quiet = quietCommand(text) {
            reply = quiet
        } else if let name = ActionJournal.repeatName(text) {
            reply = repeatCommand(named: name)
        } else if let response = LaunchShortcutActions.answer(text) ?? ScenarioStore.answer(text) {
            reply = response
        } else if let intent = chatIntent(text) {
            reply = perform(intent, commandInput: .text)
        } else {
            return false
        }
        spokenAnswer = reply
        let timer = previousTimer == timers.last?.id ? nil : timers.last?.id
        voiceHistory.append(VoiceExchange(said: text, reply: reply, date: Date(), timeQuestion: direct?.question, timerID: timer))
        voiceStatus = "ответила"
        notifyObservers()
        return true
    }

    /// Отвечать одним временем можно только на последнее уточнение в этом разговоре.
    /// Архив, ответы модели и команды извне не создают такого разрешения.
    private func localRequest(_ raw: String, followUp: Bool = true) -> LocalRequest? {
        let now = Date()
        var question: LocalRequest.Question?
        if followUp, !RemoteContext.fromTelegram, let last = voiceHistory.last,
           (0..<120).contains(now.timeIntervalSince(last.date)) {
            question = last.timeQuestion
        }
        let request = LocalRequest.parse(raw, after: question, now: now)
        if RemoteContext.fromTelegram {
            // В удалённом канале сохраняем существующие команды без доступа к будильникам Mac.
            switch request {
            case .alarm, .alarmList, .clarify(.alarm), .clarify(.dailyAlarm): return nil
            default: break
            }
        }
        return request
    }

    func startQuickTimer(_ seconds: Int) {
        guard seconds > 0, !AppLock.shared.isLocked else { return }
        toast(performLocalRequest(.timer(seconds)))
    }

    private func performLocalRequest(_ request: LocalRequest) -> String {
        switch request {
        case .clock: return clockReply()
        case .clarify(let question): return question.prompt
        case .invalid(_, let message): return message
        case .timer(let seconds):
            let parts = [(seconds / 3600, "ч"), (seconds / 60 % 60, "мин"), (seconds % 60, "с")]
            let length = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " ")
            addTimer(title: "Таймер на \(length)", seconds: Double(seconds))
            return "Запустила таймер на \(length)."
        case .alarm(let date, let daily):
            let calendar = Calendar.current
            if let existing = alarms.first(where: { alarm in
                guard alarm.enabled else { return false }
                if calendar.isDate(alarm.time, equalTo: date, toGranularity: .minute) { return true }
                return alarm.repeatDaily && alarm.time < date &&
                    calendar.dateComponents([.hour, .minute], from: alarm.time) == calendar.dateComponents([.hour, .minute], from: date)
            }) {
                let when = alarmTime(existing.time, daily: existing.repeatDaily)
                let detail = daily && !existing.repeatDaily ? " Он разовый, повтор не меняла." : ""
                return "Будильник уже включён \(when).\(detail)"
            }
            addAlarm(at: date, label: "Будильник", daily: daily)
            return "Поставила будильник \(alarmTime(date, daily: daily))."
        case .alarmList:
            let active = alarms.filter(\.enabled).sorted { $0.time < $1.time }
            guard !active.isEmpty else { return "Включённых будильников нет." }
            return active.map { "\($0.label) — \(alarmTime($0.time, daily: $0.repeatDaily))" }.joined(separator: "\n")
        case .note(let text):
            guard !notesReadOnly else { return "Не удалось открыть хранилище заметок." }
            addNote(text)
            if let error = noteSaveError { return "Не удалось сохранить заметку. " + error }
            return "Записала в заметки «\(text)»."
        case .todo(let text):
            return savePlannedTask(text)
        case .shopping(let text):
            addShopItem(text)
            return "Добавила в покупки «\(text)»."
        }
    }

    private func alarmTime(_ date: Date, daily: Bool) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = calendar.component(.second, from: date) == 0 ? "HH:mm" : "HH:mm:ss"
        let time = formatter.string(from: date)
        if daily { return "на \(time) каждый день" }
        if calendar.isDateInToday(date) { return "на сегодня в \(time)" }
        if calendar.isDateInTomorrow(date) { return "на завтра в \(time)" }
        formatter.dateFormat = "d MMMM"
        return "на \(formatter.string(from: date)) в \(time)"
    }

    /// «Открой вкладку Музыка» всегда ведёт в Нору. Для «открой музыку»
    /// по-прежнему действует выбор пользователя для текста и голоса.
    private func requestedSection(_ raw: String) -> NoraSection? {
        guard !RemoteContext.fromTelegram else { return nil }
        let source = LocalRequest.body(raw)
        guard !source.hasPrefix("«"), !source.hasPrefix("\"") else { return nil }
        let text = VoiceCommands.normalize(source)
        let prefixes = ["открой вкладку ", "открой раздел ", "перейди во вкладку ", "перейди в раздел ",
                        "покажи вкладку ", "открой в норе "]
        var target: String
        if let prefix = prefixes.first(where: text.hasPrefix) {
            target = String(text.dropFirst(prefix.count))
        } else if ["открой будильник", "открой будильники", "открой таймеры", "открой дела", "открой задачи", "открой покупки"].contains(text) {
            target = String(text.dropFirst("открой ".count))
        } else { return nil }
        let alias = ["музыку": "музыка", "погоду": "погода", "будильники": "будильник", "таймер": "таймеры",
                     "аватара": "аватар", "задачи": "дела", "чат": "ассистент"]
        target = alias[target] ?? target
        return WorkspaceNavigation.sections.first { $0.title.lowercased() == target }
    }

    private func openSection(_ section: NoraSection) -> String {
        let screen = section.screen == WorkspaceNavigation.avatar ? InterfaceLayout.active.avatarScreen : section.screen
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .noraOpenScreen, object: screen)
            NSApp.activate(ignoringOtherApps: true)
        }
        return "Открываю «\(section.title)»."
    }

    /// В обычной переписке «продолжи», «дальше», «найди ошибку» и вопросы
    /// адресованы собеседнику. Для действий выбираем только недвусмысленные фразы.
    func chatIntent(_ raw: String) -> VoiceIntent? {
        let source = LocalRequest.body(raw)
        guard !source.contains("\n"), !LocalRequest.isCompound(source),
              !source.hasPrefix("«"), !source.hasPrefix("\""), !source.hasPrefix("“"),
              let intent = VoiceCommands.parse(source) else { return nil }
        let text = VoiceCommands.normalize(source)
        switch intent {
        case .openMusic, .openFolder, .openBrowser, .openURL, .youtubeSearch,
             .setVolume, .volumeUp, .volumeDown, .mute:
            return intent
        case .openApp(let name):
            return Monitor.findApplication(name) == nil ? nil : intent
        case .finderSearch:
            return text.hasPrefix("найди ") || text.hasPrefix("поищи ") ? intent : nil
        case .webSearch:
            let starts = ["найди в интернете ", "поищи в интернете ", "найди в сети ", "поищи в сети ",
                          "загугли ", "погугли "]
            return starts.contains(where: text.hasPrefix) ? intent : nil
        case .musicPlay, .musicPause, .musicNext, .musicPrevious:
            return ["музык", "трек", "песн", "на паузу"].contains(where: text.contains) ? intent : nil
        case .quitApp, .screenshot: return nil
        }
    }

    private func clockReply() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm"
        return "Сейчас \(formatter.string(from: Date()))."
    }

    func addReminder(_ text: String, in seconds: TimeInterval) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let item = ReminderItem(id: UUID().uuidString, text: value, due: Date().addingTimeInterval(max(seconds, 5)))
        reminders.append(item)
        saveReminders()
        logCommand("Напоминание: " + value)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm"
        toast("Напомню в \(formatter.string(from: item.due)): " + value)
    }

    func addReminder(_ text: String, at date: Date, weekly: ReminderSchedule.Weekly? = nil, todoID: String? = nil) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let item = ReminderItem(id: UUID().uuidString, text: value, due: date, weekly: weekly, todoID: todoID)
        reminders.append(item)
        saveReminders()
        logCommand("Напоминание: " + value)
    }

    func removeReminder(_ index: Int) {
        guard reminders.indices.contains(index) else { return }
        let removed = reminders.remove(at: index)
        pushUndo(.reminder(item: removed, index: index))
        saveReminders()
        toastWithUndo("Удалено: " + removed.text)
    }

    /// Отметка кружком в списке: закрыть напоминание раньше срока или вернуть.
    /// Вернуть можно только то, у чего срок ещё впереди, — иначе оно сразу сработает.
    func setReminderDone(_ index: Int, _ done: Bool) {
        guard reminders.indices.contains(index) else { return }
        let now = Date()
        if !done, reminders[index].pausedByTodo == true {
            toast("Сначала откройте задачу и укажите срок")
            return
        }
        if !done && reminders[index].due <= now {
            guard let next = reminders[index].weekly?.next(after: now) else {
                toast("Срок уже прошёл. Создайте напоминание заново")
                return
            }
            reminders[index].due = next
        }
        reminders[index].done = done
        saveReminders()
    }

    private func checkReminders(now: Date = Date(), calendar: Calendar = .current) {
        for index in reminders.indices where !reminders[index].done && reminders[index].due <= now {
            if let next = reminders[index].weekly?.next(after: now, calendar: calendar) {
                reminders[index].due = next
            } else {
                reminders[index].done = true
            }
            saveReminders()
            logCommand("Сработало: " + reminders[index].text)
            toast("🔔 " + reminders[index].text)
        }
    }

    func reminderScheduleTest() -> Bool {
        let before = reminders.count
        guard handleTypedLocalCommand("Напомни через десять минут написать письмо"),
              reminders.count == before, voiceHistory.last?.reply.contains("Сохрани напоминание") == true else { return false }
        guard answer(for: "Сохрани напоминание").contains("сохранено"),
              reminders.count == before + 1, reminders.last?.text == "написать письмо",
              let interval = reminders.last?.due.timeIntervalSinceNow, (595...600).contains(interval) else { return false }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_761_566_400)
        let command = ReminderSchedule.Command.draft("каждый вторник в девять проверить список")
        _ = handleReminder(.draft("через десять минут Черновик"), channel: .desktop, now: now, calendar: calendar)
        guard handleReminder(.save, channel: .desktop, now: now.addingTimeInterval(601), calendar: calendar)
            .contains("прошло"), reminders.count == before + 1 else { return false }
        _ = handleReminder(.draft("через десять минут Черновик"), channel: .desktop, now: now, calendar: calendar)
        guard handleReminder(.cancel, channel: .desktop, now: now, calendar: calendar)
            .contains("отменено"), reminders.count == before + 1 else { return false }
        _ = handleReminder(command, channel: .telegram, now: now, calendar: calendar)
        clearTelegramReminderDraft()
        guard handleReminder(.save, channel: .telegram, now: now, calendar: calendar).hasPrefix("Нет напоминания") else { return false }
        _ = handleReminder(command, channel: .telegram, now: now, calendar: calendar)
        guard handleReminder(.save, channel: .desktop, now: now, calendar: calendar).hasPrefix("Нет напоминания"),
              reminders.count == before + 1 else { return false }
        _ = handleReminder(.save, channel: .telegram, now: now, calendar: calendar)
        guard reminders.count == before + 2, let item = reminders.last,
              let schedule = item.weekly, schedule.weekday == 3, schedule.hour == 9 else { return false }
        checkReminders(now: item.due, calendar: calendar)
        guard let next = reminders.last, !next.done,
              next.due == schedule.next(after: item.due, calendar: calendar) else { return false }

        let legacy = #"{"id":"old","text":"Встреча","due":0,"done":false}"#
        guard let old = try? JSONDecoder().decode(ReminderItem.self, from: Data(legacy.utf8)),
              old.weekly == nil,
              let encoded = try? JSONEncoder().encode(next),
              let restored = try? JSONDecoder().decode(ReminderItem.self, from: encoded),
              restored.weekly == schedule, restored.due == next.due else { return false }
        guard Self.isDemo else { return false }
        let count = reminders.count
        _ = savePlannedTask("завтра в 10 забрать заказ")
        guard reminders.count == count + 1, let id = reminders.last?.todoID else { return false }
        let due = Date().addingTimeInterval(7200)
        editTodo(id, text: "Заказ", due: due, priority: 1)
        guard reminders.last?.text == "Заказ", reminders.last?.due == due else { return false }
        addReminder("Заказ", at: due)
        func linked() -> ReminderItem? { reminders.first { $0.todoID == id } }
        for completed in [true, false] {
            guard let index = todos.firstIndex(where: { $0.id == id }) else { return false }
            toggleTodo(index, done: completed)
            guard linked()?.done == completed else { return false }
        }
        editTodo(id, text: "Заказ", due: nil, priority: 1)
        guard linked()?.done == true else { return false }
        editTodo(id, text: "Заказ", due: due, priority: 1)
        guard let index = todos.firstIndex(where: { $0.id == id }) else { return false }
        removeTodo(index)
        guard linked() == nil, reminders.last?.text == "Заказ", reminders.last?.done == false,
              undo() != nil, linked()?.done == false, linked()?.due == due else { return false }
        print("PASS: linked task reminder, edit, complete, reopen, clear date, delete and undo")
        print("PASS: reminder preview, local and Telegram drafts, weekly advance, old and new storage")
        return true
    }

    private func saveReminders() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(reminders) { defaults.set(data, forKey: "nora_reminders") }
    }
    private func loadReminders() {
        if Monitor.isDemo {
            let now = Date()
            reminders = [
                ReminderItem(id: "d1", text: "Полить цветы", due: now.addingTimeInterval(900)),
                ReminderItem(id: "d2", text: "Созвон с командой", due: now.addingTimeInterval(3600)),
                ReminderItem(id: "d3", text: "Вынести мусор", due: now.addingTimeInterval(-1800), done: true),
                ReminderItem(id: "d4", text: "Записаться к врачу", due: now.addingTimeInterval(86400 * 2)),
            ]
            return
        }
        if let data = defaults.data(forKey: "nora_reminders"),
           let items = try? JSONDecoder().decode([ReminderItem].self, from: data) {
            reminders = items
        }
    }

    // MARK: - Новости (RSS, без ключей)

    struct NewsItem {
        let title: String
        let link: String
        /// Дата публикации из ленты; у заголовков со страницы сайта её нет.
        var date: Date? = nil
        /// Анонс из ленты.
        var summary: String = ""
        var image: String? = nil
        /// Название издания.
        var source: String = ""
    }
    private(set) var news: [NewsItem] = []
    private(set) var newsLoading = false
    private(set) var newsUpdated: Date?

    /// RSS-ленты новостей (несколько). Пустой список — набор по умолчанию
    /// (Лента, Хабр, Google News). Хранится массивом URL.
    private(set) var newsFeeds: [String] = []

    func loadNewsFeeds() {
        if Monitor.isDemo {
            newsFeeds = ["https://habr.com/ru/rss/news/", "https://lenta.ru/rss/news"]
            return
        }
        newsFeeds = defaults.stringArray(forKey: "nora_news_feeds") ?? []
    }

    private func saveNewsFeeds() {
        if Monitor.isDemo { return }
        defaults.set(newsFeeds, forKey: "nora_news_feeds")
    }

    /// Добавляет источник новостей. Дубли не заводим.
    @discardableResult
    func addNewsFeed(_ url: String) -> String {
        let value = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "Вставьте ссылку на ленту." }
        guard !newsFeeds.contains(value) else { return "Такой источник уже добавлен." }
        newsFeeds.append(value)
        saveNewsFeeds()
        let _ = newsFeeds  // clear
        logCommand("Новости: источник +" + value)
        pendingFeedChange = true
        refreshNews()
        return "Добавлен источник: " + value
    }

    /// Убирает источник новостей.
    func removeNewsFeed(_ index: Int) {
        guard newsFeeds.indices.contains(index) else { return }
        let removed = newsFeeds.remove(at: index)
        saveNewsFeeds()
        logCommand("Новости: источник −" + removed)
        pendingFeedChange = true
        refreshNews()
    }

    /// Нужно ли при следующем опросе перечитать источники.
    private var pendingFeedChange = false

    func refreshNews() {
        // Есть свои издания — «Главное» собирается из их заголовков за день.
        if !newsOutlets.isEmpty {
            for outlet in newsOutlets { refreshOutlet(outlet.id) }
            return
        }
        guard !newsLoading else { return }
        // Снимки и самотест не зависят от сети: примерные заголовки.
        if Monitor.isDemo {
            news = [
                NewsItem(title: "Apple показала новые MacBook Pro на чипах M6", link: "https://habr.com/ru/news/1"),
                NewsItem(title: "В Москве открыли ещё три станции метро", link: "https://lenta.ru/news/2"),
                NewsItem(title: "Исследователи научили нейросеть читать древние свитки", link: "https://habr.com/ru/news/3"),
                NewsItem(title: "Курс рубля: что ждать на следующей неделе", link: "https://lenta.ru/news/4"),
                NewsItem(title: "Вышла новая версия Swift с ускоренной сборкой", link: "https://habr.com/ru/news/5"),
                NewsItem(title: "Первый снег ожидается в выходные", link: "https://lenta.ru/news/6"),
            ]
            newsUpdated = Date()
            return
        }
        newsLoading = true
        DispatchQueue.global().async { [weak self] in
            var collected: [Monitor.NewsItem] = []

            /* Свои источники — их несколько, объединяем. Пусто — набор по
               умолчанию (Лента, Хабр, Google News). */
            let customs = (self?.newsFeeds ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            var feeds: [String]
            if !customs.isEmpty {
                feeds = customs
            } else {
                /* Порядок проверен 15 октября с этого провайдера: Google News
                   не отвечает (таймаут, 0 байт), а Лента отдаёт за 0.08 с.
                   Поэтому первыми идут быстрые рабочие ленты, Google — в конце. */
                feeds = [
                    "https://lenta.ru/rss/news",
                    "https://habr.com/ru/rss/all/",
                    "https://news.google.com/rss?hl=ru&gl=RU&ceid=RU:ru",
                ]
            }

            // Собираем с каждого источника отдельно.
            for feed in feeds {
                var xml = ""
                if let data = self?.fetchSync(feed, timeout: 6),
                   let text = String(data: data, encoding: .utf8),
                   !text.isEmpty {
                    xml = text
                }

                /* Если это адрес сайта, а не ленты — в нём нет <item>, и новости
                   «не приходят». Пробуем типовые пути RSS-лент, прежде чем сдаться. */
                if xml.isEmpty && !feed.contains("rss") {
                    let base = feed.hasSuffix("/") ? String(feed.dropLast()) : feed
                    if feed.hasPrefix("http://") || feed.hasPrefix("https://") {
                        for suffix in ["/rss", "/feed", "/atom.xml", "/rss.xml"] {
                            if let data = self?.fetchSync(base + suffix, timeout: 6),
                               let text = String(data: data, encoding: .utf8),
                               !text.isEmpty,
                               text.contains("<item>") || text.contains("<entry>") {
                                xml = text
                                break
                            }
                        }
                    }
                }

                if !xml.isEmpty {
                    let host = URL(string: feed)?.host?.replacingOccurrences(of: "www.", with: "") ?? ""
                    let source = NewsReader.channelTitle(xml) ?? host
                    for var item in NewsReader.parseHeadlines(xml: xml, base: URL(string: feed), limit: 20)
                    where !collected.contains(where: { $0.title == item.title }) {
                        item.source = source
                        collected.append(item)
                    }
                }
            }
            collected = Array(NewsReader.today(collected).items.prefix(40))

            DispatchQueue.main.async {
                guard let self else { return }
                self.news = collected
                self.newsLoading = false
                self.newsUpdated = Date()
                if collected.isEmpty {
                    self.toast("Новости не пришли. Проверьте интернет")
                }
            }
        }
    }

    // MARK: - Новости: издания по ссылке

    /// Издания, добавленные по ссылке. У каждого — свои заголовки за день.
    private(set) var newsOutlets: [NewsOutlet] = []
    private(set) var outletHeadlines: [String: [NewsItem]] = [:]
    private(set) var outletLoading: Set<String> = []
    private(set) var outletUpdated: [String: Date] = [:]
    private(set) var outletErrors: [String: String] = [:]
    /// Только что добавленное издание: экран сразу его открывает.
    var lastAddedOutlet: String?
    private let newsOutletKey = "nora_news_outlets"

    func loadNewsOutlets() {
        if Monitor.isDemo {
            newsOutlets = NewsReader.demoOutlets
            for outlet in newsOutlets {
                outletHeadlines[outlet.id] = (NewsReader.demoHeadlines(now: Date())[outlet.id] ?? []).map {
                    var item = $0
                    item.source = outlet.name
                    return item
                }
                outletUpdated[outlet.id] = Date()
            }
            rebuildAllNews()
            return
        }
        if let data = defaults.data(forKey: newsOutletKey),
           let list = try? JSONDecoder().decode([NewsOutlet].self, from: data) {
            newsOutlets = list
            return
        }
        // Переезд со старой схемы: RSS-ленты и сводки страниц становятся изданиями.
        var migrated: [NewsOutlet] = []
        for feed in newsFeeds {
            guard let url = URL(string: feed), let host = url.host else { continue }
            migrated.append(NewsOutlet(id: UUID().uuidString, name: host.replacingOccurrences(of: "www.", with: ""),
                                       site: (url.scheme ?? "https") + "://" + host, feed: feed, added: Date()))
        }
        for digest in newsDigests {
            migrated.append(NewsOutlet(id: digest.id, name: digest.title, site: digest.url, feed: nil,
                                       added: digest.added, isPinned: digest.isPinned))
        }
        newsOutlets = migrated
        saveNewsOutlets()
    }

    private func saveNewsOutlets() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(newsOutlets) { defaults.set(data, forKey: newsOutletKey) }
    }

    /// Заголовки издания за день (или последние, если за сутки ничего не вышло).
    func todayHeadlines(_ outletID: String) -> (items: [NewsItem], fresh: Bool) {
        NewsReader.today(outletHeadlines[outletID] ?? [])
    }

    /// Перечитывает ленту издания (или ищет её, если ещё не нашлась).
    func refreshOutlet(_ id: String) {
        guard let outlet = newsOutlets.first(where: { $0.id == id }), !outletLoading.contains(id) else { return }
        if Monitor.isDemo { rebuildAllNews(); return }
        outletLoading.insert(id)
        newsLoading = true
        DispatchQueue.global().async { [weak self] in
            let result = NewsReader.loadOutlet(site: outlet.site, feed: outlet.feed)
            DispatchQueue.main.async {
                guard let self else { return }
                self.outletLoading.remove(id)
                self.newsLoading = !self.outletLoading.isEmpty
                guard let index = self.newsOutlets.firstIndex(where: { $0.id == id }) else { return }
                var changed = false
                // Имя по адресу сайта заменяем настоящим названием издания.
                if let name = result.name, !name.isEmpty, self.newsOutlets[index].name == outlet.host {
                    self.newsOutlets[index].name = name
                    changed = true
                }
                if let feed = result.feed, self.newsOutlets[index].feed != feed {
                    self.newsOutlets[index].feed = feed
                    changed = true
                }
                if changed { self.saveNewsOutlets() }
                let source = self.newsOutlets[index].name
                self.outletHeadlines[id] = result.items.map {
                    var item = $0
                    item.source = source
                    return item
                }
                self.outletUpdated[id] = Date()
                self.outletErrors[id] = result.error
                self.rebuildAllNews()
                self.notifyObservers()
            }
        }
    }

    /// «Главное»: свежие заголовки всех изданий вместе, новые сверху.
    private func rebuildAllNews() {
        var merged: [NewsItem] = []
        var titles = Set<String>()
        for outlet in newsOutlets {
            for item in todayHeadlines(outlet.id).items where titles.insert(item.title).inserted {
                merged.append(item)
            }
        }
        news = Array(NewsReader.sortedByDate(merged).prefix(60))
        newsUpdated = outletUpdated.values.max() ?? newsUpdated
    }

    func removeNewsOutlet(_ id: String, undoable: Bool = false) {
        guard let index = newsOutlets.firstIndex(where: { $0.id == id }) else { return }
        let removed = newsOutlets.remove(at: index)
        let headlines = outletHeadlines.removeValue(forKey: id)
        saveNewsOutlets()
        rebuildAllNews()
        logCommand("Новости: издание −" + removed.host)
        if undoable {
            pushUndo(.newsOutlet(item: removed, index: index, headlines: headlines))
            toastWithUndo("Издание «\(removed.name)» убрано")
        }
    }

    func togglePinNewsOutlet(_ id: String) {
        guard let index = newsOutlets.firstIndex(where: { $0.id == id }) else { return }
        newsOutlets[index].isPinned = !newsOutlets[index].pinned
        newsOutlets.sort { ($0.pinned ? 1 : 0) > ($1.pinned ? 1 : 0) }
        saveNewsOutlets()
    }

    // MARK: - Новости: полный текст статьи

    private(set) var articles: [String: NewsArticle] = [:]
    private(set) var articleLoading: Set<String> = []

    /// Скачивает статью в фоне; экран узнаёт о готовности при следующем тике.
    func loadArticle(_ item: NewsItem) {
        let link = item.link
        guard !link.isEmpty, articles[link] == nil, !articleLoading.contains(link) else { return }
        if Monitor.isDemo {
            articles[link] = NewsReader.demoArticle(for: item)
            return
        }
        articleLoading.insert(link)
        DispatchQueue.global().async { [weak self] in
            let article = NewsReader.loadArticle(item)
            DispatchQueue.main.async {
                guard let self else { return }
                self.articleLoading.remove(link)
                self.articles[link] = article
                self.logCommand("Новость прочитана: " + String(item.title.prefix(32)))
                self.notifyObservers()
            }
        }
    }

    // MARK: - Новости: издания и сводки

    /// Добавленные издания: ссылка, заголовок и сводка с самой страницы.
    private(set) var newsDigests: [NewsDigest] = []
    private let newsDigestKey = "nora_news_digests"

    func loadNewsDigests() {
        if Monitor.isDemo {
            newsDigests = [NewsDigest(id: "demo-d1", url: "https://example.com/tech", title: "Технологии недели",
                                      summary: "", added: Date(),
                                      items: ["Вышли обновления macOS и iOS с новыми функциями для заметок.",
                                              "Крупные компании договорились о едином стандарте зарядки.",
                                              "Стартап показал умные очки с переводом речи в реальном времени."],
                                      isPinned: true)]
            return
        }
        guard let data = defaults.data(forKey: newsDigestKey),
              let items = try? JSONDecoder().decode([NewsDigest].self, from: data) else { return }
        newsDigests = items.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.added > $1.added
        }
    }

    private func saveNewsDigests() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(newsDigests) {
            defaults.set(data, forKey: newsDigestKey)
        }
    }

    /// Добавляет издание по ссылке: на сайт, раздел или прямо на RSS.
    /// Ленту ищем сами; если её нет — заголовки берём со страницы.
    @discardableResult
    func addNewsSource(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "Вставьте ссылку на издание." }
        if !value.lowercased().hasPrefix("http") { value = "https://" + value }
        guard let url = URL(string: value), let host = url.host, host.contains(".") else {
            return "Это не похоже на ссылку."
        }
        let outlet = NewsOutlet(id: UUID().uuidString, name: host.replacingOccurrences(of: "www.", with: ""),
                                site: value, feed: nil, added: Date())
        if let existing = newsOutlets.first(where: { $0.site == value || $0.feed == value }) {
            lastAddedOutlet = existing.id
            return "Это издание уже добавлено."
        }
        let firstUnpinned = newsOutlets.firstIndex { !$0.pinned } ?? newsOutlets.count
        newsOutlets.insert(outlet, at: firstUnpinned)
        saveNewsOutlets()
        lastAddedOutlet = outlet.id
        logCommand("Новости: издание +" + outlet.host)
        refreshOutlet(outlet.id)
        return "Ищу заголовки: " + outlet.host + "…"
    }

    /// Закрепляет/открепляет издание: закреплённые держатся вверху.
    func togglePinNewsDigest(_ index: Int) {
        guard newsDigests.indices.contains(index) else { return }
        newsDigests[index].isPinned = !newsDigests[index].pinned
        newsDigests.sort {
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.added > $1.added
        }
        saveNewsDigests()
    }

    func removeNewsDigest(_ index: Int) {
        guard newsDigests.indices.contains(index) else { return }
        let removed = newsDigests.remove(at: index)
        saveNewsDigests()
        logCommand("Новости: издание −" + removed.url)
    }

    /// Обновляет все сводки: перечитывает страницы.
    func refreshNewsDigests() {
        let sources = newsDigests
        guard !sources.isEmpty else { return }
        DispatchQueue.global().async { [weak self] in
            var updated: [NewsDigest] = []
            for source in sources {
                guard let url = URL(string: source.url) else { continue }
                var item = source
                if let data = NewsDigestLoader.fetch(url, timeout: 8) {
                    let text = NewsDigestLoader.decode(data)
                    let extracted = NewsDigestLoader.extract(html: text, fallbackTitle: url.host ?? source.url)
                    if !extracted.summary.isEmpty {
                        item.title = extracted.title
                        item.summary = extracted.summary
                        item.items = extracted.items
                        item.added = Date()
                    }
                }
                updated.append(item)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.newsDigests = updated
                self.saveNewsDigests()
                self.toast("Сводки обновлены")
            }
        }
    }

    /// Разбор RSS-ленты. Вынесено из сетевого кода отдельной функцией,
    /// чтобы разбор можно было проверить на готовом тексте.
    static func parseFeed(_ xml: String, limit: Int = 12) -> [NewsItem] {
        func clean(_ text: String) -> String {
            text.replacingOccurrences(of: "<![CDATA[", with: "")
                .replacingOccurrences(of: "]]>", with: "")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&#39;", with: "'")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let options: NSRegularExpression.Options = [.dotMatchesLineSeparators]
        guard let itemRegex = try? NSRegularExpression(pattern: "<item>(.*?)</item>", options: options),
              let entryRegex = try? NSRegularExpression(pattern: "<entry>(.*?)</entry>", options: options),
              let titleRegex = try? NSRegularExpression(pattern: "<title>(.*?)</title>", options: options),
              let linkRegex = try? NSRegularExpression(pattern: "<link.*?>(.*?)</link>|<link[^>]*href=[\"']([^\"']+)[\"']", options: options)
        else { return [] }

        let ns = xml as NSString

        // Собираем список «записей»: либо RSS <item>, либо Atom <entry>.
        let itemBlocks = itemRegex.matches(in: xml, options: [],
                                           range: NSRange(location: 0, length: ns.length))
        let entryBlocks = itemBlocks.isEmpty
            ? entryRegex.matches(in: xml, options: [], range: NSRange(location: 0, length: ns.length))
            : []

        var blocks = itemBlocks
        if blocks.isEmpty { blocks = entryBlocks }
        var result: [NewsItem] = []
        for match in blocks.prefix(limit)
        where match.range(at: 1).location != NSNotFound {
            let block = ns.substring(with: match.range(at: 1))
            let bns = block as NSString
            let full = NSRange(location: 0, length: bns.length)

            var title = ""
            if let found = titleRegex.firstMatch(in: block, options: [], range: full) {
                // Атом записывает title как <title>…</title> — стиль общий.
                let r = found.range(at: 1)
                if r.location != NSNotFound {
                    title = clean(bns.substring(with: r))
                }
            }
            var link = ""
            if let found = linkRegex.firstMatch(in: block, options: [], range: full) {
                // Либо текст внутри <link>…</link> (RSS/Atom), либо href="…".
                let textRange = found.range(at: 1)
                let hrefRange = found.range(at: 2)
                if textRange.location != NSNotFound, textRange.length > 0 {
                    link = clean(bns.substring(with: textRange))
                } else if hrefRange.location != NSNotFound {
                    let raw = bns.substring(with: hrefRange)
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    link = trimmed.hasPrefix("http") ? trimmed : ""
                }
            }
            if !title.isEmpty {
                result.append(NewsItem(title: title, link: link))
            }
        }
        return result
    }

    /// Адрес для wttr.in. Собираем через URLComponents: раньше он склеивался
    /// строкой с русскими словами, URL(string:) возвращал nil, и погода
    /// не загружалась никогда.
    static func weatherURL(city: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "wttr.in"
        components.path = "/" + city
        components.queryItems = [
            URLQueryItem(name: "format", value: "%l: %c %t, ветер %w, влажность %h"),
            URLQueryItem(name: "lang", value: "ru"),
        ]
        return components.url
    }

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

    private func toastWithUndo(_ text: String) {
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

    // MARK: - Сеть

    /// Синхронный запрос с настоящим таймаутом.
    /// Раньше использовался Data(contentsOf:) — у него таймаут около минуты,
    /// и поток висел, не давая показать ошибку.
    private func fetchSync(_ urlString: String, timeout: TimeInterval = 8) -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("NoraDesktop/0.0.1", forHTTPHeaderField: "User-Agent")

        let semaphore = DispatchSemaphore(value: 0)
        var received: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            received = data
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + timeout + 1)
        return received
    }

    // MARK: - Погода (wttr.in, без ключей)

    private(set) var weatherCity = "Москва"
    private(set) var weatherText = ""
    private(set) var weatherLoading = false
    private(set) var weatherUpdated: Date?
    private(set) var weatherError: String?
    /// Подробный прогноз (wttr.in, формат j1): сейчас, по часам и на три дня.
    private(set) var weatherReport: WeatherReport?

    func setWeatherCity(_ city: String) {
        let value = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        weatherCity = value
        defaults.set(value, forKey: "nora_city")
        refreshWeather()
    }

    func refreshWeather() {
        guard !weatherLoading else { return }
        weatherLoading = true
        weatherError = nil
        let city = weatherCity
        // Снимки и самотест не зависят от сети: примерный прогноз.
        if Monitor.isDemo {
            weatherReport = WeatherReport.demo(city: city)
            weatherText = "\(city): ☀️ +8°C, ветер 3 м/с, влажность 44%"
            weatherLoading = false
            weatherUpdated = Date()
            return
        }
        DispatchQueue.global().async { [weak self] in
            var text = ""
            if let url = Monitor.weatherURL(city: city),
               let data = self?.fetchSync(url.absoluteString, timeout: 8),
               let raw = String(data: data, encoding: .utf8) {
                text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var report: WeatherReport?
            if let url = WeatherReport.url(city: city),
               let data = self?.fetchSync(url.absoluteString, timeout: 8) {
                report = WeatherReport.parse(data, city: city)
            }
            // wttr.in не ответил — берём прогноз у Open-Meteo.
            if report == nil || text.isEmpty || text.hasPrefix("<") || text.lowercased().contains("unknown"),
               let backup = WeatherReport.openMeteo(city: city, fetch: { self?.fetchSync($0, timeout: 8) }) {
                report = backup
                text = backup.shortText
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.weatherLoading = false
                guard city == self.weatherCity else {
                    self.refreshWeather()
                    return
                }
                if let report { self.weatherReport = report }
                let validText = !text.isEmpty && !text.hasPrefix("<") && !text.lowercased().contains("unknown")
                self.weatherText = validText ? text : report?.shortText ?? ""
                if report != nil {
                    self.weatherUpdated = Date()
                } else {
                    self.weatherError = validText ? "Доступна только сводка текущей погоды." : "Источник погоды не ответил."
                }
                if !validText, report == nil { self.toast("Источник погоды не ответил. Попробуйте позже") }
            }
        }
    }

    // MARK: - Конвертер

    private var rates: [String: Double] = [:]
    private(set) var ratesUpdated: Date?
    private(set) var ratesLoading = false

    /// Курс валютной пары, например rate("USD", "RUB") — сколько RUB за 1 USD.
    func rate(_ from: String, _ to: String) -> Double? {
        guard let src = rates[from], let dst = rates[to], src > 0 else { return nil }
        /* Курсы приходят с базой RUB: rates[X] — сколько X за 1 рубль.
           «Сколько Y за 1 X» = rates[Y] / rates[X]. Раньше делилось
           наоборот, и «100 долларов» давало 1.2 рубля. */
        return dst / src
    }

    /// Валюта, к которой показываем курс в виджете «Курс». По умолчанию USD.
    private static let rateCurrencies = ["USD", "EUR", "CNY", "KZT", "TRY", "PLN"]

    /// Выбранная валюта для виджета курса (RUB = база).
    var rateCurrency: String {
        get { defaults.string(forKey: "nora_rate_currency") ?? "USD" }
        set {
            let value = Self.rateCurrencies.contains(newValue) ? newValue : "USD"
            defaults.set(value, forKey: "nora_rate_currency")
        }
    }

    /// Доступные валюты для выбора.
    static var rateCurrenciesList: [String] { rateCurrencies }

    private static let unitTable: [String: Double] = [
        "км": 1000, "километр": 1000, "километров": 1000, "километрах": 1000,
        "м": 1, "метр": 1, "метров": 1, "метрах": 1,
        "см": 0.01, "сантиметр": 0.01, "сантиметров": 0.01, "сантиметрах": 0.01,
        "мм": 0.001, "миллиметр": 0.001, "миллиметров": 0.001, "миллиметрах": 0.001,
        "миля": 1609.344, "мили": 1609.344, "миль": 1609.344, "милях": 1609.344,
        "кг": 1, "килограмм": 1, "килограммов": 1, "килограммах": 1,
        "г": 0.001, "грамм": 0.001, "граммов": 0.001, "граммах": 0.001,
        "фунт": 0.4535924, "фунта": 0.4535924, "фунтов": 0.4535924, "фунтах": 0.4535924,
    ]

    private static let currencyTable: [String: String] = [
        "доллар": "USD", "доллара": "USD", "долларов": "USD", "долларах": "USD", "usd": "USD",
        "рубль": "RUB", "рубля": "RUB", "рублей": "RUB", "рублях": "RUB", "rub": "RUB",
        "евро": "EUR", "eur": "EUR",
        "юань": "CNY", "юаня": "CNY", "юаней": "CNY", "юанях": "CNY", "cny": "CNY",
        "тенге": "KZT", "лира": "TRY", "лир": "TRY", "лирах": "TRY", "try": "TRY",
        "злотый": "PLN", "pln": "PLN",
    ]

    func refreshRates() {
        guard !ratesLoading else { return }
        if Monitor.isDemo {
            rates = ["RUB": 1, "USD": 0.0125, "EUR": 0.0108, "CNY": 0.089, "KZT": 6.1, "TRY": 0.42, "PLN": 0.047]
            ratesUpdated = Date()
            return
        }
        ratesLoading = true
        DispatchQueue.global().async { [weak self] in
            var table: [String: Double] = [:]
            if let data = self?.fetchSync("https://open.er-api.com/v6/latest/RUB", timeout: 8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let values = json["rates"] as? [String: Double] {
                table = values
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if !table.isEmpty {
                    self.rates = table
                    self.rates["RUB"] = 1
                    self.ratesUpdated = Date()
                }
                self.ratesLoading = false
            }
        }
    }

    /// Понимает «100 долларов в рублях» и «5 км в милях».
    func convert(_ raw: String) -> String {
        let text = raw.lowercased().replacingOccurrences(of: ",", with: ".")
        let pattern = "([0-9]+(?:\\.[0-9]+)?)\\s*([а-яa-z]+)\\s+в\\s+([а-яa-z]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, options: [],
                                           range: NSRange(location: 0, length: (text as NSString).length)),
              match.numberOfRanges == 4 else {
            return "Формат: «100 долларов в рублях» или «5 км в милях»."
        }
        let ns = text as NSString
        let value = Double(ns.substring(with: match.range(at: 1))) ?? 0
        let from = ns.substring(with: match.range(at: 2))
        let to = ns.substring(with: match.range(at: 3))

        if let a = Self.unitTable[from], let b = Self.unitTable[to] {
            let result = value * a / b
            return String(format: "%.4g %@ = %.4g %@", value, from, result, to)
        }

        if let src = Self.currencyTable[from], let dst = Self.currencyTable[to] {
            guard let srcRate = rates[src], let dstRate = rates[dst] else {
                refreshRates()
                return "Курсы ещё загружаются. Повторите через секунду."
            }
            /* Перевод value единиц src в dst: value * (курс dst к рублю) /
               (курс src к рублю). Раньше делилось наоборот — «100 долларов»
               давало 1.2 рубля. */
            guard srcRate > 0 else { return "Курс \(src) недоступен." }
            let result = value * dstRate / srcRate
            return String(format: "%.2f %@ = %.2f %@", value, src, result, dst)
        }

        return "Не понял единицы: «\(from)» или «\(to)»."
    }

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

    // MARK: - Таймеры

    struct TimerItem: Codable {
        var id: String
        var title: String
        var total: Double
        var remaining: Double
        var running: Bool
        var fired: Bool = false
    }

    private(set) var timers: [TimerItem] = []
    private var deadlines = TimerDeadlines()

    private func syncTimer(_ timer: TimerItem, now: Date = Date()) {
        if timer.running && !timer.fired {
            deadlines.start(timer.id, remaining: timer.remaining, now: now)
        } else {
            deadlines.stop(timer.id)
        }
    }

    func addTimer(title: String, seconds: Double) {
        guard seconds.isFinite, seconds < Double(Int.max) else { return }
        let value = max(seconds, 1)
        timers.append(TimerItem(id: UUID().uuidString, title: title,
                                total: value, remaining: value, running: true))
        if let item = timers.last { syncTimer(item) }
        saveTimers()
        logCommand("Таймер: " + title)
        toast("Запущен: " + title)
    }

    func toggleTimer(_ index: Int) {
        guard timers.indices.contains(index) else { return }
        if timers[index].running,
           let remaining = deadlines.remaining(timers[index].id, total: timers[index].total, now: Date()) {
            guard remaining > 0 else { return }
            timers[index].remaining = remaining
        }
        if timers[index].remaining <= 0 {
            timers[index].remaining = timers[index].total
            timers[index].fired = false
            timers[index].running = true
        } else {
            timers[index].running.toggle()
        }
        syncTimer(timers[index])
        saveTimers()
    }

    /// «Повторить» на плашке сработавшего таймера.
    func restartTimer(id: String) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        timers[index].remaining = timers[index].total
        timers[index].fired = false
        timers[index].running = true
        syncTimer(timers[index])
        saveTimers()
        toast("Таймер «\(timers[index].title)» запущен снова")
    }

    func resetTimer(_ index: Int) {
        guard timers.indices.contains(index) else { return }
        timers[index].remaining = timers[index].total
        timers[index].fired = false
        syncTimer(timers[index])
        saveTimers()
    }

    func removeTimer(_ index: Int) {
        guard timers.indices.contains(index) else { return }
        let removed = timers.remove(at: index)
        deadlines.stop(removed.id)
        pushUndo(.timer(item: removed, index: index))
        saveTimers()
        toastWithUndo("Таймер удалён: " + removed.title)
        notifyTimersChanged()
    }

    /// Сообщает экранам, что список таймеров изменился (добавлен/удалён).
    /// Раньше экран полагался на собственный счётчик изменений, и удалённый
    /// таймер иногда застревал на месте — подписки не хватало.
    private func notifyTimersChanged() {
        for observer in observers { observer(self) }
    }

    /// Тик обновляет экран. После сна или задержки главного потока проверяем реальный срок.
    @MainActor
    private func checkTimers() {
        let now = Date()
        var finished: [TimerItem] = []
        for i in timers.indices where timers[i].running && !timers[i].fired {
            let item = timers[i]
            guard let left = deadlines.remaining(item.id, total: item.total, now: now) else {
                syncTimer(item, now: now)
                continue
            }
            timers[i].remaining = left
            guard left == 0 else { continue }
            timers[i].running = false
            timers[i].fired = true
            deadlines.stop(item.id)
            finished.append(timers[i])
        }
        guard !finished.isEmpty else { return }
        saveTimers()
        for item in finished {
            logCommand("Таймер сработал: " + item.title)
            TimerAlert.show(title: item.title, timerID: item.id)
        }
    }

    private func saveTimers() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(timers) { defaults.set(data, forKey: "nora_timers") }
        if let data = try? JSONEncoder().encode(deadlines) { defaults.set(data, forKey: "nora_timer_deadlines") }
    }
    private func loadTimers() {
        if Monitor.isDemo {
            let preview = InterfaceLayout.active == .pistachio
            timers = [
                TimerItem(id: "demo-tea", title: "Чай", total: 300, remaining: 184, running: true),
                TimerItem(id: "demo-focus", title: preview ? "Фокус" : "Фокус-сессия", total: 1500, remaining: preview ? 1498 : 1500, running: preview),
                TimerItem(id: "demo-oven", title: "Духовка", total: 600, remaining: 0, running: false, fired: true),
            ]
            return
        }
        if let data = defaults.data(forKey: "nora_timers"),
           let items = try? JSONDecoder().decode([TimerItem].self, from: data) { timers = items }
        let stored = defaults.data(forKey: "nora_timer_deadlines").flatMap {
            try? JSONDecoder().decode(TimerDeadlines.self, from: $0)
        }
        let now = Date()
        deadlines = stored ?? TimerDeadlines()
        for i in timers.indices where timers[i].running && !timers[i].fired {
            let item = timers[i]
            if let left = deadlines.remaining(item.id, total: item.total, now: now) {
                timers[i].remaining = left
            } else {
                syncTimer(item, now: now)
            }
        }
        if !timers.isEmpty { saveTimers() }
    }

    // MARK: - Будильник с плавным подъёмом громкости

    struct AlarmItem: Codable {
        var id: String
        var time: Date
        var label: String
        var enabled: Bool = true
        /// За сколько секунд громкость плавно доходит до максимума.
        var fade: Double = 20
        var repeatDaily: Bool = true
        /// Будить музыкой: nil — мелодией, "wave" — «Волной», иначе id плейлиста.
        var music: String?
    }

    private(set) var alarms: [AlarmItem] = []
    private(set) var ringingAlarm: String?
    private var volumeBeforeAlarm: Double?
    private var alarmStart: Date?
    private var alarmFade: Double = 20

    var isAlarmRinging: Bool { ringingAlarm != nil }

    func addAlarm(at date: Date, label: String, daily: Bool = true, music: String? = nil) {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        var item = AlarmItem(id: UUID().uuidString, time: date, label: name.isEmpty ? "Будильник" : name, repeatDaily: daily)
        item.music = music
        // Музыка разгоняется дольше мелодии — минута от тихого к громкому.
        if music != nil { item.fade = 60 }
        alarms.append(item)
        alarms.sort { $0.time < $1.time }
        saveAlarms()
        logCommand("Будильник: " + name)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm"
        toast("Будильник на \(formatter.string(from: date))")
    }

    func removeAlarm(_ index: Int) {
        guard alarms.indices.contains(index) else { return }
        let removed = alarms.remove(at: index)
        pushUndo(.alarm(item: removed, index: index))
        saveAlarms()
        toastWithUndo("Удалено: " + removed.label)
    }

    func setAlarmMusic(_ index: Int, _ music: String?) {
        guard alarms.indices.contains(index) else { return }
        alarms[index].music = music
        alarms[index].fade = music == nil ? 20 : 60
        saveAlarms()
    }

    func setAlarmEnabled(_ index: Int, _ on: Bool) {
        guard alarms.indices.contains(index) else { return }
        let now = Date()
        if on, !alarms[index].enabled, alarms[index].time <= now {
            guard let next = AlarmSchedule.nextOccurrence(of: alarms[index].time, after: now) else { return }
            alarms[index].time = next
        }
        alarms[index].enabled = on
        saveAlarms()
    }

    @MainActor
    private func checkAlarm() {
        if ringingAlarm != nil {
            rampVolume()
            return
        }
        let now = Date()
        guard let index = alarms.firstIndex(where: { $0.enabled && $0.time <= now }) else { return }
        let due = alarms[index]
        if due.repeatDaily, let next = AlarmSchedule.nextOccurrence(of: due.time, after: now) {
            alarms[index].time = next
        } else {
            alarms[index].enabled = false
        }
        saveAlarms()
        startRinging(due)
    }

    @MainActor
    private func startRinging(_ alarm: AlarmItem) {
        ringingAlarm = alarm.label
        alarmStart = Date()
        alarmFade = max(1, alarm.fade)
        volumeBeforeAlarm = volume
        logCommand("Будильник сработал: " + alarm.label)
        // Плашка сверху со своей мелодией: «Выключить» или «Через 9 мин».
        TimerAlert.show(title: alarm.label, timerID: alarm.id, kind: .alarm)
        ringingMusic = alarm.music
        // Будильник с музыкой: вместо мелодии — трек, громкость с тихой до обычной за минуту.
        if let music = alarm.music {
            Ringtones.stop()
            alarmRampFrom = 0.06
            alarmRampTo = max(0.35, min(0.8, volumeBeforeAlarm ?? 0.5))
            setVolume(alarmRampFrom ?? 0.06)
            if music == "wave" {
                _ = startWave()
            } else if let index = playlists.firstIndex(where: { $0.id == music }) {
                _ = playPlaylist(at: index, startingAt: shuffleEnabled ? Int.random(in: 0..<max(1, playlists[index].tracks.count)) : 0)
            } else {
                _ = startWave()
            }
        } else {
            alarmRampFrom = nil
            alarmRampTo = nil
        }
    }

    private var alarmRampFrom: Double?
    private var alarmRampTo: Double?

    /// Плавный подъём: от той громкости, что была, до полной за `fade` секунд (с музыкой — от тихой до обычной).
    private func rampVolume() {
        guard let start = alarmStart else { return }
        let progress = min(1, Date().timeIntervalSince(start) / alarmFade)
        if let from = alarmRampFrom, let to = alarmRampTo {
            setVolume(from + (to - from) * progress)
            return
        }
        guard let from = volumeBeforeAlarm else { return }
        setVolume(from + (1 - from) * progress)
    }

    /// «Через 9 минут»: будильник замолкает и прозвонит снова.
    func snoozeAlarm() {
        let label = ringingAlarm ?? "Будильник"
        let music = ringingMusic
        // Будильник с музыкой: на девять минут музыка замолкает.
        if music != nil, isPlaying { togglePlay() }
        stopAlarm()
        addAlarm(at: Date().addingTimeInterval(9 * 60), label: label, daily: false, music: music)
    }

    private var ringingMusic: String?

    func stopAlarm() {
        Ringtones.stop()
        ringingAlarm = nil
        alarmStart = nil
        // С музыкой громкость остаётся той, до которой разогналась, — музыка играет дальше.
        if alarmRampTo != nil {
            alarmRampFrom = nil
            alarmRampTo = nil
            volumeBeforeAlarm = nil
        } else if let before = volumeBeforeAlarm {
            setVolume(before)
            volumeBeforeAlarm = nil
        }
        logCommand("Будильник выключен")
        toast("Будильник выключен")
    }

    private func saveAlarms() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(alarms) { defaults.set(data, forKey: "nora_alarms") }
    }
    private func loadAlarms() {
        if Monitor.isDemo {
            let cal = Calendar.current
            func at(_ hour: Int, _ minute: Int) -> Date {
                let today = cal.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
                return today > Date() ? today : (cal.date(byAdding: .day, value: 1, to: today) ?? today)
            }
            alarms = [
                AlarmItem(id: "demo-wake", time: at(7, 30), label: "Подъём"),
                AlarmItem(id: "demo-gym", time: at(18, 45), label: "Спортзал", repeatDaily: false),
                AlarmItem(id: "demo-weekend", time: at(10, 0), label: "Выходные", enabled: false),
            ].sorted { $0.time < $1.time }
            return
        }
        if let data = defaults.data(forKey: "nora_alarms"),
           let items = try? JSONDecoder().decode([AlarmItem].self, from: data) { alarms = items }
    }

    // MARK: - Дела (список задач)

    struct TodoItem: Codable, Equatable {
        var id: String
        var text: String
        var due: Date?
        /// 0 — низкий, 1 — обычный, 2 — важное
        var priority: Int = 1
        var done: Bool = false
        var completedAt: Date? = nil
        var repeatRule: TodoRepeatRule? = nil
        var project: String? = nil
    }

    var todoProjects: [String] {
        TodoProjectHelper.uniqueProjects(from: todos.map(\.project))
    }

    private(set) var todos: [TodoItem] = []
    static let priorityNames = ["низкий", "обычный", "важное"]

    // MARK: - Календарь: события Норы

    struct EventItem: Codable, Equatable {
        var id: String
        var title: String
        /// Начало — какой день и время (для сравнения используется дата).
        var start: Date
        var allDay: Bool = true
    }

    private(set) var events: [EventItem] = []

    /// События на конкретную дату, отсортированные по времени.
    func events(on day: Date) -> [EventItem] {
        let cal = Calendar.current
        let target = cal.startOfDay(for: day)
        return events
            .filter { cal.isDate($0.start, inSameDayAs: target) }
            .sorted { $0.start < $1.start }
    }

    func addEvent(_ title: String, on day: Date, allDay: Bool = true) {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        events.append(EventItem(id: UUID().uuidString, title: value, start: day, allDay: allDay))
        saveEvents()
        toast("Добавлено: " + value)
    }

    func removeEvent(at index: Int) {
        guard events.indices.contains(index) else { return }
        let removed = events.remove(at: index)
        pushUndo(.event(item: removed, index: index))
        saveEvents()
        toastWithUndo("Удалено: " + removed.title)
    }

    private func saveEvents() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(events) { defaults.set(data, forKey: "nora_events") }
    }
    private func loadEvents() {
        if Monitor.isDemo {
            let cal = Calendar.current
            func day(_ offset: Int, _ hour: Int = 0) -> Date {
                let base = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date())) ?? Date()
                return cal.date(byAdding: .hour, value: hour, to: base) ?? base
            }
            if InterfaceLayout.active == .pistachio {
                events = [
                    EventItem(id: "demo-e1", title: "Встреча с командой", start: day(0, 15), allDay: false),
                    EventItem(id: "demo-e2", title: "Тренировка", start: day(0, 17).addingTimeInterval(1800), allDay: false),
                    EventItem(id: "demo-e3", title: "Ужин с друзьями", start: day(0, 20), allDay: false)
                ]
                return
            }
            events = [
                EventItem(id: "demo-e1", title: "Созвон с командой", start: day(0, 11)),
                EventItem(id: "demo-e2", title: "Забрать посылку", start: day(0, 18)),
                EventItem(id: "demo-e3", title: "День рождения Ани", start: day(2)),
                EventItem(id: "demo-e4", title: "Стоматолог", start: day(5, 9)),
                EventItem(id: "demo-e5", title: "Поездка на дачу", start: day(9)),
            ]
            return
        }
        if let data = defaults.data(forKey: "nora_events"),
           let stored = try? JSONDecoder().decode([EventItem].self, from: data) {
            events = stored
        }
    }

    var openTodoCount: Int { todos.filter { !$0.done }.count }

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

    @discardableResult
    func savePlannedTask(_ raw: String) -> String {
        let important = raw.lowercased().hasPrefix("важно ") || raw.hasPrefix("! ")
        let text = important ? String(raw.dropFirst(raw.hasPrefix("! ") ? 2 : 6)) : raw
        switch ReminderSchedule.parse(text, now: Date(), calendar: .current) {
        case .scheduled(let event):
            guard !event.text.isEmpty else { return "Уточните название дела." }
            guard let id = addTodo(event.text, due: event.due, priority: important ? 2 : 1) else {
                return "Уточните название дела."
            }
            addReminder(event.text, at: event.due, weekly: event.weekly, todoID: id)
            return "Добавила «\(event.text)». Напомню \(event.due.formatted(date: .abbreviated, time: .shortened))"
                + (event.weekly == nil ? "." : " и затем каждую неделю.")
        case .invalid: return "Проверьте время, например «завтра в 10 позвонить маме»."
        case .unspecified:
            addTodo(text, due: nil, priority: important ? 2 : 1)
            return "Добавила в дела «\(text)»."
        }
    }

    @discardableResult
    func addTodo(_ text: String, due: Date?, priority: Int, repeatRule: TodoRepeatRule? = nil, project: String? = nil) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let id = UUID().uuidString
        todos.append(TodoItem(id: id, text: value, due: due,
                              priority: min(max(priority, 0), 2),
                              repeatRule: repeatRule == TodoRepeatRule.none ? nil : repeatRule,
                              project: TodoProjectHelper.normalize(project)))
        sortTodos()
        saveTodos()
        logCommand("Дело: " + value)
        toast("Добавлено: " + value)
        return id
    }

    func editTodo(_ id: String, text: String, due: Date?, priority: Int, repeatRule: TodoRepeatRule? = nil, project: String? = nil) {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = todos.firstIndex(where: { $0.id == id }) else { return }
        let previousDue = todos[index].due
        todos[index].text = title
        todos[index].due = due
        todos[index].priority = min(max(priority, 0), 2)
        if let repeatRule { todos[index].repeatRule = repeatRule == TodoRepeatRule.none ? nil : repeatRule }
        if let project { todos[index].project = TodoProjectHelper.normalize(project) }
        syncReminder(for: todos[index], rescheduled: due != previousDue)
        sortTodos()
        saveTodos()
        toast("Задача обновлена")
    }

    func toggleTodo(_ index: Int, done: Bool) {
        guard todos.indices.contains(index), todos[index].done != done else { return }
        todos[index].done = done
        todos[index].completedAt = done ? Date() : nil
        syncReminder(for: todos[index])
        DailyRoutine.done(todos[index].id, completed: done)
        if done, let nextDue = TodoRecurrencePlan.nextOccurrenceDue(
            currentDue: todos[index].due,
            completedAt: Date(),
            rule: todos[index].repeatRule
        ) {
            let current = todos[index]
            todos.append(TodoItem(
                id: UUID().uuidString,
                text: current.text,
                due: nextDue,
                priority: current.priority,
                done: false,
                completedAt: nil,
                repeatRule: current.repeatRule,
                project: current.project
            ))
        }
        sortTodos()
        saveTodos()
        if done, !Self.isDemo { NotificationCenter.default.post(name: .noraTodoCompleted, object: nil) }
    }

    private func syncReminder(for task: TodoItem, rescheduled: Bool = false) {
        guard let i = reminders.firstIndex(where: { $0.todoID == task.id }) else { return }
        var reminder = reminders[i]
        reminder.text = task.text
        if rescheduled, let due = task.due {
            reminder.due = due
            if reminder.weekly != nil {
                let calendar = Calendar.current
                reminder.weekly = .init(weekday: calendar.component(.weekday, from: due),
                                        hour: calendar.component(.hour, from: due),
                                        minute: calendar.component(.minute, from: due))
            }
        }
        if task.done || task.due == nil {
            if !reminder.done || rescheduled { reminder.pausedByTodo = true }
            reminder.done = true
        } else if rescheduled || reminder.pausedByTodo == true {
            let now = Date()
            if reminder.due <= now, let next = reminder.weekly?.next(after: now) { reminder.due = next }
            reminder.done = reminder.due <= now
            reminder.pausedByTodo = nil
        }
        reminders[i] = reminder
        saveReminders()
    }

    func removeTodo(_ index: Int) {
        guard todos.indices.contains(index) else { return }
        let removed = todos.remove(at: index)
        let linked = reminders.firstIndex { $0.todoID == removed.id }.map { reminders.remove(at: $0) }
        if linked != nil { saveReminders() }
        pushUndo(.todo(item: removed, index: index, reminder: linked))
        saveTodos()
        toastWithUndo("Дело удалено: " + removed.text)
    }

    /// Незакрытые идут первыми, дальше — по важности, затем по сроку.
    private func sortTodos() {
        todos.sort { a, b in
            if a.done != b.done { return !a.done }
            if a.priority != b.priority { return a.priority > b.priority }
            switch (a.due, b.due) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return false
            }
        }
    }

    private func saveTodos() {
        if Monitor.isDemo { return }
        if let data = try? JSONEncoder().encode(todos) { defaults.set(data, forKey: "nora_todos") }
    }
    private func loadTodos() {
        if Monitor.isDemo {
            let cal = Calendar.current
            let today = cal.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
            if InterfaceLayout.active == .pistachio {
                func clock(_ h: Int, _ m: Int) -> Date? { cal.date(bySettingHour: h, minute: m, second: 0, of: today) }
                todos = [
                    TodoItem(id: "t1", text: "Проверить макеты Nora Desktop", due: clock(15, 0)),
                    TodoItem(id: "t2", text: "Созвониться с командой", due: clock(16, 30)),
                    TodoItem(id: "t3", text: "Настроить свет в гостиной", due: clock(19, 0)),
                    TodoItem(id: "t4", text: "Подготовить заметки к встрече", due: clock(12, 20), done: true),
                    TodoItem(id: "t5", text: "Загрузить исходники логотипа", due: clock(13, 47), done: true)
                ]
                return
            }
            todos = [
                TodoItem(id: "t1", text: "Подготовить отчёт", due: today, priority: 2),
                TodoItem(id: "t2", text: "Оплатить интернет", due: cal.date(byAdding: .day, value: -1, to: today), priority: 1),
                TodoItem(id: "t3", text: "Купить билеты на поезд", due: cal.date(byAdding: .day, value: 3, to: today), priority: 1),
                TodoItem(id: "t4", text: "Разобрать почту", due: nil, priority: 0),
                TodoItem(id: "t5", text: "Обновить резюме", due: nil, priority: 1, done: true),
            ]
            sortTodos()
            return
        }
        if let data = defaults.data(forKey: "nora_todos"),
           let items = try? JSONDecoder().decode([TodoItem].self, from: data) { todos = items }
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

    private enum UndoRecord {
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

    private func pushUndo(_ record: UndoRecord) {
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

    // MARK: - Голос: Нора слушает и отвечает

    private let speaker = AVSpeechSynthesizer()
    /// Проигрыватель для нейроголоса: речь приходит готовым файлом.
    private var neuralPlayer: AVAudioPlayer?
    /// Номер текущего ответа: старый синтез не должен перебивать новый.
    private var voiceGeneration = 0
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))
    private var audioEngine: AVAudioEngine?
    /// Новый движок распознавания (macOS 26+): на свежих системах старый
    /// SFSpeechRecognizer часто возвращает пустоту — Нора «не слышала».
    private var modernSpeech: AnyObject?
    /// Копия PCM потока для окончательной локальной расшифровки Whisper.
    private var whisperRecorder: WhisperSpeech.Recorder?
    /// Ждём финальный результат распознавания после остановки.
    private var pendingCompletion = false
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    /// Ставился ли тап на микрофон: снимать его можно только если он был.
    private var tapInstalled = false
    /// Наблюдатель за сменой аудиовхода — чтобы не копились при перезапусках.
    private var configObserver: NSObjectProtocol?

    private(set) var isListening = false
    /// Разговор за сессию: что сказали и что Нора ответила (для экрана «Ассистент»).
    struct VoiceExchange {
        let id = UUID()
        let said: String
        var reply: String
        let date: Date
        /// Ответ ещё готовится: просьбу выполняет ИИ-помощник.
        var pending = false
        /// Что помощник делал по ходу: «AppleScript: открываю Safari».
        var steps: [String] = []
        /// Прикреплённые файлы — видны в пузыре сообщения.
        var attachments: [URL] = []
        var chatError: String? = nil
        var canRetryChat = false
        var branch: ChatBranch?
        /// Только для следующей реплики в живом чате. Не записывается в архив.
        var timeQuestion: LocalRequest.Question? = nil
        // Search results are local UI state. Never include these paths in AI context or the archive.
        var fileResults: [PistachioFileResult] = []
        var timerID: String? = nil
    }

    private var activeFileSearch: UUID?
    private(set) var voiceHistoryRevision = 0
    private(set) var voiceHistory: [VoiceExchange] = Monitor.demoVoiceHistory {
        didSet { voiceHistoryRevision += 1 }
    }

    /// Служебно: NORA_CHAT_DEMO_HISTORY=<n> — длинная демо-история для замера отрисовки ленты.
    static var demoVoiceHistory: [VoiceExchange] {
        guard isDemo else { return [] }
        if InterfaceLayout.active == .pistachio && ProcessInfo.processInfo.environment["NORA_CHAT_DEMO_HISTORY"] == nil {
            let now = Date()
            let folder = URL(fileURLWithPath: "/tmp/Документы/Nora", isDirectory: true)
            let files = [PistachioFileResult(url: folder.appendingPathComponent("Nora Desktop.fig"),
                                             modified: now.addingTimeInterval(-2700), folder: false),
                         PistachioFileResult(url: folder.appendingPathComponent("Nora Mobile.fig"),
                                             modified: now.addingTimeInterval(-86400), folder: false)]
            return [
                VoiceExchange(said: "Нора, найди последний макет в Finder", reply: "Нашла два файла. Последним ты менял макет для macOS.",
                              date: now.addingTimeInterval(-65), fileResults: files),
                VoiceExchange(said: "Открой первый и поставь таймер на 25 минут", reply: "Открыла Nora Desktop.fig и запустила таймер.",
                              date: now.addingTimeInterval(-2), timerID: "demo-focus")
            ]
        }
        let samples: [(String, String, [String])] = [
            ("Нора, открой ютуб", "Открываю youtube.com.", []),
            ("Найди в Finder отчёт", "Ищу «отчёт» в Finder.", []),
            ("Таймер на 10 минут", "Таймер на 10 минут пошёл.", []),
            ("Сколько места занимают Загрузки и что там самое большое?",
             "Загрузки занимают 12 гигабайт, больше всего — видео «Отпуск.mov» на 4 гигабайта.",
             ["Команда: считаю размер папки Загрузки", "Команда: ищу самые большие файлы"]),
        ]
        let count = ProcessInfo.processInfo.environment["NORA_CHAT_DEMO_HISTORY"].flatMap(Int.init)
            ?? samples.count
        return (0..<max(0, count)).map { index in
            let sample = samples[index % samples.count]
            return VoiceExchange(said: sample.0, reply: sample.1,
                                 date: Date().addingTimeInterval(-TimeInterval((count - index) * 20)),
                                 steps: sample.2)
        }
    }

    private var voiceHistoryGeneration = UUID()
    private var textChatTask: Task<Void, Never>?

    /// Служебно: дописать демо-реплику — замер дописывания в ленте.
    func appendDemoExchange() {
        voiceHistory.append(VoiceExchange(said: "Замер потока", reply: "Ответ на замер потока.", date: Date()))
    }

    /// Служебно: правит последний ответ — проверка правки пузыря на месте.
    func editLastDemoReply() {
        guard !voiceHistory.isEmpty else { return }
        voiceHistory[voiceHistory.count - 1].reply += " Проверка правки."
    }

    func replaceChatSuffix(at index: Int, with rows: [VoiceExchange]) {
        guard !agentRunning, voiceHistory.indices.contains(index),
              !voiceHistory.contains(where: \.pending) else { return }
        voiceHistory.replaceSubrange(index..., with: rows)
        notifyObservers()
    }

    func clearVoiceHistory() {
        voiceHistoryGeneration = UUID()
        activeFileSearch = nil
        textChatTask?.cancel()
        textChatTask = nil
        agent?.cancel()
        agent = nil
        agentRunning = false
        activeAgentRemote = false
        remark = nil
        voiceHistory.removeAll()
    }

    /// Загрузить разговор из архива сайдбара «Ассистента» обратно в ленту.
    func loadVoiceHistory(_ exchanges: [VoiceExchange]) {
        voiceHistoryGeneration = UUID()
        activeFileSearch = nil
        textChatTask?.cancel()
        textChatTask = nil
        agent?.cancel()
        agent = nil
        agentRunning = false
        activeAgentRemote = false
        remark = nil
        voiceHistory = exchanges.filter { !$0.pending }.map { exchange in
            var restored = exchange
            restored.timeQuestion = nil
            restored.fileResults = []
            restored.timerID = nil
            return restored
        }
    }

    // MARK: - Ответ на реплику Норы

    /// Что Нора сказала сама, вне разговора, и когда. На это можно ответить у аватара.
    private var remark: (text: String, date: Date)?

    /// Реплика, на которую ещё можно ответить (сказана не дольше 10 минут назад).
    private var freshRemark: String? {
        guard let remark, Date().timeIntervalSince(remark.date) < 600 else { return nil }
        return remark.text
    }

    /// Нора сказала что-то сама — запоминаем, чтобы ответ «да» или «нет» был понятен.
    func noteRemark(_ text: String) {
        remark = (text, Date())
    }

    /// Ответ человека на реплику Норы: кнопкой («Да», «Нет», «Спасибо») или своими словами.
    func replyToRemark(_ reply: String) {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if freshRemark != nil {
            let now = Date()
            let key = "nora_pet_last_reply_reward"
            if now.timeIntervalSince(defaults.object(forKey: key) as? Date ?? .distantPast) >= 300 {
                defaults.set(now, forKey: key)
                petAffection = min(100, petAffection + 2)
                petLastTouched = now
                PetWindowController.syncAffectionVisibility()
            }
        }
        logCommand("Ответ на реплику: " + text)
        if handleTypedLocalCommand(text) {
            remark = nil
            speak(spokenAnswer)
            return
        }
        // С ИИ — он видит реплику в разговоре и понимает «да» как согласие на её предложение.
        if AIProviders.ready {
            startAgent(text)
            return
        }
        // Без ИИ: простые ответы — по-человечески, остальное — как обычная просьба.
        let low = text.lowercased()
        let quick: String?
        if ["да", "ага", "давай", "конечно", "хорошо"].contains(where: { low.hasPrefix($0) }) {
            quick = ["Отлично!", "Договорились!", "Хорошо!"].randomElement()
        } else if ["нет", "не надо", "не сейчас", "потом", "позже"].contains(where: { low.hasPrefix($0) }) {
            quick = ["Поняла, не буду.", "Хорошо, в другой раз.", "Ладно, не мешаю."].randomElement()
        } else if low.hasPrefix("спасибо") {
            quick = ["Пожалуйста!", "Всегда рада!"].randomElement()
        } else {
            quick = nil
        }
        remark = nil
        guard let quick else {
            handleTranscript(text)
            return
        }
        voiceHistory.append(VoiceExchange(said: text, reply: quick, date: Date()))
        spokenAnswer = quick
        speak(quick)
        notifyObservers()
    }

    // MARK: - ИИ-помощник (Claude)

    /// Сложные просьбы выполняет Claude: «найди самый большой файл в загрузках»,
    /// «создай на рабочем столе папку и положи туда скриншот».
    var agentEnabled: Bool {
        get { defaults.object(forKey: "nora_agent_enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_agent_enabled") }
    }

    var agentConfirmMode: AgentConfirm {
        get { AgentConfirm(rawValue: defaults.integer(forKey: "nora_agent_confirm")) ?? .risky }
        set { defaults.set(newValue.rawValue, forKey: "nora_agent_confirm") }
    }

    /// Помощник готов: есть ключ выбранного сервиса (или сервису ключ не нужен).
    var hasClaudeKey: Bool { AIProviders.ready }
    /// Настроение следующей реплики — для интонации голоса (берётся один раз).
    var nextMood: Mood?
    var agentAvailable: Bool { agentEnabled && hasClaudeKey && !Monitor.isDemo }
    private(set) var agentRunning = false
    private var agent: NoraAgent?
    private var activeAgentRemote = false

    /// Нужен ли для фразы помощник: простые команды Нора делает сама и мгновенно,
    /// а всё составное или незнакомое отдаёт Claude.
    func shouldUseAgent(_ raw: String) -> Bool {
        guard !isPersonalAction(raw), agentAvailable, localRequest(raw) == nil, requestedSection(raw) == nil,
              QuietModeCommand.parse(raw) == nil, ReminderSchedule.command(raw) == nil,
              DailyNoteCommand.parse(raw) == nil, ActionJournal.repeatName(raw) == nil, !LaunchShortcutActions.handles(raw) else { return false }
        // Уже умеет сама — ИИ не нужен, ответ мгновенный.
        if SkillBook.shared.match(raw) != nil || ScenarioStore.match(raw) != nil { return false }
        if case .openMusic? = VoiceCommands.parse(raw) { return false }
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let words = text.split(separator: " ").count
        let compound = [" и ", " потом ", " затем ", " после этого ", " а также ", ", "].contains { text.contains($0) }
        if compound || words > 8 { return true }
        return !handlesLocally(raw)
    }

    /// Поймёт ли фразу сама Нора — те же правила, что в answer(for:), но без действий.
    func handlesLocally(_ raw: String) -> Bool {
        if isPersonalAction(raw) || localRequest(raw) != nil || requestedSection(raw) != nil { return true }
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if QuietModeCommand.parse(raw) != nil || ReminderSchedule.command(raw) != nil || DailyNoteCommand.parse(raw) != nil { return true }
        if ActionJournal.repeatName(raw) != nil || LaunchShortcutActions.handles(raw) || folderSizeQuery(raw) != nil { return true }
        if let intent = VoiceCommands.parse(raw) {
            // «Открой первое видео из рекомендаций» — это не программа: такую просьбу делает ИИ-помощник.
            switch intent {
            case .openApp(let name), .quitApp(let name): return Monitor.findApplication(name) != nil
            default: return true
            }
        }
        if MemoryParser.intent(raw) != nil || ScenarioStore.match(raw) != nil || SkillBook.shared.match(raw) != nil { return true }
        let prefixes = ["добавь заметку ", "запиши заметку ", "запиши ", "купить ",
                        "в список покупок ", "добавь в покупки ", "добавь дело ", "дело ", "задача "]
        if prefixes.contains(where: { text.hasPrefix($0) }) { return true }
        // С подключённым ИИ приветствия и болтовню ведёт он — живо, как человек, а не заготовкой.
        let chat = ["привет", "здравствуй"]
        if chat.contains(where: { text.contains($0) }) { return !agentAvailable }
        let words = ["который час", "сколько времени", "погода", "что играет"]
        return text == "время" || words.contains { text.contains($0) }
    }

    private var telegramLocalReply: ((String) -> Void)?
    private var telegramLocalDeferred = false

    func answerFromTelegram(_ raw: String, completion: @escaping (String) -> Void) {
        if !Monitor.isDemo { NoraCharacter.shared.learn(raw) }
        telegramLocalReply = completion
        telegramLocalDeferred = false
        let reply = answer(for: raw)
        let deferred = telegramLocalDeferred
        telegramLocalReply = nil
        telegramLocalDeferred = false
        if !deferred { completion(reply) }
    }

    /// Ответ, который считается в фоне: сразу «Считаю…», потом настоящий — в разговор и вслух.
    func deferredAnswer(said: String, placeholder: String, work: @escaping () -> String) -> String {
        if let reply = telegramLocalReply {
            telegramLocalDeferred = true
            DispatchQueue.global(qos: .userInitiated).async {
                let result = work()
                DispatchQueue.main.async { reply(result) }
            }
            return placeholder
        }
        let generation = voiceHistoryGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            let reply = work()
            DispatchQueue.main.async {
                guard self.voiceHistoryGeneration == generation else { return }
                if let index = self.voiceHistory.lastIndex(where: { $0.said == said && $0.reply == placeholder }) {
                    self.voiceHistory[index].reply = reply
                }
                self.spokenAnswer = reply
                self.toast(reply)
                self.speak(reply)
                self.notifyObservers()
            }
        }
        return placeholder
    }

    /// Поручение из чата проходит с подтверждением каждого шага. Вложения и
    /// повтор отправки текстового ответа никогда не повышают права запроса.
    func startTextChat(_ request: String, attachments: [ChatAttachment] = [], retrying: UUID? = nil,
                       provider: AIProvider = AIProviders.current, effort: AITextStream.Effort = .automatic) {
        guard !agentRunning, AIProviders.isReady(provider) else { return }
        if agentEnabled, !Self.isDemo, !RemoteContext.fromTelegram, retrying == nil, attachments.isEmpty,
           LocalRequest.requestsTools(request) {
            startAgent(request, forceTools: true, provider: provider, fromChat: true)
            return
        }
        let key = AIProviders.key(of: provider) ?? ""
        let history = voiceHistory.filter { !$0.pending && $0.id != retrying && $0.chatError == nil && $0.branch?.needsAnswer != true }
        let context = ConversationContext.build(history.map { (said: $0.said, reply: $0.reply) })
        var exchange = VoiceExchange(said: request, reply: "", date: Date(), pending: true,
                                     attachments: attachments.map(\.url))
        if let index = voiceHistory.firstIndex(where: { $0.id == retrying }), index == voiceHistory.indices.last {
            exchange.branch = voiceHistory[index].branch
            exchange.branch?.needsAnswer = false
            voiceHistory[index] = exchange
        } else {
            voiceHistory.append(exchange)
        }
        let generation = voiceHistoryGeneration
        agentRunning = true
        activeAgentRemote = false
        voiceStatus = "Думаю…"

        textChatTask = Task { @MainActor [weak self] in
            func currentIndex() -> Int? {
                guard let self, self.voiceHistoryGeneration == generation else { return nil }
                return self.voiceHistory.firstIndex { $0.id == exchange.id && $0.pending }
            }

            let prompt = context.isEmpty ? request : "Недавний разговор:\n\(context)\n\nНовый запрос:\n\(request)"
            let input = await Task.detached(priority: .userInitiated) {
                let message = prompt + ChatAttachment.prompt(for: attachments)
                let images = attachments.compactMap(\.imageBlock)
                return images.isEmpty ? message as Any : [["type": "text", "text": message]] + images
            }.value

            do {
                let answer = try await AITextStream.run(
                    provider: provider, key: key,
                    system: "Ты Нора, помощница в режиме Чат. Отвечай текстом на языке пользователя. Если нужен код, приведи полный код с отступами. Не утверждай, что запускала команды или выполняла действия.",
                    content: input, effort: effort
                ) { partial in
                    guard let self, let index = currentIndex() else { return }
                    self.voiceHistory[index].reply = partial
                    self.voiceStatus = "Пишу ответ…"
                    self.notifyObservers()
                }
                guard let self, let index = currentIndex() else { return }
                self.voiceHistory[index].reply = answer.text
            } catch {
                guard let self, let index = currentIndex() else { return }
                if error is CancellationError {
                    if self.voiceHistory[index].reply.isEmpty { self.voiceHistory[index].reply = "Генерация остановлена." }
                } else {
                    self.voiceHistory[index].chatError = error.localizedDescription
                    switch error as? AITextStream.Failure {
                    case .address, .key, .forbidden, .model:
                        self.voiceHistory[index].canRetryChat = false
                    default:
                        self.voiceHistory[index].canRetryChat = true
                    }
                }
            }

            guard let self, let index = currentIndex() else { return }
            self.voiceHistory[index].pending = false
            self.textChatTask = nil
            self.agentRunning = false
            self.voiceStatus = "Готова слушать"
            self.notifyObservers()
        }
        notifyObservers()
    }

    /// Отдаёт просьбу помощнику. Ответ появится в разговоре и прозвучит, когда будет готов.
    func startAgent(_ request: String, attachments: [ChatAttachment] = [], forceTools: Bool = false,
                    provider: AIProvider = AIProviders.current, commandInput: VoiceCommands.CommandInput = .text,
                    fromChat: Bool = false) {
        if !Monitor.isDemo && attachments.isEmpty { NoraCharacter.shared.learn(request) }
        guard !agentRunning else {
            voiceHistory.append(VoiceExchange(said: request, reply: "Подождите, я ещё выполняю прошлую просьбу.",
                                              date: Date()))
            speak("Подождите, я ещё выполняю прошлую просьбу.")
            return
        }
        // В плохом настроении Нора может отказаться от необязательной просьбы.
        if let refusal = moodRefusal(for: request) {
            nextMood = .sad
            NotificationCenter.default.post(name: .noraMood, object: Mood.sad.rawValue)
            voiceHistory.append(VoiceExchange(said: request, reply: refusal, date: Date()))
            spokenAnswer = refusal
            logCommand("Нора не в настроении: " + request)
            toast(refusal)
            speak(refusal)
            notifyObservers()
            return
        }
        guard AIProviders.isReady(provider) else { return }
        let key = AIProviders.key(of: provider) ?? ""
        let answeredRemark = freshRemark
        let context = ConversationContext.build(
            voiceHistory.filter { !$0.pending && $0.branch?.needsAnswer != true }.map { (said: $0.said, reply: $0.reply) },
            remark: answeredRemark)
        if answeredRemark != nil { remark = nil }
        let generation = voiceHistoryGeneration
        activeAgentRemote = RemoteContext.fromTelegram
        var exchange = VoiceExchange(said: request, reply: "Думаю…", date: Date(), pending: true)
        exchange.attachments = attachments.map(\.url)
        voiceHistory.append(exchange)
        agentRunning = true
        voiceStatus = "выполняю просьбу"
        logCommand("Помощник: " + request)

        // Просто поговорить или спросить — один короткий запрос без инструментов: в разы быстрее.
        // «Да» на «Включить музыку?» — нужно действие, значит долгий путь с инструментами.
        // С вложениями — всегда помощник: он видит картинки и может работать с файлами.
        if !forceTools, attachments.isEmpty, !needsTools(request), !(answeredRemark.map(needsTools) ?? false) {
            let prompt = chatPrompt(request, context: context)
            AIProviders.complete(prompt, provider: provider) { [weak self] result in
                guard let self, self.voiceHistoryGeneration == generation,
                      self.voiceHistory.contains(where: { $0.id == exchange.id }) else { return }
                self.agentRunning = false
                self.activeAgentRemote = false
                let reply: String
                switch result {
                case .success(let raw):
                    let (mood, text) = Mood.split(raw)
                    self.nextMood = mood
                    if let mood { NotificationCenter.default.post(name: .noraMood, object: mood.rawValue) }
                    reply = text.isEmpty ? "Хм, задумалась… спроси ещё раз?" : text
                case .failure(let error):
                    reply = "Не получилось ответить: \(error.localizedDescription)"
                }
                if let index = self.voiceHistory.firstIndex(where: { $0.id == exchange.id }) {
                    self.voiceHistory[index].reply = reply
                    self.voiceHistory[index].pending = false
                }
                self.spokenAnswer = reply
                self.voiceStatus = "ответила"
                self.toast(reply)
                self.speak(reply)
                self.notifyObservers()
            }
            return
        }

        let remoteRequest = RemoteContext.fromTelegram
        let worker = NoraAgent(apiKey: key, confirmMode: fromChat ? .always : agentConfirmMode,
                               provider: provider, remote: remoteRequest)
        worker.onStep = { [weak self] step in
            DispatchQueue.main.async {
                guard let self, self.voiceHistoryGeneration == generation,
                      let index = self.voiceHistory.firstIndex(where: { $0.id == exchange.id }) else { return }
                self.voiceHistory[index].steps.append(step)
                self.voiceStatus = step
                self.notifyObservers()
            }
        }
        worker.localCommand = { [weak self] phrase in
            guard let self, self.voiceHistoryGeneration == generation else { return "Разговор изменился." }
            if let command = ReminderSchedule.command(phrase) {
                switch command {
                case .draft: break
                case .save, .cancel: return "Подтвердить или отменить напоминание может только пользователь."
                }
            }
            if remoteRequest, let scenario = ScenarioStore.match(phrase) {
                return TelegramControl.response(command: "/scenario \(scenario.id)") ?? "Сценарий недоступен."
            }
            let previousRemote = RemoteContext.fromTelegram
            RemoteContext.fromTelegram = remoteRequest
            defer { RemoteContext.fromTelegram = previousRemote }
            return self.answer(for: phrase, commandInput: remoteRequest ? nil : commandInput)
        }
        worker.memory = memorySummary() + "\nХарактер и манера общения: " + NoraCharacter.shared.instruction
            + "\n" + NoraReplyTone.current.instruction
        worker.mood = moodForPrompt
        worker.rememberFact = { [weak self] fact in
            guard let self, self.voiceHistoryGeneration == generation else { return "Разговор изменился." }
            return self.remember(fact, source: "помощник")
        }
        agent = worker
        worker.attachments = attachments
        worker.run(request: request, context: context) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.voiceHistoryGeneration == generation,
                      self.voiceHistory.contains(where: { $0.id == exchange.id }) else { return }
                self.agentRunning = false
                self.activeAgentRemote = false
                self.agent = nil
                var reply: String
                switch result {
                case .success(let raw):
                    // «[радость] Ура!» → настроение для голоса и анимации, текст без тега.
                    let (mood, text) = Mood.split(raw)
                    self.nextMood = mood
                    if let mood { NotificationCenter.default.post(name: .noraMood, object: mood.rawValue) }
                    reply = text
                    // Получилось без поиска и снимков — запоминаем как навык, в следующий раз без ИИ.
                    if !fromChat && !worker.lookedUp {
                        SkillBook.shared.learn(phrase: request, steps: worker.recipe, reply: text, monitor: self)
                    }
                case .failure(let error): reply = error.localizedDescription
                }
                if let index = self.voiceHistory.firstIndex(where: { $0.id == exchange.id }) {
                    self.voiceHistory[index].reply = reply
                    self.voiceHistory[index].pending = false
                }
                self.spokenAnswer = reply
                self.voiceStatus = "ответила"
                self.logCommand("Помощник ответил: " + String(reply.prefix(60)))
                if !fromChat {
                    self.toast(reply)
                    self.speak(reply)
                }
                self.notifyObservers()
            }
        }
    }

    func cancelTelegramAgent() {
        guard activeAgentRemote, agentRunning else { return }
        voiceHistoryGeneration = UUID()
        textChatTask?.cancel()
        textChatTask = nil
        agent?.cancel()
        agent = nil
        agentRunning = false
        activeAgentRemote = false
        for index in voiceHistory.indices where voiceHistory[index].pending {
            voiceHistory[index].pending = false
            voiceHistory[index].reply = "Запрос отменён: подключение Telegram изменилось."
        }
        voiceStatus = "запрос Telegram отменён"
        notifyObservers()
    }

    func cancelAgent() {
        textChatTask?.cancel()
        agent?.cancel()
    }

    private(set) var heardText = "" {
        didSet {
            if heardText != oldValue {
                lastSpeechActivity = ProcessInfo.processInfo.systemUptime
            }
        }
    }
    /// Куски, которые старый движок уже закрыл. Новый кусок дописывается к ним,
    /// а не заменяет всю фразу — иначе после короткой паузы Нора слышала только хвост.
    private var committedHeard = ""
    private var autoStopTimer: Timer?

    /// Заканчивать слушание самой, когда человек замолчал. Кнопка «стоп» работает всегда.
    var voiceAutoStop: Bool {
        get { defaults.object(forKey: "nora_voice_autostop") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_voice_autostop") }
    }

    /// Тишина после последнего слова, после которой фраза считается законченной.
    static let autoStopPause: TimeInterval = SpeechInput.minimumPause
    /// Последний голосовой кадр или изменение распознанного текста.
    private var lastSpeechActivity = ProcessInfo.processInfo.systemUptime

    /// Следит за паузой в речи, пока Нора слушает.
    private func startAutoStop() {
        // Пока человек говорит, модель голоса успеет загрузиться к ответу.
        if !isComposerDictating, voiceRoute == .silero { SileroSpeaker.shared.warmUp() }
        lastSpeechActivity = ProcessInfo.processInfo.systemUptime
        autoStopTimer?.invalidate()
        autoStopTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self, self.isListening else {
                timer.invalidate()
                return
            }
            let micQuiet = ProcessInfo.processInfo.systemUptime - self.lastSpeechActivity >= Monitor.autoStopPause
            guard self.voiceAutoStop || self.wakeMode,
                  !self.heardText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  micQuiet else { return }
            timer.invalidate()
            self.autoStopTimer = nil
            self.finishListening()
            for observer in self.observers { observer(self) }
        }
    }
    private(set) var spokenAnswer = ""
    private(set) var voiceStatus = "готова слушать"

    /// Говорить ответы вслух. Громкость берётся из «громкости ответа».
    var voiceAnswers: Bool {
        get { defaults.object(forKey: "nora_voice_answers") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_voice_answers") }
    }

    /// Свой выбранный голос для ответов. Пусто — берём лучший из установленных.
    var answerVoiceID: String {
        get { defaults.string(forKey: "nora_voice_id") ?? "" }
        set { defaults.set(newValue, forKey: "nora_voice_id") }
    }

    /// Все русские голоса, что есть в системе, лучшие по качеству — первыми.
    /// Список голосов системы — дорогой запрос (80–90 мс): его спрашивали каждую секунду ради подписи
    /// на плитке и перед каждой фразой. Храним 10 минут; система сменила голоса — спрашиваем заново.
    private static var voicesCache: (at: Date, list: [AVSpeechSynthesisVoice])?

    static func forgetVoices() { voicesCache = nil }

    static var russianVoices: [AVSpeechSynthesisVoice] {
        if let cache = voicesCache, Date().timeIntervalSince(cache.at) < 600 { return cache.list }
        let list = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("ru") }
            .sorted { left, right in
                let leftRank = qualityRank(left)
                let rightRank = qualityRank(right)
                if leftRank != rightRank { return leftRank > rightRank }
                return left.name < right.name
            }
        voicesCache = (Date(), list)
        return list
    }

    /// Русские голоса без повторов по имени: у одного имени бывает несколько записей
    /// (обычная, улучшенная, премиальная) — человеку показываем имя один раз.
    static var russianVoiceChoices: [AVSpeechSynthesisVoice] {
        var seen = Set<String>()
        return russianVoices.filter { seen.insert($0.name.lowercased()).inserted }
    }

    /// Премиальная запись лучше улучшенной, улучшенная — лучше обычной.
    /// Одного значения качества мало: на разных системах оно одно и то же,
    /// а различие видно по имени записи.
    private static func qualityRank(_ voice: AVSpeechSynthesisVoice) -> Int {
        var rank = voice.quality.rawValue
        let identifier = voice.identifier.lowercased()
        if identifier.contains("premium") { rank += 10 }
        if identifier.contains("enhanced") { rank += 5 }
        return rank
    }

    /// Голос, которым Нора отвечает.
    ///
    /// Важное про качество: у одного и того же имени бывает несколько записей —
    /// обычная, улучшенная и премиальная. Премиальная звучит заметно живее,
    /// поэтому при явном указании голоса берём именно её.
    var answerVoice: AVSpeechSynthesisVoice? {
        let chosen = answerVoiceID
        if !chosen.isEmpty {
            // Своё имя голоса ищем и среди точных записей, и среди записей с суффиксом качества.
            if let exact = AVSpeechSynthesisVoice(identifier: chosen) { return exact }
            let sameName = Monitor.russianVoices.first { voice in
                voice.name.caseInsensitiveCompare(chosen) == .orderedSame
                    || voice.identifier.contains(chosen)
            }
            if let sameName { return sameName }
        }
        if let best = Monitor.russianVoices.first { return best }
        return AVSpeechSynthesisVoice(language: "ru-RU")
    }

    // MARK: - Облачный голос (Yandex SpeechKit)

    /// Ключи лежат в ~/.nora/speechkit.json — вне проекта, рядом с ключом подписи.
    /// Так секрет не попадает ни в настройки приложения, ни в исходники, ни в переписку.
    static var speechkitPath: String {
        FileManager.default.homeDirectoryForCurrentUser.path + "/.nora/speechkit.json"
    }

    /// Ключи читаются один раз и держатся в памяти; после сохранения читаем заново.
    private var speechkitCache: [String: String]?

    private func speechkitValues() -> [String: String] {
        if let speechkitCache { return speechkitCache }
        var values: [String: String] = [:]
        if let data = FileManager.default.contents(atPath: Monitor.speechkitPath),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            values = json
        }
        speechkitCache = values
        return values
    }

    var speechkitKey: String { speechkitValues()["api_key"] ?? "" }
    var speechkitFolder: String { speechkitValues()["folder_id"] ?? "" }

    /// Отвечать облачным голосом.
    var cloudVoice: Bool {
        get { defaults.object(forKey: "nora_cloud_voice") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_cloud_voice") }
    }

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

    /// Имя голоса SpeechKit.
    var cloudVoiceName: String {
        get { defaults.string(forKey: "nora_cloud_voice_name") ?? "dasha" }
        set { defaults.set(newValue, forKey: "nora_cloud_voice_name") }
    }

    /// Темп речи: 1.0 — как обычно. Чуть быстрее звучит моложе, чуть медленнее — спокойнее.
    var cloudVoiceSpeed: Double {
        get { defaults.object(forKey: "nora_cloud_voice_speed") as? Double ?? 1.0 }
        set { defaults.set(newValue, forKey: "nora_cloud_voice_speed") }
    }

    /// Готов ли облачный голос: нужны и ключ, и каталог.
    var cloudVoiceReady: Bool { !speechkitKey.isEmpty && !speechkitFolder.isEmpty }

    /// Сохраняет ключи SpeechKit в файл с правами только для владельца.
    func saveSpeechkitCredentials(apiKey: String, folder: String) -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderID = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = Monitor.speechkitPath
        try? FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent,
            withIntermediateDirectories: true)
        let json: [String: String] = ["api_key": key, "folder_id": folderID]
        guard let data = try? JSONSerialization.data(withJSONObject: json,
                                                     options: [.prettyPrinted, .sortedKeys]) else {
            return "Не удалось сохранить ключи"
        }
        do {
            try data.write(to: URL(fileURLWithPath: path), options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                   ofItemAtPath: path)
        } catch {
            return "Не удалось сохранить: \(error.localizedDescription)"
        }
        speechkitCache = json
        return cloudVoiceReady ? "Ключи SpeechKit сохранены" : "Сохранено, но ключ или каталог пуст"
    }

    /// Просит SpeechKit озвучить текст. Возвращает звук и пояснение, если не вышло.
    /// Вызывать не из главного потока: ждём ответ сети.
    func synthesizeCloud(_ text: String, voice: String? = nil) -> (audio: Data, note: String) {
        guard cloudVoiceReady else { return (Data(), "не задан ключ или каталог") }
        guard let url = URL(string: "https://tts.api.cloud.yandex.net/tts/v3/utteranceSynthesis") else {
            return (Data(), "неверный адрес сервиса")
        }
        let body: [String: Any] = [
            "text": text,
            "outputAudioSpec": ["containerAudio": ["containerAudioType": "WAV"]],
            "hints": [["voice": voice ?? cloudVoiceName], ["speed": cloudVoiceSpeed]],
            "loudnessNormalizationType": "LUFS",
        ]
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else {
            return (Data(), "не удалось собрать запрос")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Api-Key \(speechkitKey)", forHTTPHeaderField: "Authorization")
        request.setValue(speechkitFolder, forHTTPHeaderField: "x-folder-id")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = payload
        request.timeoutInterval = 20

        var audio = Data()
        var note = ""
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            defer { done.signal() }
            if let error {
                note = "нет связи с Yandex Cloud: \(error.localizedDescription)"
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let data else {
                note = "пустой ответ (код \(status))"
                return
            }
            guard status == 200 else {
                var message = "сервис ответил кодом \(status)"
                if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                    message += ": " + text.prefix(160)
                }
                note = message
                return
            }
            audio = Monitor.audioChunks(from: data)
            if audio.isEmpty { note = "в ответе не нашлось звука" }
        }.resume()
        _ = done.wait(timeout: .now() + 25)
        return (audio, note)
    }

    /// Достаёт звук из ответа SpeechKit: ответ приходит несколькими сообщениями,
    /// в каждом — кусок аудио в base64. Склеиваем их по порядку.
    static func audioChunks(from response: Data) -> Data {
        guard let text = String(data: response, encoding: .utf8) else { return Data() }
        let pattern = "\"audioChunk\"\\s*:\\s*\\{[^{}]*\"data\"\\s*:\\s*\"([A-Za-z0-9+/=]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return Data() }
        var audio = Data()
        let range = NSRange(location: 0, length: (text as NSString).length)
        regex.enumerateMatches(in: text, options: [], range: range) { match, _, _ in
            guard let match, match.numberOfRanges > 1 else { return }
            let base64 = (text as NSString).substring(with: match.range(at: 1))
            guard let chunk = Data(base64Encoded: base64) else { return }
            audio.append(chunk)
        }
        return audio
    }

    /// Облачный голос: запрос в SpeechKit в фоне, потом воспроизведение.
    private func speakCloud(_ text: String, voice: String? = nil) {
        voiceGeneration += 1
        let token = voiceGeneration
        let volume = Float(min(max(responseVolume, 0), 1))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let (audio, note) = self.synthesizeCloud(SpeechRendering.withStress(text), voice: voice)
            guard audio.count > 1000 else {
                DispatchQueue.main.async {
                    guard token == self.voiceGeneration else { return }
                    self.fallBackFromCloud(text, note: note)
                }
                return
            }
            DispatchQueue.main.async {
                // Пока ответ шёл, мог прозвучать другой — тогда этот уже не нужен.
                guard token == self.voiceGeneration else { return }
                guard let player = try? AVAudioPlayer(data: audio) else {
                    self.fallBackFromCloud(text, note: "запись не читается")
                    return
                }
                player.volume = volume
                player.isMeteringEnabled = true
                self.neuralPlayer = player
                player.play()
                self.speechStarted()
            }
        }
    }

    /// Облако не справилось — отвечаем локальным голосом, а если и его нет, системным.
    private func fallBackFromCloud(_ text: String, note: String) {
        logCommand("Облачный голос: \(note). Отвечаю локальным")
        if neuralVoice, Monitor.neuralVoiceAvailable {
            speakNeural(text)
        } else {
            speakSystem(text)
        }
    }

    /// Прослушать выбранный голос. Это явное действие человека — играем всегда,
    /// даже если «Тихий режим» включён: иначе голос не выбрать.
    /// Возвращает, что сказать человеку (успех или причину отказа).
    @discardableResult
    func auditionCloudVoice() -> String {
        guard cloudVoiceReady else {
            return "Сначала впишите ключ SpeechKit в поля ниже"
        }
        say(SpeechRendering.sample, choice: "cloud")
        return "Играю образец облачным голосом"
    }

    /// Прослушать локальный нейроголос — на случай, если облака нет.
    @discardableResult
    func auditionNeuralVoice() -> String {
        guard Monitor.neuralVoiceAvailable else {
            return "Локальный движок не установлен"
        }
        say(SpeechRendering.sample, choice: "piper")
        return "Играю образец локальным голосом"
    }

    // MARK: - Нейроголос

    /// Где лежит нейродвижок и модель голоса. Всё вне проекта, рядом с ключом подписи:
    /// модель занимает 63 МБ, в папку с исходниками её класть незачем.
    static var neuralPaths: (piper: String, model: String) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return (home + "/.nora/tts-venv/bin/piper",
                home + "/.nora/voices/ru_RU-irina-medium.onnx")
    }

    /// Установлен ли нейродвижок с моделью.
    static var neuralVoiceAvailable: Bool {
        let paths = neuralPaths
        return FileManager.default.isExecutableFile(atPath: paths.piper)
            && FileManager.default.fileExists(atPath: paths.model)
    }

    /// Отвечать нейроголосом. Если движка нет — отвечаем системным, честно сказав об этом.
    var neuralVoice: Bool {
        get { defaults.object(forKey: "nora_neural_voice") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_neural_voice") }
    }

    /// Синтезирует речь в файл. Возвращает размер файла: 0 значит «не получилось».
    /// Работает медленно (доли секунды — секунды), поэтому вызывать не из главного потока.
    @discardableResult
    func synthesizeNeural(_ text: String, to path: String) -> Int {
        let paths = Monitor.neuralPaths
        let process = Process()
        process.executableURL = URL(fileURLWithPath: paths.piper)
        // length-scale больше единицы — речь чуть медленнее, звучит спокойнее.
        let scale = ["slow": "1.15", "fast": "0.9"][speechRate] ?? "1.02"
        process.arguments = ["-m", paths.model, "-f", path, "--length-scale", scale]
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return 0
        }
        input.fileHandleForWriting.write(Data(text.utf8))
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return 0 }
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return (attributes?[.size] as? Int) ?? 0
    }

    /// Каким голосом отвечать: облачным, локальным или системным.
    enum VoiceRoute { case silero, cloud, neural, system }

    // MARK: - Выбор голоса

    /// Голос в списке: «silero:xenia», «cloud:alena», «piper:irina», «system:<id>».
    struct VoiceOption {
        let id: String
        let title: String
        let engine: String
        let note: String
        let available: Bool
        let missing: String
    }

    static let sileroVoices: [(id: String, title: String, note: String)] = [
        ("xenia", "Ксения", "мягкий и тёплый, похож на живого человека"),
        ("kseniya", "Ксюша", "звонкий и молодой"),
        ("baya", "Бая", "спокойный, чуть ниже"),
    ]

    static let speechRates: [(title: String, value: String)] = [
        ("Спокойно", "slow"), ("Обычно", "medium"), ("Быстрее", "fast"),
    ]

    /// Темп речи для всех голосов: slow, medium или fast.
    var speechRate: String {
        get { defaults.string(forKey: "nora_speech_rate") ?? "medium" }
        set { defaults.set(newValue, forKey: "nora_speech_rate") }
    }

    /// Выбранный голос. По умолчанию — Ксения: самый живой из тех, что работают без интернета.
    var voiceChoice: String {
        get { defaults.string(forKey: "nora_voice_choice") ?? "silero:xenia" }
        set {
            defaults.removeObject(forKey: "nora_soft_voice_id")
            defaults.set(newValue, forKey: "nora_voice_choice")
            let value = Monitor.voiceValue(newValue)
            switch Monitor.voiceEngine(newValue) {
            case "silero", "person":
                neuralVoice = true
                SileroSpeaker.shared.warmUp()
            case "piper": neuralVoice = true
            case "cloud":
                cloudVoice = true
                cloudVoiceName = value
            default:
                answerVoiceID = value
            }
        }
    }

    @discardableResult
    func applySoftFemaleVoice() -> String? {
        guard #available(macOS 13.0, *),
              let voice = Monitor.russianVoices.first(where: { $0.gender == .female }) else { return nil }
        voiceChoice = "system:" + voice.identifier
        speechRate = "medium"
        defaults.set(voice.identifier, forKey: "nora_soft_voice_id")
        return voice.name
    }

    static func voiceEngine(_ choice: String) -> String {
        String(choice.split(separator: ":", maxSplits: 1).first ?? "")
    }

    static func voiceValue(_ choice: String) -> String {
        let parts = choice.split(separator: ":", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]) : ""
    }

    /// Все голоса для окна выбора — с пометкой, установлен ли движок.
    var voiceOptions: [VoiceOption] {
        let silero = SileroSpeaker.available
        var options = Monitor.sileroVoices.map {
            VoiceOption(id: "silero:\($0.id)", title: $0.title, engine: "Silero, живые голоса без интернета",
                        note: $0.note, available: silero, missing: "движок Silero не установлен")
        }
        // Голос человека из видео в папке «Нора — видео».
        let collected = PersonVoice.collected
        options.append(VoiceOption(
            id: PersonVoice.choice, title: "Голос из видео", engine: "Голос человека из ваших видео",
            note: "\(Int(collected.rounded())) с речи. Чем больше видео, тем похожее",
            available: PersonVoice.ready,
            missing: !PersonVoice.engineAvailable ? "движок переноса голоса не установлен"
                : (!silero ? "движок Silero не установлен"
                   : "мало речи: \(Int(collected)) из \(Int(PersonVoice.minimumSeconds)) с, нужно ещё видео")))
        options += Monitor.cloudVoices.map {
            VoiceOption(id: "cloud:\($0.name)", title: $0.title, engine: "Яндекс, облачные голоса",
                        note: "самый естественный, нужен интернет", available: cloudVoiceReady,
                        missing: "нужен ключ Яндекса")
        }
        options.append(VoiceOption(id: "piper:irina", title: "Ирина", engine: "Piper, лёгкий голос без интернета",
                                   note: "быстрый, но звучит синтетичнее",
                                   available: Monitor.neuralVoiceAvailable, missing: "движок Piper не установлен"))
        for voice in Monitor.russianVoiceChoices {
            let quality = voice.identifier.lowercased().contains("premium") ? "премиум"
                : (voice.identifier.lowercased().contains("enhanced") ? "улучшенный" : "обычный, звучит как робот")
            options.append(VoiceOption(id: "system:\(voice.identifier)", title: voice.name,
                                       engine: "Голоса macOS", note: quality, available: true, missing: ""))
        }
        return options
    }

    /// Каким путём звучит голос. Если выбранного движка нет — берём лучший из доступных:
    /// Silero → облако → Piper → системный.
    func route(for choice: String) -> VoiceRoute {
        switch Monitor.voiceEngine(choice) {
        // Выбранный голос — один на всё: ответы ассистента, болтовня Норы, напоминания.
        // Старые флажки движков его больше не перебивают.
        case "silero" where SileroSpeaker.available: return .silero
        case "person" where PersonVoice.ready: return .silero
        case "cloud" where cloudVoiceReady: return .cloud
        case "piper" where Monitor.neuralVoiceAvailable: return .neural
        case "system": return .system
        default: break
        }
        if SileroSpeaker.available { return .silero }
        if cloudVoiceReady { return .cloud }
        if Monitor.neuralVoiceAvailable { return .neural }
        return .system
    }

    var voiceRoute: VoiceRoute { route(for: voiceChoice) }

    /// Отвечает голосом. Если путь не сработал, Нора переходит к следующему.
    /// Отвечать без голоса — пока открыто окно «Жесты» и голос там выключен.
    var quietReplies = false

    func speak(_ text: String) { speak(text, onStart: nil) }

    /// Сказать и сообщить, когда звук действительно пошёл: облачко аватара появляется вместе с голосом,
    /// а не на несколько секунд раньше (нейроголосу нужно время на синтез). Без голоса — onStart сразу.
    func speak(_ text: String, onStart: (() -> Void)?) {
        guard voiceAnswers, !silentMode, !quietReplies else { onStart?(); return }
        say(text, choice: voiceChoice, onStart: onStart)
    }

    private var speechStartHandler: (() -> Void)?

    /// Звук начался — облачко можно показывать.
    private func speechStarted() {
        voiceSynthesisPending = false
        let handler = speechStartHandler
        speechStartHandler = nil
        handler?()
    }

    /// Прослушать голос из окна выбора: звучит всегда, даже в тихом режиме, —
    /// это явное действие человека.
    /// Сказать фразу вслух по просьбе человека (кнопка «Сказать фразу») — тем же голосом, что всегда.
    func previewLine(_ text: String) {
        say(text, choice: voiceChoice)
    }

    func previewVoice(_ choice: String) {
        say(SpeechRendering.sample, choice: choice)
    }

    private func say(_ text: String, choice: String, onStart: (() -> Void)? = nil) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { onStart?(); return }
        stopSpeaking()
        speechStartHandler = onStart
        // Пока Нора говорит, фоновое слушание выключено: иначе она услышит саму себя.
        if wakeMode, isListening {
            stopCapture()
            wakeMode = false
        }
        lastSpeakRequest = Date()
        sawSpeechSinceRequest = false
        voiceSynthesisPending = true
        let engine = Monitor.voiceEngine(choice)
        let value = Monitor.voiceValue(choice)
        switch route(for: choice) {
        case .silero:
            // Голос из видео: Silero произносит, а голос переносится на человека из видео.
            let person = engine == "person" && PersonVoice.consent
            speakSilero(clean, speaker: engine == "silero" ? value : "xenia",
                        voice: person ? PersonProfile.voiceFolder.path : nil)
        case .cloud: speakCloud(clean, voice: engine == "cloud" ? value : nil)
        case .neural: speakNeural(clean)
        case .system: speakSystem(clean, voiceID: engine == "system" ? value : nil)
        }
    }

    /// Silero: синтез в файл на постоянно запущенном движке, потом воспроизведение.
    private func speakSilero(_ text: String, speaker: String, voice: String? = nil, retried: Bool = false) {
        if !retried { voiceGeneration += 1 }
        let token = voiceGeneration
        let mood = nextMood
        if !retried { nextMood = nil }
        let path = NSTemporaryDirectory() + "nora-voice-silero-\(UUID().uuidString).wav"
        // Настроение меняет высоту и темп: радость — выше и бодрее, грусть — ниже и медленнее.
        SileroSpeaker.shared.synthesize(SpeechRendering.withStress(text), speaker: speaker, rate: mood?.prosody.rate ?? speechRate, to: path,
                                        voice: voice, pitch: mood?.prosody.pitch) { [weak self] ok in
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(atPath: path) }
                // Пока синтез шёл, мог прозвучать другой ответ — тогда этот уже не нужен.
                guard let self, token == self.voiceGeneration else { return }
                guard ok, let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                      let player = try? AVAudioPlayer(data: data) else {
                    // Ещё раз тем же голосом (движок перезапустится), и только потом — системным.
                    if !retried {
                        self.speakSilero(text, speaker: speaker, voice: voice, retried: true)
                        return
                    }
                    self.logCommand("Голос Silero не справился, отвечаю системным")
                    self.speakSystem(text, voiceID: nil)
                    return
                }
                player.volume = Float(min(max(self.responseVolume, 0), 1))
                player.isMeteringEnabled = true
                self.neuralPlayer = player
                player.play()
                self.speechStarted()
            }
        }
    }

    /// Нейроголос: сначала синтез в файл (в фоне), потом воспроизведение.
    private func speakNeural(_ text: String) {
        voiceGeneration += 1
        let token = voiceGeneration
        let path = NSTemporaryDirectory() + "nora-voice-\(UUID().uuidString).wav"
        let volume = Float(min(max(responseVolume, 0), 1))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            defer { try? FileManager.default.removeItem(atPath: path) }
            let size = self.synthesizeNeural(text, to: path)
            guard size > 1000, let audio = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                DispatchQueue.main.async {
                    guard token == self.voiceGeneration else { return }
                    self.logCommand("Нейроголос не справился, отвечаю системным голосом")
                    self.speakSystem(text)
                }
                return
            }
            DispatchQueue.main.async {
                // Пока синтез шёл, мог прозвучать другой ответ — тогда этот уже не нужен.
                guard token == self.voiceGeneration else { return }
                guard let player = try? AVAudioPlayer(data: audio) else {
                    self.speakSystem(text)
                    return
                }
                player.volume = volume
                player.isMeteringEnabled = true
                self.neuralPlayer = player
                player.play()
                self.speechStarted()
            }
        }
    }

    /// Системный голос — запасной путь.
    private func speakSystem(_ text: String, voiceID: String? = nil) {
        // Системный голос начинает почти сразу.
        let token = voiceGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.voiceGeneration == token else { return }
            self.speechStarted()
        }
        let voice = voiceID.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? answerVoice
        for sentence in Monitor.sentences(of: text) {
            let utterance = AVSpeechUtterance(string: sentence)
            utterance.voice = voice
            utterance.volume = Float(min(max(responseVolume, 0), 1))
            // Спокойнее и чуть ниже обычного: так речь меньше похожа на синтезатор.
            let soft = voice.map { self.defaults.string(forKey: "nora_soft_voice_id") == $0.identifier } ?? false
            utterance.rate = ["slow": 0.40, "fast": 0.50][speechRate] ?? (soft ? 0.43 : 0.45)
            let prosody = SpeechRendering.systemProsody(for: sentence)
            utterance.pitchMultiplier = (soft ? 1.02 : 0.98) + prosody.pitch
            utterance.preUtteranceDelay = 0.03
            utterance.postUtteranceDelay = prosody.pause
            speaker.speak(utterance)
        }
    }

    /// Режет текст на предложения по знакам конца фразы.
    static func sentences(of text: String) -> [String] {
        SpeechRendering.phrases(text)
    }

    func stopSpeaking() {
        voiceGeneration += 1
        voiceSynthesisPending = false
        speechStartHandler = nil
        speaker.stopSpeaking(at: .immediate)
        neuralPlayer?.stop()
        neuralPlayer = nil
    }

    var canInterruptSpeech: Bool { voiceSynthesisPending || isSpeaking }

    @discardableResult
    func interruptSpeech() -> Bool {
        guard canInterruptSpeech else { return false }
        stopSpeaking()
        return true
    }

    /// Говорит ли Нора прямо сейчас — для проверок.
    var isSpeaking: Bool { speaker.isSpeaking || neuralPlayer?.isPlaying == true }

    /// Громкость речи прямо сейчас, 0…1 — по ней аватар двигает губами.
    /// У записанного голоса берём настоящий уровень звука, у системного — ритм слогов.
    var speechLevel: CGFloat {
        if let player = neuralPlayer, player.isPlaying {
            player.updateMeters()
            let power = CGFloat(player.averagePower(forChannel: 0))
            return max(0, min(1, (power + 42) / 34))
        }
        if speaker.isSpeaking {
            let t = Date().timeIntervalSinceReferenceDate
            return CGFloat(0.35 + 0.3 * sin(t * 13) + 0.2 * sin(t * 7.3)).clamped(to: 0...1)
        }
        return 0
    }

    /// Здесь Нора «обдумывает» сказанное и решает, что ответить.
    func answer(for raw: String, commandInput: VoiceCommands.CommandInput? = nil) -> String {
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "Я не расслышала." }

        if let daily = personalAction(raw) { return daily }
        if let name = ActionJournal.repeatName(raw) { return repeatCommand(named: name) }

        if let command = ReminderSchedule.command(raw) {
            return handleReminder(command, channel: RemoteContext.fromTelegram ? .telegram : .desktop)
        }
        if let template = DailyNoteCommand.parse(raw) { return dailyNoteReply(template: template) }
        if let request = localRequest(raw, followUp: false) { return performLocalRequest(request) }
        if let section = requestedSection(raw) { return openSection(section) }

        // «Не беспокой» / «можешь говорить» — тишина и Нора на Доке.
        if let reply = quietCommand(raw) { return reply }

        // Telegram: «напиши @user привет» — открыть чат с человеком; «отправь в телеграм …» — себе через бота.
        if let telegram = TelegramBridge.command(raw) {
            if let username = telegram.username {
                TelegramBridge.openChat(username: username, text: telegram.text)
                return telegram.text.isEmpty ? "Открываю чат с @\(username) в Telegram."
                    : "Открыла чат с @\(username) и вписала текст. Проверьте и отправьте."
            }
            guard TelegramBridge.chatID != nil else {
                return "Подключите своего бота: «Настройки Норы» → «Telegram»."
            }
            TelegramBridge.shared.send(telegram.text)
            return "Отправила в Telegram."
        }

        // «Не записывай» — разговор без памяти и журнала.
        if let reply = Incognito.command(text) { return reply }
        // «Фокус на 25 минут» — Нора молчит и прячется, потом зовёт отдохнуть.
        if let reply = FocusMode.command(text) { return reply }
        if text.contains("сводк") && (text.contains("утрен") || text.contains("дай") || text.contains("расскажи") || text == "сводка") {
            return DailyBrief.make()
        }

        // «Включи волну» — бесконечная подборка по тому, что играет.
        if text.contains("волн") && (text.contains("включи") || text.contains("запусти") || text == "волна" || text == "моя волна") {
            return text.contains("мо") ? startMyWave() : startWave()
        }
        if text.contains("итоги года") {
            DispatchQueue.main.async { YearWrap.show() }
            return "Открываю итоги года."
        }

        // «История дня» / «итоги дня» — что слушали и что сделали.
        if text.contains("история дня") || text.contains("итоги дня") || text.contains("истории дня") {
            let yesterday = text.contains("вчера")
            let day = yesterday ? Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date() : Date()
            DispatchQueue.main.async { DayStory.show(day: day) }
            let story = DayStory.story(for: day)
            return story.isEmpty ? "За этот день я ничего не записала." : (story.sections.compactMap { $0.lines.first }.joined(separator: ". ") + ".")
        }

        // «Сколько места занимают Загрузки?» — считает сама, без ИИ.
        if let folder = folderSizeQuery(raw) {
            return deferredAnswer(said: raw, placeholder: "Считаю, сколько занимают \(folder.title)…") {
                Monitor.folderReport(folder.url, title: folder.title)
            }
        }

        // Сценарий по названию: «рабочее место», «запусти стрим».
        if let reply = ScenarioStore.answer(raw) { return reply }

        // Навык, которому Нора научилась у ИИ, — выполняет сама, мгновенно.
        if let skill = SkillBook.shared.match(raw) { return SkillBook.shared.perform(skill, monitor: self) }

        // Память: «запомни, что…», «что ты обо мне знаешь», «меня зовут…».
        if let reply = answerFromMemory(raw) { return reply }

        if let reply = LaunchShortcutActions.answer(raw) { return reply }

        // Команды для компьютера: браузер, сайты, поиск, Finder, приложения, звук.
        // Фразы вида «напомни…» и «запиши…» сюда не попадают — у них свой глагол.
        if let intent = VoiceCommands.parse(raw) {
            return perform(intent, commandInput: commandInput)
        }

        func after(_ prefixes: [String]) -> String? {
            for prefix in prefixes where text.hasPrefix(prefix) {
                let rest = String(raw.dropFirst(prefix.count))
                let value = rest.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
            return nil
        }

        if text.contains("привет") || text.contains("здравствуй") {
            return "Здравствуйте! Я слушаю."
        }
        if text.contains("который час") || text.contains("сколько времени") || text == "время" {
            return clockReply()
        }
        if let body = after(["добавь заметку ", "запиши заметку ", "запиши "]) {
            addNote(body)
            if let error = noteSaveError { return "Не удалось сохранить заметку. " + error }
            return "Записала: \(body)."
        }
        if let item = after(["купить ", "в список покупок ", "добавь в покупки "]) {
            addShopItem(item)
            return "Добавила в покупки: \(item)."
        }
        if let body = after(["добавь дело ", "дело ", "задача "]) {
            addTodo(body, due: nil, priority: 1)
            return "Записала дело: \(body)."
        }
        if text.contains("погода") {
            if weatherText.isEmpty { refreshWeather() }
            return weatherText.isEmpty ? "Смотрю погоду, отвечу через секунду." : "Погода: \(weatherText)"
        }
        if text.contains("что играет") || text.contains("музык") {
            if let source = externalSource {
                return "Играет «\(trackTitle)», исполнитель \(trackArtist), источник \(source)."
            }
            if let file = openedFileName {
                return "Играет файл «\(file)»."
            }
            return "Сейчас ничего не играет."
        }
        if text.contains("памят") || text.contains("состояни") || text.contains("загрузк") {
            return String(format: "Свободно памяти %.1f гигабайта, процессор загружен на %.0f процентов.",
                          snap.ram_free_gb, snap.cpu_load * 100)
        }
        return "Не поняла просьбу. Скажите, например: «открой ютуб», «найди в Finder отчёт» "
            + "или «таймер на десять минут»."
            + (hasClaudeKey ? "" : " А чтобы я выполняла любые просьбы, подключите ИИ в «Ассистенте».")
    }

    // MARK: - Слушаю ваш голос

    var isSpeechAvailable: Bool { speechRecognizer?.isAvailable == true }

    /// Уровень сигнала с микрофона: по нему видно, доходит ли звук вообще.
    /// Пишется из аудиопотока, читается в интерфейсе — для индикатора это
    /// безопасно, значение живёт один тик.
    private(set) var inputLevel: Double = 0

    /// Разрешения словами — чтобы на экране было видно, что именно мешает.
    var speechAccessText: String {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:   return "распознавание разрешено"
        case .denied:       return "распознавание запрещено"
        case .restricted:   return "распознавание ограничено системой"
        case .notDetermined: return "спросим разрешение на распознавание"
        @unknown default:   return "распознавание: неизвестное состояние"
        }
    }

    /// Имя микрофона, с которого слушаем: если выбран не тот вход,
    /// это видно прямо на экране, а не только по тишине в ответ.
    var micInputName: String {
        if let preferredInputDevice, let name = AudioInput.name(of: preferredInputDevice) {
            return name
        }
        return AudioInput.name(of: AudioInput.defaultDevice)
            ?? AVCaptureDevice.default(for: .audio)?.localizedName
            ?? "микрофон по умолчанию"
    }

    var micAccessText: String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:   return "микрофон разрешён"
        case .denied:       return "микрофон запрещён"
        case .restricted:   return "микрофон ограничен системой"
        case .notDetermined: return "спросим доступ к микрофону"
        @unknown default:   return "микрофон: неизвестное состояние"
        }
    }

    private var listeningRequestID = UUID()
    private var permissionRequestPending = false
    private var composerTranscript: ((String) -> Void)?
    var isComposerDictating: Bool { composerTranscript != nil }

    func startComposerDictation(_ receive: @escaping (String) -> Void) -> String {
        guard !isComposerDictating, !isFinalizingSpeech, !permissionRequestPending else {
            return "Подождите, пока закончится распознавание."
        }
        guard !isListening || wakeMode else { return "Сначала завершите голосовую запись." }
        if isListening {
            stopCapture()
            whisperRecorder?.discard()
        }
        wakeMode = false
        composerTranscript = receive
        if interruptSpeech() {
            sawSpeechSinceRequest = true
            let requestID = UUID()
            listeningRequestID = requestID
            permissionRequestPending = true
            voiceStatus = "готовлю микрофон…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.listeningRequestID == requestID else { return }
                self.permissionRequestPending = false
                _ = self.beginListening()
                self.notifyObservers()
            }
        } else {
            _ = beginListening()
        }
        return ""
    }

    func stopComposerDictation() {
        if isComposerDictating, isListening { finishListening() }
    }

    @discardableResult
    func cancelComposerDictation() -> Bool {
        guard isComposerDictating else { return false }
        stopCapture()
        invalidateComposerDictation()
        voiceStatus = "диктовка отменена"
        notifyObservers()
        return true
    }

    private func invalidateComposerDictation() {
        guard isComposerDictating else { return }
        composerTranscript = nil
        listeningRequestID = UUID()
        permissionRequestPending = false
        pendingCompletion = false
        pendingLegacyCompletion = false
        whisperRecorder?.discard()
        whisperRecorder = nil
    }

    func startListening() -> String {
        guard !isComposerDictating else { return "Идёт диктовка в поле ввода." }
        return beginListening()
    }

    private func beginListening() -> String {
        guard !isListening, !permissionRequestPending, !isFinalizingSpeech else { return "Распознавание ещё идёт." }
        let requestID = UUID()
        listeningRequestID = requestID

        pendingCompletion = false
        pendingLegacyCompletion = false
        heardText = ""
        committedHeard = ""
        spokenAnswer = ""
        inputLevel = 0
        lastSpeechActivity = ProcessInfo.processInfo.systemUptime
        restartCount = 0
        quietTicks = 0
        quietHintShown = false
        lastSpeechError = nil
        whisperRecorder = WhisperSpeech.Recorder()

        /* Порядок важен: `isAvailable` у SFSpeechRecognizer равен false,
           пока распознавание не разрешено. Раньше эта проверка стояла
           первой — приложение отказывалось слушать, так и не спросив
           разрешение, и микрофон «не слышал» ровно по этой причине. */
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            requestMicThenCapture(requestID: requestID)
            return "Слушаю…"
        case .notDetermined:
            voiceStatus = "прошу разрешение…"
            permissionRequestPending = true
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                DispatchQueue.main.async {
                    guard let self, self.listeningRequestID == requestID else { return }
                    self.permissionRequestPending = false
                    if status == .authorized {
                        self.requestMicThenCapture(requestID: requestID)
                    } else {
                        self.voiceStatus = "нет разрешения на распознавание"
                        self.invalidateComposerDictation()
                        self.notifyObservers()
                    }
                }
            }
            return "Спрашиваю разрешение на распознавание речи…"
        default:
            voiceStatus = "нет разрешения на распознавание"
            invalidateComposerDictation()
            toast("Разрешите распознавание речи: «Системные настройки» → "
                  + "«Конфиденциальность» → «Речь»")
            return "Нет разрешения на распознавание речи."
        }
    }

    /// Микрофон спрашиваем после распознавания: так человек видит один
    /// системный запрос за раз и понимает, на что отвечает.
    private func requestMicThenCapture(requestID: UUID) {
        guard listeningRequestID == requestID else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginCapture()
        case .notDetermined:
            voiceStatus = "прошу доступ к микрофону…"
            permissionRequestPending = true
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.listeningRequestID == requestID else { return }
                    self.permissionRequestPending = false
                    if granted {
                        self.beginCapture()
                    } else {
                        self.voiceStatus = "нет доступа к микрофону"
                        self.invalidateComposerDictation()
                        self.toast("Разрешите доступ к микрофону для Норы")
                    }
                }
            }
        default:
            voiceStatus = "нет доступа к микрофону"
            invalidateComposerDictation()
            toast("Разрешите доступ к микрофону: «Системные настройки» → "
                  + "«Конфиденциальность» → «Микрофон»")
        }
    }

    func toggleListening() -> String {
        guard !isComposerDictating else { return "Идёт диктовка в поле ввода." }
        if interruptSpeech() {
            sawSpeechSinceRequest = true
            let requestID = UUID()
            listeningRequestID = requestID
            permissionRequestPending = true
            voiceStatus = "готовлю микрофон…"
            // Дать затихнуть звуку из динамиков, прежде чем включать микрофон.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.listeningRequestID == requestID else { return }
                self.permissionRequestPending = false
                self.wakeMode = self.conversationMode
                _ = self.startListening()
                self.notifyObservers()
            }
            return "Слушаю после паузы…"
        }
        // Нажали микрофон, пока Нора слушает в фоне, — дальше слушает как обычно, без «Нора».
        if isListening, wakeMode, !conversationMode {
            wakeMode = false
            heardText = ""
            voiceStatus = "слушаю…"
            return "Слушаю…"
        }
        return isListening ? finishListening() : startListening()
    }

    // MARK: - Всегда слушать «Нора»

    /// Нора слушает в фоне и выполняет фразы со своим именем: «Нора, открой ютуб».
    var alwaysListening: Bool {
        get { defaults.bool(forKey: "nora_always_listen") }
        set {
            defaults.set(newValue, forKey: "nora_always_listen")
            if newValue { startWakeSupervisor() } else if !conversationMode { stopWakeListening() }
        }
    }

    /// Явная голосовая сессия. После ответа микрофон включается снова.
    private(set) var conversationMode = false

    func setConversationMode(_ enabled: Bool) {
        conversationMode = enabled
        if isComposerDictating {
            if enabled { startWakeSupervisor() }
            else if !alwaysListening { stopWakeListening() }
            notifyObservers()
            return
        }
        if enabled {
            if isListening { wakeMode = true }
            startWakeSupervisor()
            superviseWake()
        } else {
            listeningRequestID = UUID()
            permissionRequestPending = false
            pendingCompletion = false
            pendingLegacyCompletion = false
            if wakeMode { stopCapture() }
            whisperRecorder?.finish { _ in }
            whisperRecorder = nil
            wakeMode = false
            voiceStatus = "готова слушать"
            if !alwaysListening { stopWakeListening() }
        }
        notifyObservers()
    }

    /// Текущее слушание — фоновое (ждёт «Нора»), а не по кнопке.
    private(set) var wakeMode = false
    /// После одного «Нора» следующая фраза — просьба, даже без имени.
    private var awaitingCommandUntil = Date.distantPast
    private var wakeSupervisor: Timer?
    private var wakeCaptureStarted = Date.distantPast

    /// Раз в секунду: если фоновое слушание включено, а Нора молчит и не слушает, —
    /// снова включаем микрофон. Пока Нора говорит, не слушаем: иначе услышит себя.
    func startWakeSupervisor() {
        guard (alwaysListening || conversationMode), !Monitor.isDemo, wakeSupervisor == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.superviseWake() }
        RunLoop.main.add(timer, forMode: .common)
        wakeSupervisor = timer
    }

    private func superviseWake() {
        guard alwaysListening || conversationMode, !permissionRequestPending, !isComposerDictating else { return }
        if isListening {
            // Долгая тишина — перезапускаем распознавание: старый движок обрывается через минуту.
            if wakeMode, heardText.isEmpty, Date().timeIntervalSince(wakeCaptureStarted) > 50 {
                stopCapture()
                wakeMode = false
            }
            return
        }
        if isSpeaking {
            sawSpeechSinceRequest = true
            return
        }
        // Не включаем микрофон, пока готовится звук: иначе поздний ответ попадёт в распознавание.
        if voiceSynthesisPending {
            if Date().timeIntervalSince(lastSpeakRequest) < 60 { return }
            stopSpeaking()
        }
        if !sawSpeechSinceRequest, Date().timeIntervalSince(lastSpeakRequest) < 1 { return }
        guard !agentRunning, !pendingCompletion, !pendingLegacyCompletion else { return }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            // Разрешения спросим один раз — по обычному пути слушания.
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined
                || AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                wakeMode = true
                _ = startListening()
            }
            return
        }
        guard Date() > wakeBackoffUntil else { return }
        wakeMode = true
        wakeCaptureStarted = Date()
        _ = startListening()
        if isListening {
            if conversationMode { voiceStatus = "разговор: слушаю…" }
            else if Date() > awaitingCommandUntil { voiceStatus = "жду «Нора»" }
        } else if !permissionRequestPending {
            // Микрофон не поднялся — не дёргаем его каждую секунду, попробуем через полминуты.
            wakeMode = false
            wakeBackoffUntil = Date().addingTimeInterval(30)
        }
    }

    private var wakeBackoffUntil = Date.distantPast

    /// Где сейчас разговор — по этому аватар выбирает позу и мимику.
    enum Conversation { case idle, listening, thinking, speaking }

    var conversation: Conversation {
        if isSpeaking { return .speaking }
        if agentRunning || pendingCompletion || pendingLegacyCompletion { return .thinking }
        // В фоне Нора слушает всё время — «слушающей» её показываем, только когда к ней обратились
        // или когда что-то уже слышно.
        if isListening, conversationMode || !wakeMode || Date() < awaitingCommandUntil
            || (!heardText.isEmpty && WakeWord.command(in: heardText) != nil) { return .listening }
        return .idle
    }

    /// Сколько примерно продлится текущий ответ вслух (для печати текста по словам).
    var speechDuration: TimeInterval? { neuralPlayer.map { $0.duration } }
    private var lastSpeakRequest = Date.distantPast
    private var sawSpeechSinceRequest = true
    private var voiceSynthesisPending = false

    func stopWakeListening() {
        wakeSupervisor?.invalidate()
        wakeSupervisor = nil
        guard !isComposerDictating else { return }
        listeningRequestID = UUID()
        permissionRequestPending = false
        pendingCompletion = false
        pendingLegacyCompletion = false
        whisperRecorder?.finish { _ in }
        whisperRecorder = nil
        if wakeMode, isListening { stopCapture() }
        wakeMode = false
        voiceStatus = "готова слушать"
    }

    private func beginCapture() {
        stopCapture()
        // Сначала пробуем новый движок: на macOS 26+ он распознаёт на устройстве.
        if #available(macOS 26, *), SpeechTranscriber.isAvailable, !modernSpeechBlocked {
            beginModernCapture()
            return
        }
        beginLegacyCapture()
    }

    /// Старый путь: SFSpeechRecognizer. Остаётся для систем до macOS 26
    /// и как запасной, если новый движок не поднялся.
    private func beginLegacyCapture() {
        defer {
            if !isListening { invalidateComposerDictation() }
        }
        guard let speechRecognizer else {
            voiceStatus = "распознавание недоступно"
            return
        }
        guard speechRecognizer.isAvailable else {
            voiceStatus = "распознавание недоступно"
            toast("Включите диктовку: «Клавиатура» → «Диктовка», и добавьте русский язык.")
            return
        }

        // Обычная запись тоже должна оставаться на Mac. SFSpeechRecognizer
        // иначе может незаметно отправить аудио на сервер Apple.
        guard speechRecognizer.supportsOnDeviceRecognition else {
            voiceStatus = "локальная модель речи недоступна"
            toast("На этом Mac нет локального распознавания русского. Аудио не отправляется в сеть.")
            return
        }

        let engine = AVAudioEngine()
        let request = makeRecognitionRequest(onDevice: true)

        // Если системный вход уже подводил, сразу берём встроенный микрофон:
        // смена устройства на работающем движке рвёт поток, поэтому до старта.
        if let preferred = preferredInputDevice {
            AudioInput.use(preferred, in: engine)
        }
        let input = engine.inputNode
        // Без проверки каналов тап роняет приложение, если микрофона нет.
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            voiceStatus = "микрофон не найден"
            toast("Не нашла микрофон. Проверьте, что он подключён и выбран в системе.")
            return
        }
        let speechInput = SpeechInput(sampleRate: format.sampleRate)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self, weak engine] buffer, _ in
            let sample = speechInput.process(buffer)
            self?.recognitionRequest?.append(buffer)
            self?.whisperRecorder?.append(buffer, voiceDetected: sample?.hasVoice)
            if let sample {
                DispatchQueue.main.async { [weak self, weak engine] in
                    guard let self, let engine, self.audioEngine === engine else { return }
                    self.applyLevel(sample)
                }
            }
        }
        tapInstalled = true
        recognitionRequest = request
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stopCapture()
            voiceStatus = "микрофон не запустился"
            toast("Микрофон не запустился: \(error.localizedDescription)")
            return
        }

        audioEngine = engine
        isListening = true
        voiceStatus = "слушаю…"
        startRecognitionTask(with: request)
        startAutoStop()

        /* Смена входа (наушники, гарнитура, переход на другой микрофон)
           меняет формат потока: без перезапуска распознавание молча
           умирает, а выглядит это как «Нора не слышит». */
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.isListening else { return }
            self.restartCapture()
        }
    }

    /// Новый путь: SpeechAnalyzer + русский SpeechTranscriber (macOS 26+).
    @available(macOS 26, *)
    private func beginModernCapture() {
        guard let listener = ModernSpeechListener(recorder: whisperRecorder) else {
            beginLegacyCapture()
            return
        }
        modernSpeech = listener
        pendingCompletion = false
        inputLevel = 0
        isListening = true
        voiceStatus = "готовлю распознавание…"
        startAutoStop()

        listener.onText = { [weak self, weak listener] text in
            guard let self, let listener, self.modernSpeech as AnyObject? === listener else { return }
            // Финальный результат приходит уже после остановки — его тоже берём.
            guard self.isListening || self.pendingCompletion else { return }
            self.heardText = SpeechLexicon.join(self.committedHeard, text)
            for observer in self.observers { observer(self) }
        }
        listener.onLevel = { [weak self, weak listener] sample in
            guard let self, let listener, self.modernSpeech as AnyObject? === listener, self.isListening else { return }
            self.noteSpeechInput(sample)
            for observer in self.observers { observer(self) }
        }
        listener.onError = { [weak self, weak listener] message in
            guard let self, let listener, self.modernSpeech as AnyObject? === listener, self.isListening else { return }
            self.voiceStatus = message
        }

        Task { @MainActor [weak self, listener] in
            do {
                try await listener.prepare()
                guard self?.modernSpeech as AnyObject? === listener else { return }
                try await listener.start()
                guard let self, self.modernSpeech as AnyObject? === listener else {
                    listener.stop()
                    return
                }
                self.voiceStatus = "слушаю…"
            } catch {
                guard let self, self.isListening, self.modernSpeech as AnyObject? === listener else { return }
                // Если новый движок не распознаёт язык, используем прежний.
                self.modernSpeechBlocked = true
                self.stopCapture()
                self.voiceStatus = "распознавание: " + error.localizedDescription
                self.beginLegacyCapture()
            }
        }
    }

    private func noteSpeechInput(_ sample: SpeechInput.Sample) {
        inputLevel = sample.level
        if sample.hasVoice { lastSpeechActivity = ProcessInfo.processInfo.systemUptime }
    }

    /// Применяет уровень сигнала на главном потоке.
    private func applyLevel(_ sample: SpeechInput.Sample) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard isListening else { return }
        noteSpeechInput(sample)
        let newLevel = sample.level

        /* Если сигнала нет несколько секунд подряд — говорим об этом прямо.
           Иначе человек говорит, а Нора молча отвечает «не расслышала»,
           и непонятно, что дело в микрофоне, а не в распознавании. */
        if newLevel < 0.004 { quietTicks += 1 } else { quietTicks = 0 }
        if quietTicks == 100, heardText.isEmpty,
           !switchedToBuiltIn,
           let builtIn = AudioInput.builtInDevice,
           preferredInputDevice == nil,
           builtIn != AudioInput.defaultDevice {
            /* Системный вход выбран, но в нём тишина: обычно это виртуальное
               устройство записи экрана или агрегат из Audio MIDI Setup.
               Переходим на встроенный микрофон и говорим об этом прямо. */
            switchedToBuiltIn = true
            quietTicks = 0
            preferredInputDevice = builtIn
            voiceStatus = "слушаю встроенный микрофон"
            toast("Выбранный вход молчит, слушаю встроенный микрофон")
            restartCapture()
        } else if quietTicks == 190, !quietHintShown, heardText.isEmpty,
                  voiceStatus == "слушаю…" {
            quietHintShown = true
            voiceStatus = "микрофон молчит, проверьте выбранный вход"
            toast("Микрофон молчит: проверьте вход в «Звук» → «Вход»")
        }
        // Живо показываем уровень, не дожидаясь тика таймера (раз в секунду).
        if levelNotifyCounter % 3 == 0 {
            for observer in observers { observer(self) }
        }
        levelNotifyCounter += 1
    }

    private var levelNotifyCounter = 0

    private var restartCount = 0
    /// Микрофон, который слушаем: если системный вход молчит, переходим
    /// на встроенный и запоминаем это до конца работы приложения.
    private var preferredInputDevice: AudioDeviceID?
    private var switchedToBuiltIn = false
    /// Сколько кадров подряд микрофон молчит и показывали ли подсказку.
    private var quietTicks = 0
    private var quietHintShown = false
    /// Новый движок не поддерживает русский на этой системе — второй раз не пробуем.
    private var modernSpeechBlocked = false
    /// Последняя ошибка распознавания: показываем причину, а не «не расслышала».
    private var lastSpeechError: String?
    /// Ждём финальный текст старого движка после остановки.
    private var pendingLegacyCompletion = false
    var isFinalizingSpeech: Bool { pendingCompletion || pendingLegacyCompletion }

    private func makeRecognitionRequest(onDevice: Bool) -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if #available(macOS 13, *) { request.addsPunctuation = true }
        request.contextualStrings = SpeechLexicon.phrases
        // Фоновое слушание — только на устройстве: звук не уходит на серверы.
        request.requiresOnDeviceRecognition = onDevice
        request.taskHint = .dictation
        return request
    }

    /// Номер текущей задачи распознавания. Ответ от уже закрытой задачи
    /// не должен затирать фразу и запускать распознавание заново.
    private var recognitionGeneration = 0
    private var lastTaskRestart = Date.distantPast

    private func startRecognitionTask(with request: SFSpeechAudioBufferRecognitionRequest) {
        guard let speechRecognizer else { return }
        let generation = recognitionGeneration
        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.recognitionGeneration == generation else { return }
                if let result {
                    self.acceptLegacyText(result.bestTranscription.formattedString, isFinal: result.isFinal)
                    if result.isFinal { return }
                }
                guard let error else { return }
                self.lastSpeechError = error.localizedDescription
                if self.pendingLegacyCompletion {
                    self.completeLegacyStop(for: self.listeningRequestID)
                    return
                }
                guard self.isListening else { return }
                /* Распознавание живёт ограниченное время и обрывается на
                   паузах. Пока человек не нажал «стоп», продолжаем слушать;
                   после трёх обрывов без результата честно останавливаемся,
                   чтобы не крутиться бесконечно. */
                if self.heardText.isEmpty {
                    self.restartCount += 1
                }
                guard self.restartCount < 4 else {
                    self.finishListening()
                    return
                }
                self.restartCapture()
            }
        }
    }

    private func acceptLegacyText(_ piece: String, isFinal: Bool) {
        if !isFinal {
            heardText = SpeechLexicon.join(committedHeard, piece)
            return
        }
        if !piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            committedHeard = SpeechLexicon.join(committedHeard, piece)
            heardText = committedHeard
        }
        if isListening {
            continueRecognition()
        } else {
            completeLegacyStop(for: listeningRequestID)
        }
    }

    private func completeLegacyStop(for requestID: UUID) {
        guard pendingLegacyCompletion, listeningRequestID == requestID else { return }
        pendingLegacyCompletion = false
        completeListening()
    }

    /// Старый движок закрывает фразу на короткой паузе. Задачу поднимаем снова
    /// на том же микрофоне, а уже сказанное остаётся в `committedHeard`.
    private func continueRecognition() {
        guard isListening, audioEngine != nil, speechRecognizer != nil else { return }
        let now = Date()
        // Пустой «конец фразы» сразу после старта не должен крутить задачи без паузы.
        if now.timeIntervalSince(lastTaskRestart) < 0.3, heardText.isEmpty { return }
        lastTaskRestart = now
        recognitionGeneration += 1
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        let request = makeRecognitionRequest(onDevice: true)
        recognitionRequest = request
        startRecognitionTask(with: request)
    }

    /// Пересобирает поток и задачу распознавания, не теряя услышанное.
    private func restartCapture() {
        guard isListening else { return }
        if !heardText.isEmpty { committedHeard = heardText }
        stopCapture()
        beginCapture()
        if heardText.isEmpty { heardText = committedHeard }
    }

    /// Заканчивает слушание и отвечает на распознанное.
    @discardableResult
    func finishListening() -> String {
        guard !isFinalizingSpeech else { return "" }
        /* Новый движок отдаёт финальный текст не мгновенно: сначала просим
           его завершить разбор, и только потом отвечаем. Иначе последняя
           фраза терялась и Нора говорила «не расслышала». */
        if #available(macOS 26, *), let modern = modernSpeech as? ModernSpeechListener {
            /* Поток закрываем и ждём, пока движок допишет конец фразы.
               Раньше Нора отвечала через 0,6 с и теряла последнее слово. */
            isListening = false
            inputLevel = 0
            pendingCompletion = true
            voiceStatus = "разбираю услышанное…"
            let requestID = listeningRequestID
            Task { @MainActor [weak self] in
                let text = await modern.finish()
                guard let self, self.pendingCompletion, self.listeningRequestID == requestID else { return }
                if !text.isEmpty {
                    self.heardText = SpeechLexicon.join(self.committedHeard, text)
                }
                self.pendingCompletion = false
                self.modernSpeech = nil
                self.completeListening()
            }
            return ""
        }

        // Закрыть микрофон сразу и подождать финал даже при уже видимом промежуточном тексте.
        if isListening, recognitionRequest != nil {
            isListening = false
            pendingLegacyCompletion = true
            inputLevel = 0
            voiceStatus = "распознаю сказанное…"
            stopMicrophoneKeepingResult()
            let requestID = listeningRequestID
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.completeLegacyStop(for: requestID)
            }
            return ""
        }
        return completeListening()
    }

    /// Выключает микрофон, но оставляет распознавание живым, чтобы дошёл
    /// финальный текст после нажатия «стоп».
    private func stopMicrophoneKeepingResult() {
        if tapInstalled {
            audioEngine?.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        audioEngine?.stop()
        audioEngine = nil
        recognitionRequest?.endAudio()
    }

    /// Ответ на услышанное: общий путь для обоих движков.
    @discardableResult
    func completeListening() -> String {
        if let recorder = whisperRecorder {
            whisperRecorder = nil
            if isComposerDictating { stopCapture() }
            let requestID = listeningRequestID
            pendingCompletion = true
            if WhisperSpeech.isReady { voiceStatus = "уточняю фразу локально…" }
            let prompt = isComposerDictating || !heardText.isEmpty ? SpeechLexicon.whisperPrompt : nil
            recorder.finish(prompt: prompt, requireVoice: heardText.isEmpty) { [weak self] transcript in
                DispatchQueue.main.async {
                    guard let self, self.pendingCompletion, self.listeningRequestID == requestID else { return }
                    self.pendingCompletion = false
                    self.heardText = SpeechLexicon.preferredTranscript(native: self.heardText, alternate: transcript)
                    _ = self.completeListening()
                }
            }
            return ""
        }
        if let receive = composerTranscript {
            let text = heardText.trimmingCharacters(in: .whitespacesAndNewlines)
            stopCapture()
            invalidateComposerDictation()
            voiceStatus = text.isEmpty ? "не расслышала" : "черновик готов к отправке"
            if text.isEmpty { toast("Ничего не расслышала. Попробуйте ещё раз.") }
            else { receive(text) }
            notifyObservers()
            return ""
        }
        if wakeMode && !conversationMode {
            let phrase = heardText.trimmingCharacters(in: .whitespacesAndNewlines)
            stopCapture()
            wakeMode = false
            let awaiting = Date() < awaitingCommandUntil
            guard let command = WakeWord.command(in: phrase) ?? (awaiting && !phrase.isEmpty ? phrase : nil) else {
                // Говорили не с Норой — молча слушаем дальше.
                heardText = ""
                voiceStatus = awaiting ? "слушаю просьбу…" : "жду «Нора»"
                return ""
            }
            awaitingCommandUntil = .distantPast
            guard !command.isEmpty else {
                // Позвали по имени — ждём просьбу следующей фразой.
                awaitingCommandUntil = Date().addingTimeInterval(12)
                heardText = ""
                voiceStatus = "слушаю просьбу…"
                speak("Да?")
                return "Да?"
            }
            heardText = command
        }
        let heard = heardText.trimmingCharacters(in: .whitespacesAndNewlines)
        stopCapture()
        wakeMode = false
        guard !heard.isEmpty else {
            if let lastSpeechError {
                voiceStatus = "распознавание: " + lastSpeechError
            } else {
                voiceStatus = "не расслышала"
            }
            return "Ничего не расслышала."
        }
        logCommand("Сказано: " + heard)
        if shouldUseAgent(heard) {
            startAgent(heard, commandInput: .voice)
            return "Думаю…"
        }
        if !Monitor.isDemo { NoraCharacter.shared.learn(heard) }
        let direct = localRequest(heard)
        let reply = direct.map(performLocalRequest) ?? answer(for: heard, commandInput: .voice)
        spokenAnswer = reply
        voiceHistory.append(VoiceExchange(said: heard, reply: reply, date: Date(), timeQuestion: direct?.question))
        if voiceHistory.count > 50 {
            let removable = voiceHistory.prefix(voiceHistory.count - 50).prefix { $0.branch == nil }
            voiceHistory.removeFirst(removable.count)
        }
        voiceStatus = "ответила"
        toast(reply)
        speak(reply)
        return reply
    }

    /// Обрабатывает распознанную фразу тем же путём, что и микрофон.
    /// Отделено от звука, чтобы этот путь можно было проверить.
    @discardableResult
    func handleTranscript(_ text: String) -> String {
        heardText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return finishListening()
    }

    func legacyStopCheck() -> Bool {
        precondition(Self.isDemo)
        var received: [String] = []
        func begin(_ text: String) -> UUID {
            setComposerDictationForTesting { received.append($0) }
            isListening = true
            committedHeard = ""
            heardText = text
            recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
            let id = UUID()
            listeningRequestID = id
            return id
        }
        _ = begin("Поставь таймер")
        finishListening()
        guard received.isEmpty, pendingLegacyCompletion else { return false }
        acceptLegacyText("Поставь таймер на сорок минут", isFinal: true)
        guard received == ["Поставь таймер на сорок минут"], !pendingLegacyCompletion else { return false }
        let cancelled = begin("Отмена")
        finishListening()
        guard cancelComposerDictation() else { return false }
        let current = begin("Следующая запись")
        finishListening()
        completeLegacyStop(for: cancelled)
        guard received.count == 1, pendingLegacyCompletion else { return false }
        completeLegacyStop(for: current)
        return received == ["Поставь таймер на сорок минут", "Следующая запись"] && !pendingLegacyCompletion
    }

    func setComposerDictationForTesting(_ receive: @escaping (String) -> Void) {
        precondition(Self.isDemo)
        composerTranscript = receive
    }

    private func stopCapture() {
        recognitionGeneration += 1
        isListening = false
        inputLevel = 0
        if #available(macOS 26, *), let modern = modernSpeech as? ModernSpeechListener {
            modern.stop()
            modernSpeech = nil
        }
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
            self.configObserver = nil
        }
        // Снимаем тап только если его ставили: иначе AVAudioEngine бросает исключение.
        if tapInstalled {
            audioEngine?.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        audioEngine?.stop()
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    // MARK: - Связь с сервером Норы по MQTT

    /// Позвать экран, когда что-то изменилось в связи.
    var onMQTTChanged: (() -> Void)?

    private let mqtt = MqttClient()

    /// Отправлять команды в сервер Норы. По умолчанию выключено:
    /// это управление домом, пусть включают осознанно.
    var mqttEnabled: Bool {
        get { defaults.object(forKey: "nora_mqtt_on") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "nora_mqtt_on") }
    }

    /// Адрес брокера. По умолчанию тот же, что ждёт Нора: localhost:1883.
    var mqttHost: String {
        get { defaults.string(forKey: "nora_mqtt_host") ?? "localhost" }
        set { defaults.set(newValue, forKey: "nora_mqtt_host") }
    }

    var mqttPort: Int {
        get { defaults.object(forKey: "nora_mqtt_port") as? Int ?? 1883 }
        set { defaults.set(newValue, forKey: "nora_mqtt_port") }
    }

    /// Темы берём такие же, как в core/config.py у Норы.
    var mqttTopicCommand: String {
        get { defaults.string(forKey: "nora_mqtt_cmd") ?? "nora/command" }
        set { defaults.set(newValue, forKey: "nora_mqtt_cmd") }
    }

    var mqttTopicResponse: String {
        get { defaults.string(forKey: "nora_mqtt_resp") ?? "nora/response" }
        set { defaults.set(newValue, forKey: "nora_mqtt_resp") }
    }

    private(set) var mqttStatus = MqttClient.State.off.rawValue
    private(set) var mqttReply = ""
    private(set) var mqttLog: [String] = []

    var mqttLogText: String {
        mqttLog.isEmpty ? "пока пусто" : mqttLog.joined(separator: "\n")
    }

    var isMqttConnected: Bool { mqttStatus == MqttClient.State.on.rawValue }

    func mqttConnect() {
        mqtt.onState = { [weak self] state in
            guard let self else { return }
            self.mqttStatus = state.rawValue
            // Как только соединение живое — слушаем ответы Норы.
            if state == .on { self.mqtt.subscribe(self.mqttTopicResponse) }
            self.onMQTTChanged?()
        }
        mqtt.onMessage = { [weak self] topic, body in
            guard let self else { return }
            if topic == self.mqttTopicResponse {
                self.mqttReply = body
                self.logCommand("Ответ Норы: " + body)
                self.toast(body)
                self.speak(body)
            }
            self.onMQTTChanged?()
        }
        mqtt.onLog = { [weak self] text in
            guard let self else { return }
            self.mqttLog.append(text)
            if self.mqttLog.count > 40 { self.mqttLog.removeFirst() }
            self.onMQTTChanged?()
        }
        mqtt.connect(host: mqttHost, port: UInt16(clamping: mqttPort), user: "", password: "")
    }

    func mqttDisconnect() {
        mqtt.disconnect()
        mqttStatus = MqttClient.State.off.rawValue
        onMQTTChanged?()
    }

    /// Отправляет команду в nora/command. Возвращает, что сказать человеку.
    func mqttSend(_ text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "Пустая команда" }
        guard mqttEnabled else { return "Связь с сервером Норы выключена" }
        guard isMqttConnected else { return "Нет связи с брокером. Проверьте адрес и порт" }
        logCommand("Команда Норе: " + clean)
        mqttReply = ""
        _ = mqtt.publish(mqttTopicCommand, text: clean)
        return "Отправлено Норе"
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}


// MARK: - Настроение ответа и «не беспокоить»

/// Настроение, которое ИИ ставит в начале ответа: по нему меняются интонация и анимация Норы.
enum Mood: String, CaseIterable {
    case joy = "радость", tender = "нежность", calm = "спокойствие", surprise = "удивление"
    case sad = "грусть", joke = "шутка", care = "забота", focus = "сосредоточенность"

    /// Высота и темп голоса Silero для настроения.
    var prosody: (pitch: String, rate: String) {
        switch self {
        case .joy: return ("high", "fast")
        case .joke: return ("high", "medium")
        case .surprise: return ("x-high", "medium")
        case .tender, .care: return ("medium", "slow")
        case .calm: return ("low", "slow")
        case .sad: return ("low", "x-slow")
        case .focus: return ("medium", "medium")
        }
    }

    /// «[радость] Ура!» → (.joy, «Ура!»). Без тега — (nil, текст как есть).
    static func split(_ raw: String) -> (Mood?, String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("["), let close = text.firstIndex(of: "]") else { return (nil, text) }
        let tag = text[text.index(after: text.startIndex)..<close].lowercased().trimmingCharacters(in: .whitespaces)
        let rest = text[text.index(after: close)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (Mood(rawValue: tag), rest.isEmpty ? text : rest)
    }
}

extension Notification.Name {
    /// Настроение ответа (object — rawValue Mood): аватар играет подходящую анимацию.
    static let noraMood = Notification.Name("noraMood")
    /// Нора замолчала или снова разговаривает (режим «не беспокоить»).
    static let noraQuietChanged = Notification.Name("noraQuietChanged")
}

extension Monitor {
    /// «Не беспокоить»: Нора не болтает сама, ничего не предлагает и сидит на Доке. Отвечает, только если спросить.
    /// Плохое настроение влияет на ответы: грустная или сонная Нора отказывается от необязательных просьб.
    var moodAffectsRequests: Bool {
        get { defaults.object(forKey: "nora_mood_requests") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nora_mood_requests") }
    }

    var quietPreference: QuietModePreference { quietSettings.preference }

    var quietMode: Bool { quietPreference.isActive(at: Date()) || FocusMode.isOn }

    func setQuietMode(_ on: Bool) {
        quietSettings.set(on ? .indefinite : .off)
    }

    @discardableResult
    func setQuietMode(minutes: Int) -> String {
        guard (1...QuietModeCommand.maximumMinutes).contains(minutes) else { return QuietModeCommand.durationHelp }
        let deadline = Date().addingTimeInterval(Double(minutes) * 60)
        quietSettings.set(.until(deadline))
        return "Не буду беспокоить до \(Self.quietTimeLabel(deadline))."
    }

    static func quietTimeLabel(_ deadline: Date) -> String {
        DateFormatter.localizedString(from: deadline,
                                      dateStyle: Calendar.current.isDateInToday(deadline) ? .none : .short,
                                      timeStyle: .short)
    }

    func quietCommand(_ raw: String) -> String? {
        guard let command = QuietModeCommand.parse(raw) else { return nil }
        switch command {
        case .enable:
            setQuietMode(true)
            return "Хорошо, не буду мешать. Посижу тихонько."
        case .disable:
            setQuietMode(false)
            return FocusMode.isOn ? "Режим «Не беспокоить» выключен. Фокус ещё идёт." : "Я снова с тобой!"
        case let .timed(minutes):
            return setQuietMode(minutes: minutes)
        case .invalidDuration:
            return QuietModeCommand.durationHelp
        }
    }
}

// MARK: - Local results in the desktop chat

extension Monitor {
    /// A closed chat, restored history or locked workspace must never retain a live file reference.
    @MainActor
    func clearLocalFileResults() {
        if activeFileSearch != nil { textChatTask?.cancel() }
        var changed = false
        for index in voiceHistory.indices where !voiceHistory[index].fileResults.isEmpty {
            voiceHistory[index].fileResults.removeAll()
            changed = true
        }
        if changed { notifyObservers() }
    }

    @MainActor
    func handleFileConversation(_ text: String) -> Bool {
        guard InterfaceLayout.active == .pistachio, !RemoteContext.fromTelegram, !AppLock.shared.isLocked,
              !agentRunning, !isComposerDictating else { return false }
        if let message = voiceHistory.last,
           let request = PistachioFileRequest.choice(text, since: message.date, count: message.fileResults.count) {
            let item = message.fileResults[request.index]
            guard !Self.isDemo else {
                toast("В деморежиме файлы не открываются.")
                return true
            }
            let alert = NSAlert()
            alert.messageText = request.timer == nil ? "Открыть файл?" : "Открыть файл и запустить таймер?"
            alert.informativeText = item.url.path + (request.timer.map { "\nТаймер на \($0) с" } ?? "")
            alert.addButton(withTitle: "Открыть")
            alert.addButton(withTitle: "Отмена")
            let accepted = alert.runModal() == .alertFirstButtonReturn
            guard !AppLock.shared.isLocked, voiceHistory.last?.id == message.id,
                  voiceHistory.last?.fileResults == message.fileResults else { return true }
            let opened = accepted && PistachioFileSearch.reveal(item, open: true)
            var reply = !accepted ? "Отменила." : opened ? "Открыла файл." : "Не удалось открыть файл. Выберите его в Finder."
            var timer: String?
            if opened, let seconds = request.timer {
                reply += " " + performLocalRequest(.timer(seconds))
                timer = timers.last?.id
            }
            voiceHistory.append(VoiceExchange(said: text, reply: reply, date: Date(), timerID: timer))
            notifyObservers()
            return true
        }
        guard case let .finderSearch(raw) = chatIntent(text) else { return false }
        let query = PistachioFileRequest.query(raw)
        guard !query.isEmpty else { return false }
        if Self.isDemo {
            voiceHistory.append(VoiceExchange(said: text, reply: "В деморежиме поиск не обращается к файлам Mac.", date: Date()))
            notifyObservers()
            return true
        }
        let exchange = VoiceExchange(said: text, reply: "Ищу в файлах Mac…", date: Date(), pending: true)
        activeFileSearch = exchange.id
        let generation = voiceHistoryGeneration
        voiceHistory.append(exchange)
        agentRunning = true
        activeAgentRemote = false
        voiceStatus = "Ищу файлы…"
        let home = FileManager.default.homeDirectoryForCurrentUser
        textChatTask = Task { @MainActor [weak self] in
            let lookup = Task.detached(priority: .userInitiated) { PistachioFileSearch.results(for: query, in: home) }
            let hits = await withTaskCancellationHandler(operation: { await lookup.value }, onCancel: { lookup.cancel() })
            guard let self, generation == self.voiceHistoryGeneration, self.activeFileSearch == exchange.id else { return }
            self.activeFileSearch = nil
            self.agentRunning = false
            self.textChatTask = nil
            self.voiceStatus = "готова слушать"
            guard let i = self.voiceHistory.firstIndex(where: { $0.id == exchange.id }) else { return }
            let cancelled = Task.isCancelled || AppLock.shared.isLocked
            var result = self.voiceHistory[i]
            result.pending = false
            result.fileResults = cancelled ? [] : hits
            result.reply = cancelled ? "Поиск отменён." : hits.isEmpty
                ? "Среди доступных файлов совпадений нет. Попробуйте другое название."
                : (hits.count == 1 ? "Нашла одно совпадение." : "Самое свежее совпадение вверху списка.")
            self.voiceHistory[i] = result
            self.notifyObservers()
        }
        notifyObservers()
        return true
    }
}
