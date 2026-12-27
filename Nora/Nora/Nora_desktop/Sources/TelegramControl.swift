import AppKit

enum TelegramControl {
    typealias Button = (title: String, command: String)

    static func menu(category: String, page: Int = 0) -> (text: String, rows: [[Button]]) {
        if let menu = TelegramPersonal.menu(category: category, page: page) { return menu }
        if let menu = TelegramMusic.menu(category: category, page: page) { return menu }
        let back: [Button] = [("‹ Главное меню", "/menu")]
        switch category {
        case "music":
            return (musicStatus() + "\n\nГромкость: /volume 40 · Перемотка: /seek 60", [
                [("🎶 Мои плейлисты", "/playlists")],
                [("▶ Включить", "/play"), ("⏸ Пауза", "/pause")],
                [("⏮ Назад", "/previous"), ("⏭ Далее", "/next")],
                [("🔇 Без звука", "/mute"), ("🔊 Со звуком", "/unmute")],
                [("25%", "/volume 25"), ("50%", "/volume 50"), ("75%", "/volume 75")], back,
            ])
        case "mac":
            return ("💻 Управление Mac\n/computer — поручение для окна с подтверждением на Mac.\nСон, перезагрузка и выключение требуют подтверждения. После сна бот будет недоступен до пробуждения Mac.", [
                [("📊 Состояние", "/status"), ("🔒 Заблокировать", "/lock")],
                [("🔋 Батарея", "/battery"), ("🌐 Сеть", "/network")],
                [("🪟 Приложения", "/apps"), ("☕ Не спать 30 мин", "/keepawake 30")],
                [("☕ Разрешить автосон", "/keepawake off")],
                [("🌙 Сон", "/sleep"), ("↻ Перезагрузка", "/restart")],
                [("⏻ Выключить", "/shutdown"), ("☀ Как разбудить", "/wake")],
            ] + wakeRows + [back])
        case "tasks":
            return ("✅ Дела и напоминания\n/todo Купить продукты\n/timer 10 — таймер на 10 минут\n/remind 30 Проверить духовку — напомнить через 30 минут", [
                [("✅ Дела", "/todos"), ("🔔 Напоминания", "/reminders")],
                [("⏱ Таймеры", "/timers"), ("⏰ Будильники", "/alarms")],
                [("＋ Дело", "/input_todo"), ("＋ Таймер", "/input_timer")],
                [("＋ Напоминание", "/input_remind"), ("📅 Календарь", "/calendar")], back,
            ])
        case "todos":
            let items = Monitor.shared.todos.filter { !$0.done }
            let rows: [[Button]] = items.map { [("✓ " + String($0.text.prefix(45)), "/done \($0.id)")] }
            return ("✅ Незавершённые дела · \(items.count)\nНажмите на дело, чтобы завершить его.",
                    pagedRows(rows, category: category, page: page, footer: [[("＋ Дело", "/input_todo")]]))
        case "timers":
            let items = Monitor.shared.timers.filter { !$0.fired && $0.remaining > 0 }
            let rows: [[Button]] = items.map { item in
                [(String(((item.running ? "⏸ " : "▶ ") + item.title).prefix(35)) + " · " + Monitor.clock(item.remaining),
                  "\(item.running ? "/timer_pause" : "/timer_resume") \(item.id)")]
            }
            return ("⏱ Активные таймеры · \(items.count)\nНажмите, чтобы поставить на паузу или продолжить.",
                    pagedRows(rows, category: category, page: page, footer: [[("＋ Таймер", "/input_timer")]]))
        case "scenarios":
            let scenarios = ScenarioStore.all
            let rows: [[Button]] = scenarios.map { [(String($0.name.prefix(48)), "/scenario \($0.id)")] }
            return (scenarios.isEmpty ? "Сценариев пока нет. Создайте их во вкладке «Сценарии» в Норе."
                    : "▶ Сохранённые сценарии\nДоступны сценарии открытия приложений, сайтов и папок. Сценарии с командами запускайте на Mac.\nВсего: \(scenarios.count).", pagedRows(rows, category: category, page: page))
        default:
            return ("Nora · пульт управления\nВыберите раздел или напишите просьбу своими словами. Mac должен быть включён, а Nora — запущена.", [
                [("💻 Компьютер", "/menu_mac"), ("🎵 Музыка", "/menu_music")],
                [("✅ Задачи", "/menu_tasks"), ("▶ Сценарии", "/menu_scenarios")],
                [("📝 Заметки", "/notes"), ("🛒 Покупки", "/shopping")],
                [("⏰ Будильники", "/alarms"), ("📅 Календарь", "/calendar")],
                [("☀ Сегодня", "/brief"), ("📖 Итоги дня", "/day")],
                [("📊 Состояние", "/status"), ("✕ Отменить", "/cancel")],
            ] + wakeRows)
        }
    }

    private static func pagedRows(_ rows: [[Button]], category: String, page: Int, footer: [[Button]] = []) -> [[Button]] {
        let last = max(0, (rows.count - 1) / 8)
        let selected = min(max(0, page), last)
        var result = Array(rows.dropFirst(selected * 8).prefix(8))
        var navigation: [Button] = []
        if selected > 0 { navigation.append(("‹ Назад", "/menu_\(category) \(selected - 1)")) }
        if selected < last { navigation.append(("Далее ›", "/menu_\(category) \(selected + 1)")) }
        if !navigation.isEmpty { result.append(navigation) }
        return result + footer + [[("‹ Главное меню", "/menu")]]
    }

    private static var wakeRows: [[Button]] {
        (TelegramRelaySettings.enabled || TelegramWakeSettings.link == nil) ? [] : [[("☀ Разбудить Mac · relay", "/wake_link")]]
    }

    static func response(command: String) -> String? {
        let parts = command.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard let first = parts.first else { return nil }
        let name = first.lowercased()
        let argument = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let monitor = Monitor.shared
        switch name {
        case "/status":
            let s = monitor.snap
            return "💻 Mac на связи\n\(monitor.hostName) · macOS \(monitor.osVersion)\nРаботает: \(monitor.uptimeText)\n"
                + String(format: "Процессор: %.0f%%\nПамять: %.1f / %.1f ГБ\nСвободно на диске: %.1f ГБ\n", s.cpu_load * 100, s.ram_used_gb, s.ram_total_gb, s.disk_free_gb)
                + "Громкость: \(Int(monitor.volume * 100))%\(monitor.isMuted ? " · без звука" : "")\n\(TelegramComputer.awakeDescription)\n\(musicStatus())"
        case "/play", "/pause", "/next", "/previous":
            guard argument.isEmpty else { return "Команда \(name) не принимает аргументы." }
            guard monitor.nowPlayingSource != nil, !monitor.trackTitle.isEmpty else { return "Сначала выберите музыку в Норе или откройте поддерживаемый плеер на Mac." }
            if name == "/play", !monitor.isPlaying { monitor.togglePlay() }
            if name == "/pause", monitor.isPlaying { monitor.togglePlay() }
            if name == "/next" { monitor.nextTrack() }
            if name == "/previous" { monitor.previousTrack() }
            return name == "/next" || name == "/previous" ? "Команда переключения отправлена плееру.\n/music — обновить состояние." : musicStatus()
        case "/volume":
            guard let value = Int(argument), (0...100).contains(value) else { return "Укажите громкость от 0 до 100: /volume 40" }
            guard monitor.setVolume(Double(value) / 100) else { return "Для текущего аудиоустройства громкость меняется на самом устройстве." }
            monitor.logCommand("Telegram: громкость \(value)%")
            return "Громкость: \(value)%\(monitor.isMuted ? " · звук отключён, включить: /unmute" : "")"
        case "/mute", "/unmute":
            guard argument.isEmpty else { return "Используйте \(name) без аргументов." }
            let muted = name == "/mute"
            guard monitor.setMuted(muted) else { return "Не удалось изменить звук текущего аудиоустройства." }
            monitor.logCommand(muted ? "Telegram: звук выключен" : "Telegram: звук включён")
            return muted ? "Звук выключен." : "Звук включён."
        case "/lock":
            guard argument.isEmpty else { return "Используйте /lock без аргументов." }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", "tell application \"System Events\" to keystroke \"q\" using {control down, command down}"]
            do { try process.run() } catch { return "Не удалось запросить блокировку Mac." }
            monitor.logCommand("Telegram: запрошена блокировка экрана")
            return "Запрошена блокировка экрана. Если она не сработала, проверьте разрешения автоматизации и Универсального доступа для Nora на Mac."
        case "/timer":
            guard let minutes = Int(argument), (1...1440).contains(minutes) else { return "Укажите число минут от 1 до 1440: /timer 10" }
            monitor.addTimer(title: "Telegram · \(minutes) мин", seconds: Double(minutes) * 60)
            return "⏱ Таймер на \(minutes) мин запущен. Список: /timers"
        case "/todo":
            guard validText(argument) else { return "Добавить дело: /todo Купить продукты (до 500 знаков)." }
            monitor.addTodo(argument, due: nil, priority: 1)
            return "✅ Добавлено: \(argument)"
        case "/remind":
            let values = argument.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard values.count == 2, let minutes = Int(values[0]), (1...10080).contains(minutes), validText(String(values[1])) else {
                return "Напоминание: /remind 30 Проверить духовку. Срок: от 1 до 10080 минут, текст до 500 знаков."
            }
            monitor.addReminder(String(values[1]), in: Double(minutes) * 60)
            return "🔔 Напомню через \(minutes) мин: \(values[1])\nДля уведомления в Telegram включите их пересылку в настройках Норы."
        case "/done":
            guard let index = monitor.todos.firstIndex(where: { $0.id == argument }) else { return "Дело не найдено. Обновите список: /todos" }
            guard !monitor.todos[index].done else { return "Это дело уже выполнено." }
            let title = String(monitor.todos[index].text.prefix(160))
            monitor.toggleTodo(index, done: true)
            return "✅ Выполнено: \(title)"
        case "/timer_pause", "/timer_resume":
            guard let index = monitor.timers.firstIndex(where: { $0.id == argument }) else { return "Таймер не найден. Обновите список: /timers" }
            let timer = monitor.timers[index]
            guard !timer.fired, timer.remaining > 0 else { return "Этот таймер уже завершён. Создайте новый: /timer 10" }
            let running = name == "/timer_resume"
            if timer.running != running { monitor.toggleTimer(index) }
            return running ? "▶ Таймер работает." : "⏸ Таймер на паузе."
        case "/todos":
            return list(title: "✅ Незавершённые дела", items: monitor.todos.filter { !$0.done }.map(\.text))
        case "/reminders":
            let format = DateFormatter()
            format.dateFormat = "d MMM, HH:mm"
            return list(title: "🔔 Напоминания · время Mac", items: monitor.reminders.filter { !$0.done }.sorted { $0.due < $1.due }.map { "\(format.string(from: $0.due)) — \($0.text)" })
        case "/timers":
            return list(title: "⏱ Таймеры", items: monitor.timers.map { "\($0.title) · \(Monitor.clock($0.remaining)) · \($0.fired ? "завершён" : ($0.running ? "идёт" : "пауза"))" })
        case "/scenario": return runScenario(id: argument)
        case "/wake":
            if let link = TelegramWakeSettings.link {
                return "☀ Бот пробуждения: \(link.absoluteString)\nОткройте его и нажмите Start или отправьте /wake. Relay должен быть запущен в домашней сети. Пакет Wake-on-LAN не гарантирует запуск после полного выключения."
            }
            return "Когда Mac спит или выключен, запущенная на нём Nora не может получать сообщения. Для /wake нужен отдельный постоянно включённый узел в домашней сети с Wake-on-LAN relay и отдельным ботом. Инструкция: Nora_desktop/Tools/wake_relay/README.md. Пробуждение зависит от модели Mac и настроек сети."
        default: return TelegramPersonal.response(command: command) ?? TelegramMusic.response(command: command) ?? TelegramComputer.response(command: command)
        }
    }

    private static func validText(_ text: String) -> Bool { !text.isEmpty && text.count <= 500 }

    private static func musicStatus() -> String {
        let monitor = Monitor.shared
        guard !monitor.trackTitle.isEmpty else { return "🎵 Сейчас ничего не играет." }
        return "\(monitor.isPlaying ? "▶" : "⏸") \(String(monitor.trackTitle.prefix(160)))\n\(String(monitor.trackArtist.prefix(160)))"
    }

    private static func list(title: String, items: [String]) -> String {
        guard !items.isEmpty else { return title + "\nСписок пуст." }
        let lines = items.prefix(15).enumerated().map { "\($0.offset + 1). \(String($0.element.prefix(160)))" }
        return title + "\n" + lines.joined(separator: "\n") + (items.count > 15 ? "\nЕщё \(items.count - 15) — в Норе на Mac." : "")
    }

    private static func runScenario(id: String) -> String {
        guard let scenario = ScenarioStore.all.first(where: { $0.id == id }) else { return "Сценарий не найден. Обновите список: /scenarios" }
        guard !scenario.steps.isEmpty else { return "В этом сценарии пока нет шагов." }
        guard scenario.steps.count <= 30 else { return "Сценарий содержит больше 30 шагов. Запустите его на Mac." }
        var urls: [URL] = []
        for step in scenario.steps {
            switch step.kind {
            case .command:
                return "Сценарий содержит команды Норы. Запустите его на Mac. Через бота доступны сценарии открытия приложений, сайтов и папок."
            case .site:
                let text = step.target.contains("://") ? step.target : "https://" + step.target
                guard let url = URL(string: text), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                      url.host != nil, url.user == nil, url.password == nil else { return "В сценарии есть неподдерживаемый адрес сайта. Исправьте его на Mac." }
                urls.append(url)
            case .app, .folder:
                let url = URL(fileURLWithPath: (step.target as NSString).expandingTildeInPath).resolvingSymlinksInPath()
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isApplicationKey])
                guard values?.isDirectory == true,
                      step.kind == .folder || values?.isApplication == true else { return "Приложение или папка «\(step.title)» не найдены. Исправьте сценарий на Mac." }
                urls.append(url)
            }
        }
        var opened = 0
        for url in urls { if NSWorkspace.shared.open(url) { opened += 1 } }
        Monitor.shared.logCommand("Telegram: сценарий «\(scenario.name)» · \(opened)/\(urls.count)")
        return "Сценарий «\(String(scenario.name.prefix(120)))»: передано системе \(opened) из \(urls.count) открытий."
    }
}
