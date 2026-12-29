import AppKit
import Carbon.HIToolbox

// MARK: - Значок Норы в строке меню

/// Значок наверху экрана: что играет, кнопки плеера, быстрый вопрос, Волна, таймер сна, Фокус
/// и «Не записывай» — не открывая окно Норы.
final class MenuBarItem: NSObject, NSMenuDelegate {
    static let shared = MenuBarItem()
    private var item: NSStatusItem?

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "nora_menu_bar") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "nora_menu_bar")
            newValue ? shared.install() : shared.remove()
        }
    }

    func start() {
        if Self.enabled { install() }
        NotificationCenter.default.addObserver(self, selector: #selector(updateIcon),
            name: Monitor.playbackDidUpdate, object: nil)
    }

    @objc private func updateIcon() {
        guard let button = item?.button else { return }
        let m = Monitor.shared
        let activeTimer = m.timers.first(where: { $0.running })
        let snapshot = MenuBarSnapshot(
            isLocked: AppLock.shared.isLocked,
            isListening: m.isListening || m.isComposerDictating,
            isMicMuted: MicMute.isAvailable && MicMute.isMuted,
            isThinking: m.agentRunning,
            isQuietMode: m.quietMode,
            activeTimerRemainingSeconds: activeTimer.map { max(0, Int($0.remaining.rounded(.up))) },
            activeTimerLabel: activeTimer?.title,
            modelProviderName: "",
            modelName: "",
            modelReady: true
        )
        let presentation = MenuBarStatusFormatter.present(snapshot)
        button.title = presentation.compactTitle
        guard button.toolTip != presentation.toolTip else { return }
        button.image = NSImage(compatSymbol: presentation.symbolName, accessibilityDescription: presentation.toolTip)
        button.toolTip = presentation.toolTip
    }

    private func install() {
        guard item == nil else { return }
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(compatSymbol: "sparkles", accessibilityDescription: "Нора")
        status.button?.toolTip = "Нора"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        item = status
    }

    private func remove() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    /// Меню собирается при каждом открытии — всегда со свежим треком и состояниями.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        handlers.removeAll()
        if AppLock.shared.isLocked {
            menu.addItem(entry("Открыть Нору", "lock") { NSApp.activate(ignoringOtherApps: true) })
            return
        }
        menu.addItem(entry("Быстрый ввод…", "square.and.pencil") { DispatchQueue.main.async { CapturePanel.shared.present() } })
        menu.addItem(entry("Текст с экрана…", "text.viewfinder") { DispatchQueue.main.async { CapturePanel.shared.capture() } })
        menu.addItem(entry("Последние копирования…", "doc.on.clipboard") { DispatchQueue.main.async { CapturePanel.shared.recent() } })
        let quiet = entry("Не беспокоить", "moon") { Monitor.shared.setQuietMode(!Monitor.shared.quietMode) }
        quiet.state = Monitor.shared.quietMode ? .on : .off
        menu.addItem(quiet)
        if MicMute.isAvailable {
            menu.addItem(entry(MicMute.isMuted ? "Включить микрофон Mac" : "Выключить микрофон Mac", "mic.slash") { MicMute.toggle() })
        }
        menu.addItem(entry("Инструменты Норы…", "wrench.and.screwdriver") { [weak self] in
            if let button = self?.item?.button { ToolsPanel.toggle(anchoredTo: button) }
            else { ToolsPanel.show() }
        })
        menu.addItem(.separator())
        let monitor = Monitor.shared
        let playing = monitor.nowPlayingSource != nil && !monitor.trackTitle.isEmpty
        let title = NSMenuItem(title: playing ? "♪ \(monitor.trackTitle) — \(monitor.trackArtist)" : "Ничего не играет",
                               action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        if playing {
            menu.addItem(entry(monitor.isPlaying ? "Пауза" : "Играть", monitor.isPlaying ? "pause.fill" : "play.fill") { monitor.togglePlay() })
            menu.addItem(entry("Дальше", "forward.fill") { monitor.nextTrack() })
            menu.addItem(entry("Назад", "backward.fill") { monitor.previousTrack() })
        }
        menu.addItem(entry("Волна", "water.waves") { monitor.toast(monitor.startWave()) })
        let sleep = NSMenuItem(title: monitor.sleepTimerLeft.map { "Таймер сна: \($0)" } ?? "Таймер сна", action: nil, keyEquivalent: "")
        sleep.image = NSImage(compatSymbol: "moon.zzz", accessibilityDescription: nil)
        let sleepMenu = NSMenu()
        for minutes in [15, 30, 60] { sleepMenu.addItem(entry("Через \(minutes) мин", nil) { monitor.setSleepTimer(minutes: minutes) }) }
        sleepMenu.addItem(entry("Когда закончится трек", nil) { monitor.setSleepTimer(minutes: 0) })
        if monitor.sleepTimerActive { sleepMenu.addItem(entry("Выключить", nil) { monitor.setSleepTimer(minutes: nil) }) }
        sleep.submenu = sleepMenu
        menu.addItem(sleep)
        menu.addItem(.separator())
        menu.addItem(entry("Спросить Нору…", "sparkles") { QuickNora.show() })
        if FocusMode.isOn {
            menu.addItem(entry("Остановить фокус (\(FocusMode.left ?? ""))", "stop.fill") { FocusMode.stop() })
        } else {
            menu.addItem(entry("Фокус 25 минут", "timer") { FocusMode.start(minutes: 25) })
        }
        let incognito = entry("Не записывай", "eye.slash") { Incognito.set(!Incognito.isOn) }
        incognito.state = Incognito.isOn ? .on : .off
        menu.addItem(incognito)
        let mixes = NSMenuItem(title: "Музыка по настроению", action: nil, keyEquivalent: "")
        let list = NSMenu()
        for mood in DailyPlan.Mood.allCases {
            list.addItem(entry(mood.rawValue, "music.note") { monitor.playMood(mood) })
        }
        mixes.submenu = list
        menu.addItem(mixes)
        menu.addItem(entry("Сервер умного дома…", "house") {
            DispatchQueue.main.async { HomeSetup.shared.present() }
        })
        let automation = NSMenuItem(title: "Напоминания и условия", action: nil, keyEquivalent: "")
        automation.submenu = DeskRules.shared.menu()
        menu.addItem(automation)
        let phone = NSMenuItem(title: "На телефон", action: nil, keyEquivalent: "")
        phone.image = NSImage(compatSymbol: "qrcode", accessibilityDescription: nil)
        let cards = NSMenu()
        cards.addItem(entry("Осталось купить", "cart") {
            PhoneCard.shared.show("Покупки · QR-код", Monitor.shared.shopping.filter { !$0.done }.map(\.name).joined(separator: "\n"))
        })
        cards.addItem(entry("Ближайшие напоминания", "bell") {
            let items = Monitor.shared.reminders.filter { !$0.done }.sorted { $0.due < $1.due }.prefix(8)
            PhoneCard.shared.show("Напоминания · QR-код", items.map {
                $0.due.formatted(date: .abbreviated, time: .shortened) + " · " + $0.text
            }.joined(separator: "\n"))
        })
        phone.submenu = cards
        menu.addItem(phone)
        menu.addItem(entry("Папки для поиска…", "folder") { DispatchQueue.main.async { FolderContents.choose() } })
        menu.addItem(entry("Привычки за неделю", "checkmark.circle") { DailyRoutine.showHabits() })
        menu.addItem(entry("История дня", "book") { DayStory.show() })
        menu.addItem(.separator())
        menu.addItem(entry("Открыть Нору", "macwindow") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.identifier == NoraWindowController.workspaceWindowIdentifier }?.makeKeyAndOrderFront(nil)
        })
    }

    private var handlers: [Handler] = []

    private func entry(_ title: String, _ symbol: String?, _ action: @escaping () -> Void) -> NSMenuItem {
        let handler = Handler(action)
        handlers.append(handler)
        let item = NSMenuItem(title: title, action: #selector(Handler.fire), keyEquivalent: "")
        item.target = handler
        if let symbol { item.image = NSImage(compatSymbol: symbol, accessibilityDescription: nil) }
        return item
    }

    private final class Handler: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func fire() { action() }
    }
}

// MARK: - Свои сочетания клавиш

/// Действия на сочетаниях клавиш из любой программы: плеер, Волна, без звука, Фокус.
/// Сочетания — через Carbon RegisterEventHotKey: разрешение «Универсальный доступ» не нужно.
enum Hotkeys {
    struct Combo { let title: String; let key: UInt32; let modifiers: UInt32 }

    static let combos: [Combo] = {
        let mods = UInt32(controlKey | optionKey)
        return [
            Combo(title: "⌃⌥ Пробел", key: UInt32(kVK_Space), modifiers: mods),
            Combo(title: "⌃⌥ →", key: UInt32(kVK_RightArrow), modifiers: mods),
            Combo(title: "⌃⌥ ←", key: UInt32(kVK_LeftArrow), modifiers: mods),
            Combo(title: "⌃⌥ ↑", key: UInt32(kVK_UpArrow), modifiers: mods),
            Combo(title: "⌃⌥ ↓", key: UInt32(kVK_DownArrow), modifiers: mods),
            Combo(title: "⌃⌥ W", key: UInt32(kVK_ANSI_W), modifiers: mods),
            Combo(title: "⌃⌥ M", key: UInt32(kVK_ANSI_M), modifiers: mods),
            Combo(title: "⌃⌥ F", key: UInt32(kVK_ANSI_F), modifiers: mods),
            Combo(title: "⌃⌥ S", key: UInt32(kVK_ANSI_S), modifiers: mods),
            Combo(title: "⌃⌥ H", key: UInt32(kVK_ANSI_H), modifiers: mods),
            Combo(title: "⌃⌥ N", key: UInt32(kVK_ANSI_N), modifiers: mods),
            Combo(title: "⌃⌥ T", key: UInt32(kVK_ANSI_T), modifiers: mods),
            Combo(title: "⌃⌥ R", key: UInt32(kVK_ANSI_R), modifiers: mods),
            Combo(title: "⌃⌥ V", key: UInt32(kVK_ANSI_V), modifiers: mods),
        ]
    }()

    enum Action: String, CaseIterable {
        case playPause, next, previous, volumeUp, volumeDown, wave, mute, focus, screenshot, history, capture, selection, recognize, clipboard, scenario, dictation

        var title: String {
            switch self {
            case .playPause: return "Пауза / играть"
            case .next: return "Следующий трек"
            case .previous: return "Предыдущий трек"
            case .volumeUp: return "Громче"
            case .volumeDown: return "Тише"
            case .wave: return "Волна"
            case .mute: return "Без звука"
            case .focus: return "Фокус 25 минут / стоп"
            case .screenshot: return "Скриншот"
            case .history: return "История дня"
            case .capture: return "Быстрый ввод"
            case .selection: return "Действия с выделением"
            case .recognize: return "Текст с экрана"
            case .clipboard: return "Последние копирования"
            case .scenario: return "Выбор сценария"
            case .dictation: return "Диктовка в активное приложение"
            }
        }

        /// Подборка по умолчанию: стрелки — плеер, буквы — по первой букве действия.
        var defaultCombo: Int? {
            switch self {
            case .playPause: return 0
            case .next: return 1
            case .previous: return 2
            case .volumeUp: return 3
            case .volumeDown: return 4
            case .wave: return 5
            case .mute: return 6
            case .focus: return 7
            case .screenshot: return 8
            case .history: return 9
            case .capture: return 10
            case .selection: return 11
            case .recognize: return 12
            case .clipboard: return 13
            case .scenario: return nil
            case .dictation: return nil
            }
        }

        func run() {
            let monitor = Monitor.shared
            switch self {
            case .playPause: monitor.togglePlay()
            case .next: monitor.nextTrack()
            case .previous: monitor.previousTrack()
            case .volumeUp: monitor.setVolume(min(1, monitor.volume + 0.1))
            case .volumeDown: monitor.setVolume(max(0, monitor.volume - 0.1))
            case .wave: monitor.toast(monitor.startWave())
            case .mute: monitor.setMuted(!monitor.isMuted)
            case .focus: FocusMode.isOn ? FocusMode.stop() : FocusMode.start(minutes: 25)
            case .screenshot: monitor.handleTranscript("сделай скриншот")
            case .history: DayStory.show()
            case .capture: DispatchQueue.main.async { CapturePanel.shared.present() }
            case .selection: DispatchQueue.main.async { CapturePanel.shared.selected() }
            case .recognize: DispatchQueue.main.async { CapturePanel.shared.capture() }
            case .scenario: DispatchQueue.main.async { DeskRules.shared.pick() }
            case .clipboard: DispatchQueue.main.async { CapturePanel.shared.recent() }
            case .dictation:
                DispatchQueue.main.async {
                    guard DictationSettingsStore.current.enabled else { return }
                    DictationOverlayController.shared.presentRecording()
                }
            }
        }
    }

    private static let key = "nora_hotkeys"

    /// Какое сочетание у действия; nil — выключено.
    static func combo(for action: Action) -> Int? {
        let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        if let value = saved[action.rawValue] { return value < 0 ? nil : value }
        // По умолчанию выключены: ⌃⌥ со стрелками часто заняты другими программами (например, окнами).
        return nil
    }

    /// Включить готовую подборку ⌃⌥ для всех действий.
    static func applyDefaults() {
        var saved: [String: Int] = [:]
        for action in Action.allCases { saved[action.rawValue] = action.defaultCombo ?? -1 }
        UserDefaults.standard.set(saved, forKey: key)
        register()
    }

    static func set(_ combo: Int?, for action: Action) {
        var saved = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        // Одно сочетание — одно действие: у прежнего владельца оно снимается.
        if let combo {
            for other in Action.allCases where other != action && self.combo(for: other) == combo { saved[other.rawValue] = -1 }
        }
        saved[action.rawValue] = combo ?? -1
        UserDefaults.standard.set(saved, forKey: key)
        register()
    }

    private static var refs: [EventHotKeyRef] = []

    static func register() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        QuickNora.installHandler()
        for (index, action) in Action.allCases.enumerated() {
            guard let comboIndex = combo(for: action), combos.indices.contains(comboIndex) else { continue }
            let combo = combos[comboIndex]
            var ref: EventHotKeyRef?
            // id 1 — быстрый вызов Норы; действия — с 100.
            let id = EventHotKeyID(signature: OSType(0x4E4F5241), id: UInt32(100 + index))
            if RegisterEventHotKey(combo.key, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref)
            }
        }
    }

    static func fire(id: UInt32) {
        let index = Int(id) - 100
        guard Action.allCases.indices.contains(index) else { return }
        Action.allCases[index].run()
    }
}

// MARK: - Реакции аватара

/// События, на которые аватар отзывается: пришло сообщение, вы вернулись к Mac, поздний вечер.
enum PetReaction: String {
    case message, welcomeBack, lateNight

    var symbol: String {
        switch self {
        case .message: return "✉︎"
        case .welcomeBack: return "♥"
        case .lateNight: return "☾"
        }
    }

    var lines: [String] {
        switch self {
        case .message: return ["Тебе пришло сообщение в Telegram!", "Новое сообщение, посмотри!", "Тук-тук, тебе написали"]
        case .welcomeBack: return ["С возвращением!", "О, ты вернулся! Я скучала", "Привет снова!"]
        case .lateNight: return ["Уже поздно… *зевает*", "Может, пора спать? Я уже засыпаю", "Глаза слипаются… Спокойной ночи скоро?"]
        }
    }

    static func post(_ reaction: PetReaction) {
        NotificationCenter.default.post(name: .noraPetReaction, object: reaction.rawValue)
    }

    /// Следить за событиями системы: пробуждение экрана и поздний час.
    static func startWatching() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { post(.welcomeBack) }
        }
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            let now = Date()
            let hour = Calendar.current.component(.hour, from: now)
            let day = ListeningStats.dayKey(now)
            guard hour >= 23 || hour < 2, UserDefaults.standard.string(forKey: "nora_yawned") != day else { return }
            UserDefaults.standard.set(day, forKey: "nora_yawned")
            post(.lateNight)
        }
    }
}

// MARK: - Отчёт об ошибках

/// Если Нора закрылась не сама (сбой), при следующем запуске она предложит сохранить отчёт:
/// только номера версий и коды сбоев.
enum CrashReport {
    private static var marker: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Nora/running")
    }

    /// При запуске: был ли прошлый запуск закрыт с ошибкой — и отметить, что Нора работает.
    static func checkOnLaunch() {
        let crashed = FileManager.default.fileExists(atPath: marker.path)
        try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Changelog.currentVersion.write(to: marker, atomically: true, encoding: .utf8)
        NSSetUncaughtExceptionHandler { _ in
            try? Data("NORA-02".utf8).write(to: CrashReport.lastException, options: .atomic)
        }
        guard crashed, let report = latestSystemReport(), Date().timeIntervalSince(report.date) < 3 * 86400 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { offer(systemReport: report.url) }
    }

    /// Нормальный выход — отметку снимаем.
    static func markCleanExit() { try? FileManager.default.removeItem(at: marker) }

    fileprivate static var lastException: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Nora/last-exception.txt")
    }

    /// Свежий системный отчёт о сбое Норы.
    static func latestSystemReport() -> (url: URL, date: Date)? {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("NoraDesktop") }
            .compactMap { url in (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (url, $0) } }
            .max { $0.1 < $1.1 }
    }

    static func text(systemReport: URL?) -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return SafeDiagnostics.report(version: Changelog.currentVersion,
            os: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)",
            previousCrash: systemReport != nil, exception: FileManager.default.fileExists(atPath: lastException.path),
            notesError: Monitor.shared.noteSaveError != nil, mediaError: Monitor.shared.weatherError != nil)
    }

    static func saveAnonymous() {
        let data = text(systemReport: latestSystemReport()?.url)
        let preview = NSAlert()
        preview.messageText = "Диагностика Норы"
        preview.informativeText = data + "\n\nНора сохранит только показанные строки на этом Mac."
        preview.addButton(withTitle: "Сохранить…")
        preview.addButton(withTitle: "Отмена")
        guard preview.runModal() == .alertFirstButtonReturn else { return }
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = "Nora-Diagnostics.txt"
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do { try data.write(to: url, atomically: true, encoding: .utf8) }
        catch { Monitor.shared.toast("Не удалось сохранить отчёт.") }
    }

    private static func offer(systemReport: URL) {
        let alert = NSAlert()
        alert.messageText = "Нора в прошлый раз закрылась с ошибкой"
        alert.informativeText = "Сохранить на Рабочий стол номера версий Норы и macOS и коды ошибок? Отправка отчёта не выполняется."
        alert.addButton(withTitle: "Сохранить отчёт")
        alert.addButton(withTitle: "Не нужно")
        guard alert.runModal() == .alertFirstButtonReturn,
              let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH-mm"
        let url = desktop.appendingPathComponent("Отчёт Норы \(f.string(from: Date())).txt")
        do {
            try text(systemReport: systemReport).write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: lastException)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            Monitor.shared.toast("Не получилось сохранить отчёт: \(error.localizedDescription)")
        }
    }
}

extension ProcessInfo {
    /// «MacBookAir10,1» — модель Mac для отчёта.
    var machineHardwareName: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
    }
}

extension Notification.Name {
    static let noraPetReaction = Notification.Name("noraPetReaction")
}
