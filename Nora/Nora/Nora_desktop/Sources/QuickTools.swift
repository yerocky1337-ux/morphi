import AppKit
import Carbon.HIToolbox

// MARK: - Быстрые дела

/// Быстрые инструменты Норы доступны по ⌃⌥P из любой программы.

extension Notification.Name {
    static let noraClipboardChanged = Notification.Name("NoraClipboardChanged")
    static let noraKeepAwakeChanged = Notification.Name("NoraKeepAwakeChanged")
    static let noraMicMuteChanged = Notification.Name("NoraMicMuteChanged")
}

// MARK: - История буфера обмена

/// Что копировали: текст последних копирований с поиском и возвратом в буфер.
/// Изображения только по выбору пользователя, до пяти записей в памяти.
enum ClipboardHistory {
    struct Entry: Codable, Equatable {
        let text: String
        let date: Date
    }

    private(set) static var entries: [Entry] = []
    enum Recent { case text(String), image(Data) }
    private(set) static var recent: [Recent] = []
    static var includeImages: Bool {
        get { UserDefaults.standard.bool(forKey: "nora_clipboard_images") }
        set {
            UserDefaults.standard.set(newValue, forKey: "nora_clipboard_images")
            if !newValue { recent = entries.prefix(5).map { .text($0.text) } }
        }
    }

    private static func remember(_ item: Recent) {
        recent.insert(item, at: 0)
        if recent.count > 5 { recent.removeLast() }
    }
    private static let limit = 80
    private static var lastChange = NSPasteboard.general.changeCount
    private static var timer: Timer?

    private static var storage: URL {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora", isDirectory: true)
        return folder.appendingPathComponent("clipboard.json")
    }

    static func start() {
        guard timer == nil else { return }
        load()
        recent = entries.prefix(5).map { .text($0.text) }
        // Отсчёт ведём от текущего буфера: иначе первая же копия после запуска
        // совпадёт с лениво созданным lastChange и потеряется.
        lastChange = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: 0.7, repeats: true) { _ in poll() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private static func poll() {
        let board = NSPasteboard.general
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount
        guard !Incognito.isOn, !AppLock.shared.isLocked,
              ScreenText.recordable(board.types?.map(\.rawValue) ?? []) else { return }
        guard let raw = board.string(forType: .string) else {
            if includeImages, let type = board.availableType(from: [.png, .tiff]), let bytes = board.data(forType: type),
               bytes.count <= 8_000_000 {
                remember(.image(bytes))
                NotificationCenter.default.post(name: .noraClipboardChanged, object: nil)
            }
            return
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 20_000, entries.first?.text != text else { return }
        remember(.text(text))
        entries.insert(Entry(text: text, date: Date()), at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        save()
        NotificationCenter.default.post(name: .noraClipboardChanged, object: nil)
    }

    static func filtered(_ query: String) -> [Entry] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return entries }
        return entries.filter { $0.text.localizedCaseInsensitiveContains(needle) }
    }

    /// Вернуть запись в буфер обмена — дальше её вставляют обычным ⌘V.
    static func copy(_ entry: Entry) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(entry.text, forType: .string)
        lastChange = board.changeCount
    }

    static func clear() {
        entries.removeAll()
        recent.removeAll()
        save()
        NotificationCenter.default.post(name: .noraClipboardChanged, object: nil)
    }

    private static func load() {
        guard let data = try? Data(contentsOf: storage),
              let saved = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        entries = saved
    }

    private static func save() {
        try? FileManager.default.createDirectory(at: storage.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entries) { try? PrivateSecretsFile.replace(data, at: storage) }
    }
}

// MARK: - Keep Awake

/// «Не спать»: экран и система остаются бодрыми, пока не выйдет время или не выключат.
enum KeepAwake {
    private static var token: NSObjectProtocol?
    private static var timer: Timer?
    private(set) static var until: Date?

    static var isOn: Bool { token != nil }
    static var now: Date { Date() }

    /// Остаток в секундах; nil — без ограничения по времени.
    static var remaining: TimeInterval? {
        guard let until else { return nil }
        return max(0, until.timeIntervalSinceNow)
    }

    static func toggle(minutes: Int?) {
        isOn ? stop() : start(minutes: minutes)
    }

    static func start(minutes: Int?) {
        stop()
        token = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .userInitiated],
            reason: "Нора: Mac не спит")
        until = minutes.map { Date().addingTimeInterval(TimeInterval($0) * 60) }
        if let until {
            let timer = Timer(fire: until, interval: 0, repeats: false) { _ in stop() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        NotificationCenter.default.post(name: .noraKeepAwakeChanged, object: nil)
    }

    static func stop() {
        if let token { ProcessInfo.processInfo.endActivity(token) }
        token = nil
        timer?.invalidate()
        timer = nil
        until = nil
        NotificationCenter.default.post(name: .noraKeepAwakeChanged, object: nil)
    }

    /// «Ещё 1 ч 20 мин» — подпись для панели.
    static var statusText: String {
        guard isOn else { return "выключено" }
        guard let remaining else { return "включено, без ограничения" }
        let minutes = max(1, Int((remaining / 60).rounded(.up)))
        return minutes >= 60 ? "ещё \(minutes / 60) ч \(minutes % 60) мин" : "ещё \(minutes) мин"
    }
}

// MARK: - Микрофон

/// Тишина на выбранном входе: уровень запоминается и возвращается тем же действием.
enum MicMute {
    static var isAvailable: Bool { nora_mic_muted() >= 0 }
    static var isMuted: Bool { nora_mic_muted() == 1 }

    @discardableResult
    static func toggle() -> Bool {
        let next = !isMuted
        nora_mic_set_muted(next ? 1 : 0)
        NotificationCenter.default.post(name: .noraMicMuteChanged, object: nil)
        return next
    }
}

// MARK: - Панель

/// Компактная панель с общим плеером и вкладками для остальных инструментов.
final class ToolsPanel: NSPanel {
    private static var shared: ToolsPanel?
    private static var hotKey: EventHotKeyRef?

    static let shortcutTitle = "⌃⌥P"

    static func register() {
        ClipboardHistory.start()
        QuickNora.installHandler()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x4E4F5241), id: 2)
        let modifiers = UInt32(controlKey | optionKey)
        if RegisterEventHotKey(UInt32(kVK_ANSI_P), modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr {
            hotKey = ref
        }
    }

    static func toggle() {
        togglePanel(anchoredTo: nil)
    }

    static func toggle(anchoredTo button: NSStatusBarButton) {
        togglePanel(anchoredTo: button)
    }

    private static func togglePanel(anchoredTo button: NSStatusBarButton?) {
        if let shared, shared.isVisible { shared.close(); return }
        showPanel(anchoredTo: button)
    }

    static func show() {
        showPanel(anchoredTo: nil)
    }

    private static func showPanel(anchoredTo button: NSStatusBarButton?) {
        let selection = shared?.tools.selectedTab ?? 0
        if let shared, shared.light != Theme.isLight {
            shared.close()
            self.shared = nil
        }
        let panel = shared ?? ToolsPanel()
        shared = panel
        panel.tools.selectTab(selection)
        if let button {
            panel.positionBelow(button)
        } else if !panel.isVisible {
            panel.centerOnCurrentScreen()
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: false)
        panel.tools.startUpdates()
    }

    private let light = Theme.isLight
    private let tools = ToolsContentView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 438, height: 462),
                   styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Инструменты Норы"
        isFloatingPanel = true
        level = .floating
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        hidesOnDeactivate = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: light ? .aqua : .darkAqua)

        let content = makePanel(radius: 20)
        contentView = content
        let titleLabel = makeLabel(title, font: Theme.rounded(18, .semibold))
        let close = makeCircleButton("xmark", diameter: 28, title: "Закрыть панель",
                                     tint: Theme.textDim, style: .ghost, target: self, action: #selector(dismiss))
        let header = NSStackView.horizontal(spacing: 8)
        header.alignment = .centerY
        [titleLabel as NSView, NSView(), close].forEach(header.addArrangedSubview)

        tools.didCopyEntry = { [weak self] in self?.close() }
        let column = NSStackView.vertical(spacing: 11, alignment: .leading)
        for view in [header as NSView, tools] {
            column.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        content.addSubview(column)
        column.pin(to: content, insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    @objc private func dismiss() { close() }
    override func cancelOperation(_ sender: Any?) { close() }

    override func close() {
        tools.stopUpdates()
        super.close()
    }

    private func positionBelow(_ button: NSStatusBarButton) {
        guard let statusWindow = button.window, let visible = statusWindow.screen?.visibleFrame else {
            centerOnCurrentScreen()
            return
        }
        let anchor = statusWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let x = min(max(anchor.midX - frame.width / 2, visible.minX), max(visible.minX, visible.maxX - frame.width))
        let y = max(visible.minY, min(anchor.minY - 5, visible.maxY) - frame.height)
        setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func centerOnCurrentScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = frame.size
        let origin = NSPoint(x: visible.midX - size.width / 2,
                             y: max(visible.minY, visible.maxY - size.height - 70))
        setFrameOrigin(origin)
    }
}

/// Полноценная вкладка использует те же действия, что и компактная панель.
final class ToolsScreen: ScreenView {
    init() {
        super.init(title: "Инструменты", subtitle: "Приложения, музыка, буфер обмена и управление Mac",
                   symbol: "switch.2", useScaffold: true)
        let content = ToolsContentView(tracksWindow: true)
        content.didCopyEntry = { Monitor.shared.toast("Скопировано в буфер обмена") }
        let minimum = content.heightAnchor.constraint(greaterThanOrEqualToConstant: 320)
        minimum.priority = .defaultHigh
        minimum.isActive = true
        fillsWindowHeight = true
        fitsViewportHeight = true
        addRow(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
}

private final class ToolsContentView: NSView, NSSearchFieldDelegate {
    private let tabs = NSSegmentedControl(labels: ["Приложения", "Буфер", "Система"], trackingMode: .selectOne,
                                          target: nil, action: nil)
    private let pages = NSTabView()
    private let tracksWindow: Bool
    var didCopyEntry: (() -> Void)?
    var selectedTab: Int { max(0, tabs.selectedSegment) }

    private let musicTitle = makeLabel("", font: Theme.text(13, .semibold))
    private let musicDetail = makeLabel("", font: Theme.text(11), color: Theme.textDim)
    private let cover = NSImageView()
    private let emptyCover = NSImage(compatSymbol: "music.note", accessibilityDescription: nil)
    private lazy var previousButton = transportButton("backward.end.fill", "Предыдущий трек", #selector(previousTrack))
    private lazy var playButton = transportButton("play.fill", "Воспроизвести", #selector(togglePlayback))
    private lazy var nextButton = transportButton("forward.end.fill", "Следующий трек", #selector(nextTrack))
    private var nextMusicQuery = Date.distantPast
    private var updateTimer: Timer?

    private let applicationList = NSStackView.vertical(spacing: 5, alignment: .leading)
    private let appStatus = makeLabel("", font: Theme.text(11), color: Theme.textDim)
    private var applications: [pid_t: NSRunningApplication] = [:]
    private var shownAppIDs: [pid_t] = []

    private let awakeLabel = makeLabel("", font: Theme.text(12), color: Theme.textDim)
    private let micLabel = makeLabel("", font: Theme.text(12), color: Theme.textDim)
    private lazy var micButton = makePillButton("Выключить", style: .plain, height: 28,
                                               target: self, action: #selector(toggleMic))
    private let search = NSSearchField()
    private let clipboardList = NSStackView.vertical(spacing: 4, alignment: .leading)
    private var shownEntries: [ClipboardHistory.Entry] = []
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    private static let awakeChoices: [(String, Int)] = [("30 мин", 30), ("1 ч", 60), ("2 ч", 120)]

    init(tracksWindow: Bool = false) {
        self.tracksWindow = tracksWindow
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        tabs.translatesAutoresizingMaskIntoConstraints = false
        tabs.target = self
        tabs.action = #selector(tabChanged)
        tabs.segmentDistribution = .fillEqually
        tabs.setAccessibilityLabel("Раздел инструментов")
        sizeWorkspaceControl(tabs)
        pages.translatesAutoresizingMaskIntoConstraints = false
        pages.tabViewType = .noTabsNoBorder
        addPage(appsPage(), named: "Приложения")
        addPage(clipboardPage(), named: "Буфер")
        addPage(systemPage(), named: "Система")
        selectTab(0)

        let column = NSStackView.vertical(spacing: 11, alignment: .leading)
        let player = musicCard()
        for view in [player, tabs, pages] {
            column.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        addSubview(column)
        column.pin(to: self)
        updateMusic()
        if Monitor.isDemo {
            updateApplications()
            updateClipboard()
            updateSystem()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard tracksWindow else { return }
        if window == nil { stopUpdates() } else { startUpdates() }
    }

    private var isPresented: Bool { window?.isVisible == true }

    private func registerUpdates() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .noraClipboardChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isPresented, self.selectedTab == 1 else { return }
            self.updateClipboard()
        })
        for name in [Notification.Name.noraKeepAwakeChanged, .noraMicMuteChanged] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateSystem()
            })
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isPresented else { return }
                self.updateApplications()
            })
        }
    }

    deinit {
        updateTimer?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }

    private func addPage(_ view: NSView, named title: String) {
        let item = NSTabViewItem(identifier: title)
        item.label = title
        item.view = view
        pages.addTabViewItem(item)
    }

    func selectTab(_ index: Int) {
        tabs.selectedSegment = index
        pages.selectTabViewItem(at: index)
    }

    @objc private func tabChanged() {
        selectTab(selectedTab)
        if selectedTab == 1 { updateClipboard() }
    }

    private func musicCard() -> NSView {
        let panel = makePanel(radius: 12, fill: Theme.cardStrong)
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true
        cover.layer?.cornerRadius = 7
        cover.layer?.cornerCurve = .continuous
        cover.layer?.masksToBounds = true
        cover.layer?.backgroundColor = Theme.card.cgColor
        cover.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: 40),
            cover.heightAnchor.constraint(equalToConstant: 40),
        ])
        let text = NSStackView.vertical(spacing: 2, alignment: .leading)
        for label in [musicTitle, musicDetail] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.addArrangedSubview(label)
            label.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
        }
        text.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        let row = NSStackView.horizontal(spacing: 7)
        row.alignment = .centerY
        [cover as NSView, text, previousButton, playButton, nextButton].forEach(row.addArrangedSubview)
        panel.addSubview(row)
        row.pin(to: panel, insets: NSEdgeInsets(top: 8, left: 9, bottom: 8, right: 9))
        return panel
    }

    private func transportButton(_ symbol: String, _ title: String, _ action: Selector) -> NSButton {
        makeCircleButton(symbol, diameter: 29, title: title, style: .ghost, target: self, action: action)
    }

    private func appsPage() -> NSView {
        let panel = makePanel(radius: 12, fill: Theme.cardStrong)
        let (scroll, _) = makePanelScroll(applicationList, insets: NSEdgeInsets(top: 6, left: 7, bottom: 6, right: 7))
        scroll.setAccessibilityLabel("Запущенные приложения")
        let column = NSStackView.vertical(spacing: 4, alignment: .leading)
        appStatus.isHidden = true
        appStatus.maximumNumberOfLines = 2
        column.addArrangedSubview(scroll)
        column.addArrangedSubview(appStatus)
        for view in [scroll, appStatus] as [NSView] {
            view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 1, left: 1, bottom: 5, right: 1))
        return panel
    }

    private func clipboardPage() -> NSView {
        let panel = makePanel(radius: 12)
        search.placeholderString = "Поиск в буфере обмена"
        search.setAccessibilityLabel("Поиск в буфере обмена")
        search.font = Theme.text(12)
        search.delegate = self
        search.translatesAutoresizingMaskIntoConstraints = false
        let clear = makePillButton("Очистить", style: .ghost, height: 26, target: self, action: #selector(clearClipboard))
        clear.setAccessibilityLabel("Очистить историю буфера обмена")
        clear.isEnabled = !Monitor.isDemo
        let header = NSStackView.horizontal(spacing: 6)
        header.alignment = .centerY
        header.addArrangedSubview(search)
        let send = makePillButton("Норе", symbol: "arrow.up.right", height: 44, target: self, action: #selector(toNora))
        send.setAccessibilityLabel("Открыть в Норе одно из пяти последних копирований")
        header.addArrangedSubview(send)
        header.addArrangedSubview(clear)
        let (scroll, _) = makePanelScroll(clipboardList, insets: NSEdgeInsets(top: 2, left: 2, bottom: 5, right: 2))
        scroll.setAccessibilityLabel("История буфера обмена")
        let column = NSStackView.vertical(spacing: 7, alignment: .leading)
        column.addArrangedSubview(header)
        column.addArrangedSubview(scroll)
        for view in [header, scroll] as [NSView] {
            view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 5, left: 3, bottom: 5, right: 3))
        return panel
    }

    private func systemPage() -> NSView {
        let options = Self.awakeChoices.enumerated().map { index, choice in
            let button = makePillButton(choice.0, style: .plain, height: 28, target: self, action: #selector(awakeFor(_:)))
            button.tag = index
            button.setAccessibilityLabel("Не спать \(choice.0)")
            button.isEnabled = !Monitor.isDemo
            return button
        }
        let stop = makePillButton("Выключить", style: .ghost, height: 28, target: self, action: #selector(awakeOff))
        stop.setAccessibilityLabel("Разрешить Mac переходить в сон")
        stop.isEnabled = !Monitor.isDemo
        let awake = systemCard(title: "Режим без сна", symbol: "sun.max", state: awakeLabel, buttons: options + [stop])
        let mic = systemCard(title: "Микрофон", symbol: "mic", state: micLabel, buttons: [micButton])
        let page = NSView()
        let column = NSStackView.vertical(spacing: 8, alignment: .leading)
        for card in [awake, mic] {
            column.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        page.addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: page.topAnchor),
            column.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            column.bottomAnchor.constraint(lessThanOrEqualTo: page.bottomAnchor),
        ])
        return page
    }

    private func systemCard(title: String, symbol: String, state: NSTextField, buttons: [NSButton]) -> NSView {
        let panel = makePanel(radius: 12, fill: Theme.cardStrong)
        let icon = makeSymbol(symbol, size: 13, color: Theme.accent)
        let name = makeLabel(title, font: Theme.text(12, .semibold))
        let top = NSStackView.horizontal(spacing: 6)
        top.alignment = .centerY
        [icon, name, NSView(), state].forEach(top.addArrangedSubview)
        let bottom = NSStackView.horizontal(spacing: 5)
        bottom.alignment = .centerY
        buttons.forEach(bottom.addArrangedSubview)
        let column = NSStackView.vertical(spacing: 7, alignment: .leading)
        column.addArrangedSubview(top)
        column.addArrangedSubview(bottom)
        top.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 9, left: 11, bottom: 9, right: 11))
        return panel
    }

    func startUpdates() {
        guard !Monitor.isDemo else { return }
        appStatus.isHidden = true
        updateApplications()
        if selectedTab == 1 { updateClipboard() }
        updateSystem()
        updateMusic(queryExternal: true)
        guard updateTimer == nil else { return }
        registerUpdates()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.isPresented else {
                if !self.tracksWindow { self.stopUpdates() }
                return
            }
            self.updateSystem()
            self.updateMusic(queryExternal: true)
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        updateTimer = timer
    }

    func stopUpdates() {
        updateTimer?.invalidate()
        updateTimer = nil
        nextMusicQuery = .distantPast
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
    }

    private func updateMusic(queryExternal: Bool = false) {
        let monitor = Monitor.shared
        let source = monitor.nowPlayingSource
        let available = source != nil && !monitor.trackTitle.isEmpty
        if queryExternal, !Monitor.isDemo, Date() >= nextMusicQuery {
            nextMusicQuery = Date().addingTimeInterval(5)
            if monitor.openedFileName == nil, monitor.remoteTrackPath == nil,
               monitor.externalSource == nil || monitor.isPlaying {
                monitor.refreshNowPlaying()
            }
        }
        let track = available ? monitor.trackTitle : "Музыка не играет"
        if musicTitle.stringValue != track { musicTitle.stringValue = track }
        let detail = available ? [monitor.trackArtist, source ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                               : "Включите трек в Норе, Music или Spotify"
        if musicDetail.stringValue != detail { musicDetail.stringValue = detail }
        let artwork = available ? monitor.trackArtwork : nil
        let image = artwork ?? emptyCover
        if cover.image !== image {
            cover.image = image
            cover.symbolConfiguration = artwork == nil ? NSImage.SymbolConfiguration(pointSize: 16, weight: .medium) : nil
            cover.contentTintColor = artwork == nil ? Theme.accent : nil
        }
        for button in [previousButton, playButton, nextButton] { button.isEnabled = available && !Monitor.isDemo }
        let isPlaying = available && monitor.isPlaying
        let title = isPlaying ? "Пауза" : "Воспроизвести"
        if playButton.toolTip != title {
            playButton.image = NSImage(compatSymbol: isPlaying ? "pause.fill" : "play.fill", accessibilityDescription: nil)
            playButton.toolTip = title
            playButton.setAccessibilityLabel(title)
        }
    }

    private static func applicationName(_ app: NSRunningApplication) -> String {
        app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "Приложение"
    }

    private func updateApplications() {
        if Monitor.isDemo {
            applicationList.addArrangedSubview(makeLabel("Других запущенных приложений нет",
                                                         font: Theme.text(12), color: Theme.textDim))
            return
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && !app.isTerminated && app.processIdentifier != ownPID
                && app.bundleIdentifier != "com.apple.finder"
        }.sorted { left, right in
            let order = Self.applicationName(left).localizedStandardCompare(Self.applicationName(right))
            return order == .orderedSame ? left.processIdentifier < right.processIdentifier : order == .orderedAscending
        }
        let ids = apps.map(\.processIdentifier)
        guard ids != shownAppIDs || applicationList.arrangedSubviews.isEmpty else { return }
        shownAppIDs = ids
        applications = Dictionary(uniqueKeysWithValues: apps.map { ($0.processIdentifier, $0) })
        applicationList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if apps.isEmpty {
            applicationList.addArrangedSubview(makeLabel("Других запущенных приложений нет", font: Theme.text(12), color: Theme.textDim))
        }
        for app in apps {
            let icon = NSImageView()
            icon.image = app.icon ?? NSImage(compatSymbol: "app", accessibilityDescription: nil)
            icon.imageScaling = .scaleProportionallyDown
            icon.setAccessibilityElement(false)
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: 27),
                icon.heightAnchor.constraint(equalToConstant: 27),
            ])
            let name = Self.applicationName(app)
            let label = makeLabel(name, font: Theme.text(12, .medium))
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
            let quit = makePillButton("Завершить", style: .ghost, height: 29, target: self, action: #selector(quitApplication(_:)))
            quit.tag = Int(app.processIdentifier)
            quit.setAccessibilityLabel("Завершить «\(name)»")
            quit.toolTip = "Завершить «\(name)»"
            let row = NSStackView.horizontal(spacing: 8)
            row.alignment = .centerY
            [icon as NSView, label, quit].forEach(row.addArrangedSubview)
            applicationList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: applicationList.widthAnchor).isActive = true
        }
    }

    private func updateClipboard() {
        clipboardList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        shownEntries = Monitor.isDemo ? [] : ClipboardHistory.filtered(search.stringValue)
        guard !shownEntries.isEmpty else {
            let text = search.stringValue.isEmpty ? "История пока пуста" : "Нет совпадений"
            clipboardList.addArrangedSubview(makeLabel(text, font: Theme.text(12), color: Theme.textDim))
            return
        }
        for (index, entry) in shownEntries.enumerated() {
            let excerpt = entry.text.replacingOccurrences(of: "\n", with: " ⏎ ")
            let button = makePillButton(String(excerpt.prefix(90)), style: .plain, height: 28, target: self, action: #selector(useEntry(_:)))
            button.tag = index
            button.alignment = .left
            button.cell?.lineBreakMode = .byTruncatingTail
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            button.setAccessibilityLabel("Скопировать «\(String(excerpt.prefix(90)))»")
            clipboardList.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: clipboardList.widthAnchor).isActive = true
        }
    }

    private func updateSystem() {
        if Monitor.isDemo {
            awakeLabel.stringValue = "выключен"
            micLabel.stringValue = "нет входа"
            micButton.isEnabled = false
            return
        }
        awakeLabel.stringValue = KeepAwake.statusText
        awakeLabel.textColor = KeepAwake.isOn ? Theme.accent : Theme.textMuted
        let available = MicMute.isAvailable
        let muted = available && MicMute.isMuted
        micLabel.stringValue = available ? (muted ? "звук выключен" : "звук включён") : "нет входа"
        micLabel.textColor = muted ? Theme.accent : Theme.textMuted
        micButton.title = muted ? "Включить" : "Выключить"
        micButton.setAccessibilityLabel(muted ? "Включить звук микрофона" : "Выключить звук микрофона")
        micButton.isEnabled = available
    }

    @objc private func previousTrack() { Monitor.shared.previousTrack(); updateMusic() }
    @objc private func togglePlayback() { Monitor.shared.togglePlay(); updateMusic() }
    @objc private func nextTrack() { Monitor.shared.nextTrack(); updateMusic() }

    @objc private func quitApplication(_ sender: NSButton) {
        guard let app = applications[pid_t(sender.tag)], !app.isTerminated else { return }
        let name = Self.applicationName(app)
        appStatus.stringValue = app.terminate() ? "Запрошено завершение «\(name)»" : "Не удалось завершить «\(name)»"
        appStatus.isHidden = false
    }

    @objc private func awakeFor(_ sender: NSButton) {
        guard Self.awakeChoices.indices.contains(sender.tag) else { return }
        KeepAwake.start(minutes: Self.awakeChoices[sender.tag].1)
    }

    @objc private func awakeOff() { KeepAwake.stop() }
    @objc private func toggleMic() { MicMute.toggle() }
    @objc private func toNora() { CapturePanel.shared.recent() }
    @objc private func clearClipboard() { ClipboardHistory.clear() }

    @objc private func useEntry(_ sender: NSButton) {
        guard shownEntries.indices.contains(sender.tag) else { return }
        ClipboardHistory.copy(shownEntries[sender.tag])
        didCopyEntry?()
    }

    func controlTextDidChange(_ notification: Notification) { updateClipboard() }
}
