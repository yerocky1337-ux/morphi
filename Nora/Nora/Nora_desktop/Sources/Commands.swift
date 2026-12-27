import AppKit

// MARK: - Команда приложения

/// Быстрая команда: открыть приложение, сайт или папку. Команды не включены
/// по умолчанию — человек скачивает (устанавливает) только нужные, чтобы не
/// держать в списке то, чего у него нет (например, Photoshop).
struct AppCommand {
    let id: String
    let symbol: String
    let title: String
    let subtitle: String
    /// URL-схема приложения, адрес сайта или путь к папке (можно «~»).
    let url: String
    /// Имя приложения для запасного поиска в /Applications.
    let appName: String?
    let group: String
}

// MARK: - Состояние «скачанных» команд

/// Какие команды человек добавил. Хранится списком id в UserDefaults.
enum CommandsStore {

    private static let key = "nora_installed_commands"

    static func installedIDs() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func isInstalled(_ id: String) -> Bool {
        installedIDs().contains(id)
    }

    static func install(_ id: String) {
        var list = installedIDs()
        guard !list.contains(id) else { return }
        list.append(id)
        UserDefaults.standard.set(list, forKey: key)
    }

    static func uninstall(_ id: String) {
        let list = installedIDs().filter { $0 != id }
        UserDefaults.standard.set(list, forKey: key)
    }

    static var installedCount: Int { installedIDs().count }

    // MARK: Сайты, которые Нора уже открывала

    private static let learnedKey = "nora_learned_sites"

    /// Сайты не из каталога, которые Нора открывала: адрес сайта → название.
    static var learnedSites: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: learnedKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: learnedKey) }
    }

    /// Сайт из адреса: «https://www.youtube.com/watch?v=…» → «youtube.com». Поиск и пустые адреса — nil.
    /// Чистая функция — для самотеста.
    static func siteHost(_ address: String) -> String? {
        let raw = address.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        guard let url = URL(string: raw.contains("://") ? raw : "https://" + raw),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var host = url.host?.lowercased(), host.contains(".") else { return nil }
        if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
        // Поисковые выдачи — не сайты, которые хочется открывать снова.
        let path = url.path.lowercased()
        if path.contains("search") || path.contains("results") || url.query?.contains("q=") == true { return nil }
        if ["localhost", "127.0.0.1"].contains(host) { return nil }
        return host
    }

    /// Нора открыла сайт — он сам появляется в «Моих командах» (из каталога или новой плиткой).
    static func noteOpened(_ address: String) {
        guard let host = siteHost(address) else { return }
        if let known = CommandsCatalog.all.first(where: { $0.group == CommandsCatalog.sitesGroup
                && siteHost($0.url) == host }) {
            install(known.id)
            return
        }
        var sites = learnedSites
        if sites[host] == nil {
            let name = host.components(separatedBy: ".").dropLast().joined(separator: ".")
            sites[host] = name.prefix(1).uppercased() + name.dropFirst()
            learnedSites = sites
        }
        install("site:" + host)
    }

    /// Нора открыла приложение — если оно есть в каталоге, плитка появляется в «Моих командах».
    static func noteOpenedApp(_ name: String) {
        let clean = name.replacingOccurrences(of: ".app", with: "").lowercased()
        guard let known = CommandsCatalog.all.first(where: { $0.group == CommandsCatalog.appsGroup
                && ($0.appName?.lowercased() == clean || $0.title.lowercased() == clean) }) else { return }
        install(known.id)
    }

    /// Все адреса в тексте (команда терминала, AppleScript, ответ) — отметить как открытые.
    static func noteOpened(in text: String) {
        guard let regex = try? NSRegularExpression(pattern: "https?://[^\\s\"'<>)]+") else { return }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            if let r = Range(match.range, in: text) { noteOpened(String(text[r])) }
        }
    }

    /// Один раз — сайты, которые Нора открывала раньше (по журналу команд).
    static func backfill(from log: [String]) {
        guard !UserDefaults.standard.bool(forKey: "nora_learned_sites_backfilled") else { return }
        UserDefaults.standard.set(true, forKey: "nora_learned_sites_backfilled")
        for entry in log.reversed() {
            if entry.hasPrefix("Голос: открыто ") { noteOpenedApp(String(entry.dropFirst("Голос: открыто ".count))) }
            else if entry.hasPrefix("Голос: открыт ") { noteOpened(String(entry.dropFirst("Голос: открыт ".count))) }
            else { noteOpened(in: entry) }
        }
    }
}

// MARK: - Каталог команд

enum CommandsCatalog {

    static let appsGroup = "Приложения"
    static let sitesGroup = "Веб-сайты"
    static let otherGroup = "Другое"

    /// Полный каталог. Ничего не установлено по умолчанию — ставит пользователь.
    static let all: [AppCommand] = [
        // ─── Приложения ───
        app("safari", "safari", "Safari", "Браузер", "https://apple.com", "Safari"),
        app("chrome", "globe", "Chrome", "Браузер", "googlechrome://", "Google Chrome"),
        app("firefox", "flame", "Firefox", "Браузер", "firefox://", "Firefox"),
        app("telegram", "paperplane", "Telegram", "Мессенджер", "tg://", "Telegram"),
        app("whatsapp", "phone.bubble", "WhatsApp", "Мессенджер", "whatsapp://", "WhatsApp"),
        app("discord", "bubble.left.and.bubble.right", "Discord", "Чат", "discord://", "Discord"),
        app("spotify", "music.note", "Spotify", "Музыка", "spotify://", "Spotify"),
        app("music", "music.note.list", "Music", "Музыка Apple", "music://", "Music"),
        app("mail", "envelope", "Почта", "Письма", "message://", "Mail"),
        app("calendar", "calendar", "Календарь", "События", "calshow://", "Calendar"),
        app("notes", "note.text", "Заметки", "Записи", "notes://", "Notes"),
        app("reminders", "checklist", "Напоминания", "Списки", "x-apple-reminderkit://", "Reminders"),
        app("maps", "map", "Карты", "Навигация", "maps://", "Maps"),
        app("appstore", "bag", "App Store", "Приложения", "macappstore://", "App Store"),
        app("terminal", "terminal", "Терминал", "Утилита", "file:///System/Applications/Utilities/Terminal.app", "Terminal"),
        app("calculator", "plus.forwardslash.minus", "Калькулятор", "Утилита", "file:///System/Applications/Calculator.app", "Calculator"),
        app("finder", "folder", "Finder", "Файлы", "file:///System/Library/CoreServices/Finder.app", "Finder"),
        app("steam", "gamecontroller", "Steam", "Игры", "steam://", "Steam"),
        app("epic", "shield.lefthalf.filled", "Epic Games", "Игры", "com.epicgames.launcher://", "Epic Games Launcher"),
        app("photoshop", "paintbrush.pointed", "Photoshop", "Графика", "photoshop://", "Adobe Photoshop 2024"),
        app("figma", "square.grid.3x3", "Figma", "Дизайн", "figma://", "Figma"),
        app("affinity", "camera.filters", "Affinity Photo", "Графика", "affinityphoto://", "Affinity Photo"),
        app("pixelmator", "photo", "Pixelmator", "Графика", "pixelmator://", "Pixelmator"),
        app("gimp", "wand.and.stars", "GIMP", "Графика", "gimp://", "GIMP"),
        app("blender", "cube", "Blender", "3D", "blender://", "Blender"),
        app("resolve", "film.stack", "DaVinci Resolve", "Видео", "resolve://", "DaVinci Resolve"),
        app("finalcut", "film", "Final Cut Pro", "Видео", "finalcutpro://", "Final Cut Pro"),
        app("logic", "waveform", "Logic Pro", "Звук", "logicpro://", "Logic Pro"),
        app("xcode", "hammer", "Xcode", "Разработка", "xcode://", "Xcode"),
        app("vscode", "chevron.left.forwardslash.chevron.right", "VS Code", "Разработка", "vscode://", "Visual Studio Code"),
        app("sublime", "doc.text", "Sublime Text", "Разработка", "subl://", "Sublime Text"),
        app("iterm", "terminal.fill", "iTerm", "Терминал", "iterm://", "iTerm"),
        app("docker", "shippingbox", "Docker", "Разработка", "docker://", "Docker"),
        app("postman", "paperplane.circle", "Postman", "API", "postman://", "Postman"),
        app("notion", "doc.richtext", "Notion", "Заметки", "notion://", "Notion"),
        app("obsidian", "diamond", "Obsidian", "Заметки", "obsidian://", "Obsidian"),
        app("slack", "number.square", "Slack", "Работа", "slack://", "Slack"),
        app("zoom", "video", "Zoom", "Звонки", "zoommtg://", "zoom.us"),
        app("teams", "person.2.wave.2", "Teams", "Работа", "msteams://", "Microsoft Teams"),

        // ─── Веб-сайты ───
        site("youtube", "play.rectangle", "YouTube", "Видео", "https://youtube.com"),
        site("github", "chevron.left.forwardslash.chevron.right", "GitHub", "Код", "https://github.com"),
        site("yandex", "magnifyingglass", "Яндекс", "Поиск", "https://ya.ru"),
        site("google", "globe", "Google", "Поиск", "https://google.com"),
        site("translate", "character.book.closed", "Переводчик", "Перевод", "https://translate.google.com"),
        site("gmail", "envelope", "Gmail", "Почта", "https://mail.google.com"),
        site("vk", "person.3", "VK", "Соцсеть", "https://vk.com"),
        site("kinopoisk", "film", "Кинопоиск", "Кино", "https://kinopoisk.ru"),
        site("wikipedia", "book", "Википедия", "Справка", "https://ru.wikipedia.org"),
        site("habr", "text.document", "Хабр", "Статьи", "https://habr.com"),
        site("telegramweb", "paperplane", "Telegram Web", "Мессенджер", "https://web.telegram.org"),
        site("spotifyweb", "music.note", "Spotify Web", "Музыка", "https://open.spotify.com"),
        site("yandexmusic", "waveform", "Яндекс.Музыка", "Музыка", "https://music.yandex.ru"),
        site("weather", "cloud.sun", "Погода", "Прогноз", "https://yandex.ru/pogoda"),

        // ─── Другое ───
        other("downloads", "arrow.down.circle", "Загрузки", "Папка", "file://~/Downloads"),
        other("desktop", "desktopcomputer", "Рабочий стол", "Папка", "file://~/Desktop"),
        other("documents", "doc", "Документы", "Папка", "file://~/Documents"),
        other("home", "house", "Домашняя папка", "Папка", "file://~/"),
        other("applications", "square.grid.2x2", "Программы", "Папка", "file:///Applications"),
        other("trash", "trash", "Корзина", "Папка", "file://~/.Trash"),
        other("settings", "gearshape", "Настройки системы", "Система", "x-apple.systempreferences:"),
        other("activity", "waveform.path.ecg", "Монитор активности", "Система", "file:///System/Applications/Utilities/Activity Monitor.app"),
    ]

    private static func app(_ id: String, _ symbol: String, _ title: String,
                            _ subtitle: String, _ url: String, _ appName: String) -> AppCommand {
        AppCommand(id: id, symbol: symbol, title: title, subtitle: subtitle,
                   url: url, appName: appName, group: appsGroup)
    }

    private static func site(_ id: String, _ symbol: String, _ title: String,
                             _ subtitle: String, _ url: String) -> AppCommand {
        AppCommand(id: id, symbol: symbol, title: title, subtitle: subtitle,
                   url: url, appName: nil, group: sitesGroup)
    }

    private static func other(_ id: String, _ symbol: String, _ title: String,
                              _ subtitle: String, _ url: String) -> AppCommand {
        AppCommand(id: id, symbol: symbol, title: title, subtitle: subtitle,
                   url: url, appName: nil, group: otherGroup)
    }

    static func item(_ id: String) -> AppCommand? {
        if let known = all.first(where: { $0.id == id }) { return known }
        // Сайт, который Нора открывала сама: «site:habr.com».
        guard id.hasPrefix("site:") else { return nil }
        let host = String(id.dropFirst(5))
        let title = CommandsStore.learnedSites[host] ?? host
        return AppCommand(id: id, symbol: "globe", title: title, subtitle: host, url: "https://" + host,
                          appName: nil, group: sitesGroup)
    }

    static var installed: [AppCommand] {
        let ids = CommandsStore.installedIDs()
        return ids.compactMap { item($0) }
    }

    /// Открывает команду: схема/сайт, папка или поиск приложения по имени.
    @discardableResult
    static func open(_ command: AppCommand) -> Bool {
        let raw = command.url.replacingOccurrences(of: "~", with: NSHomeDirectory())
        let workspace = NSWorkspace.shared
        var opened = URL(string: raw).map { workspace.open($0) } ?? false
        if !opened, let name = command.appName, let path = workspace.appPath(named: name) {
            opened = workspace.open(URL(fileURLWithPath: path))
        }
        if opened {
            Monitor.shared.logCommand("Открыта команда: " + command.title, title: command.title, launch: .catalog(command.id))
        } else {
            Monitor.shared.toast("«\(command.title)» не найдено на этом Mac")
        }
        return opened
    }

    /// Карточки каталога: у каждой кнопка «Добавить» или «Убрать».
    static func catalogItems() -> [CatalogItem] {
        all.map { command in
            let installed = CommandsStore.isInstalled(command.id)
            return CatalogItem(
                id: command.id,
                symbol: command.symbol,
                title: command.title,
                subtitle: command.subtitle,
                tint: installed ? Theme.good : Theme.accentAlt,
                actionTitle: installed ? "Убрать" : "Добавить",
                active: installed,
                group: command.group,
                action: {
                    if installed {
                        CommandsStore.uninstall(command.id)
                        Monitor.shared.toast("«\(command.title)» убрано из команд")
                    } else {
                        CommandsStore.install(command.id)
                        Monitor.shared.toast("«\(command.title)» добавлено в команды")
                    }
                    NotificationCenter.default.post(name: .noraCatalogChanged, object: nil)
                })
        }
    }
}

// MARK: - Экран «Команды»

/// «Команды» как пульт запуска: слева группы со счётчиками, справа
/// прямоугольные плитки — монограмма или настоящая иконка приложения,
/// название, подпись и ссылка «в мои». Круглых кнопок в углу больше нет.
final class CommandsScreen: ScreenView {

    private static let mine = "mine"
    private static let shortcuts = "launch-shortcuts"
    private static let journal = "action-journal"
    private var selection = CommandsScreen.mine
    private var items: [String: (row: InstrumentRow, title: NSTextField, count: NSTextField)] = [:]
    private let headerTitle = makeLabel("", font: Theme.text(22, .semibold), color: Instrument.ink)
    private let headerNote = makeLabel("", font: Theme.text(12), color: Instrument.inkFaint)
    private let headerCount = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
    private let grid = NSStackView.vertical(spacing: 10, alignment: .leading)
    private let notifications = NotificationSubscriptions()
    private var signature = ""
    private let journalSearch = CenteredSearchField()
    private let journalScope = NSSegmentedControl(labels: ["Недавние", "Закреплённые"], trackingMode: .selectOne,
                                                   target: nil, action: nil)
    private let journalFilters = NSStackView.vertical(spacing: 8, alignment: .leading)
    private var journalPageSize = 30

    init() {
        super.init(title: "Команды", subtitle: "Приложения, сайты и папки, которые открываются щелчком или голосом",
                   symbol: "command")
        useInstrumentHeader()
        let split = NSStackView.horizontal(spacing: 18)
        split.alignment = .top
        let side = buildSide()
        let main = buildMain()
        split.addArrangedSubview(side)
        split.addArrangedSubview(main)
        main.setContentHuggingPriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            side.widthAnchor.constraint(equalToConstant: 236),
            side.heightAnchor.constraint(equalTo: split.heightAnchor),
            main.heightAnchor.constraint(equalTo: split.heightAnchor),
            split.heightAnchor.constraint(greaterThanOrEqualToConstant: 460),
        ])
        fillsWindowHeight = true
        addRow(split)

        // Мгновенно обновляем, когда команду добавили или убрали в окне каталога.
        notifications.observe(.noraCatalogChanged) { [weak self] in
            self?.render()
        }
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let panel = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 2, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 18, left: 12, bottom: 16, right: 12))

        let head = Instrument.sectionHeader("группы")
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(8, after: head)

        func add(_ id: String, _ title: String) {
            let row = InstrumentRow(inset: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
            let label = makeLabel(title, font: Theme.text(13), color: Instrument.inkDim)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let count = makeLabel("", font: Instrument.digits(12), color: Instrument.inkFaint, align: .right)
            count.widthAnchor.constraint(equalToConstant: 26).isActive = true
            row.content.addArrangedSubview(label)
            row.content.addArrangedSubview(count)
            row.onTap = { [weak self] in self?.select(id) }
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            items[id] = (row, label, count)
        }
        add(Self.mine, "Мои команды")
        add(Self.shortcuts, "Ярлыки")
        add(Self.journal, "Журнал действий")

        column.setCustomSpacing(12, after: column.arrangedSubviews.last!)
        let catalog = Instrument.sectionHeader("каталог")
        column.addArrangedSubview(catalog)
        catalog.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(4, after: catalog)
        add(CommandsCatalog.appsGroup, CommandsCatalog.appsGroup)
        add(CommandsCatalog.sitesGroup, CommandsCatalog.sitesGroup)
        add(CommandsCatalog.otherGroup, CommandsCatalog.otherGroup)

        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(flex)

        let hint = NSStackView.vertical(spacing: 4, alignment: .leading)
        hint.addArrangedSubview(Instrument.capsLabel("голосом", color: Instrument.inkFaint, size: 9))
        for line in ["Приложение, сайт или папка —", "голосом: «Нора, открой …»"] {
            let text = makeFlowLabel(line, font: Theme.text(12), color: Instrument.inkFaint, lines: 3)
            hint.addArrangedSubview(text)
            text.widthAnchor.constraint(equalTo: hint.widthAnchor).isActive = true
        }
        column.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return panel
    }

    private func buildMain() -> NSView {
        let panel = Instrument.plateView()
        let content = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, _) = makePanelScroll(content, insets: NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24))
        panel.addSubview(scroll)
        scroll.pin(to: panel)

        let head = NSStackView.horizontal(spacing: 12)
        head.alignment = .firstBaseline
        head.addArrangedSubview(headerTitle)
        headerTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        head.addArrangedSubview(NSView())
        head.addArrangedSubview(headerCount)
        content.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(8, after: head)

        content.addArrangedSubview(headerNote)
        headerNote.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headerNote.lineBreakMode = .byWordWrapping
        headerNote.maximumNumberOfLines = 3
        headerNote.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(22, after: headerNote)

        configurePanelSearch(journalSearch, placeholder: "Поиск по журналу", target: self, action: #selector(journalFilterChanged))
        journalScope.target = self
        journalScope.action = #selector(journalFilterChanged)
        journalScope.selectedSegment = 0
        journalScope.setAccessibilityLabel("Фильтр журнала")
        journalScope.setContentCompressionResistancePriority(.required, for: .horizontal)
        journalFilters.addArrangedSubview(journalSearch)
        journalFilters.addArrangedSubview(journalScope)
        journalSearch.widthAnchor.constraint(equalTo: journalFilters.widthAnchor).isActive = true
        content.addArrangedSubview(journalFilters)
        journalFilters.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(12, after: journalFilters)

        content.addArrangedSubview(grid)
        grid.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let tail = NSView()
        tail.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        content.addArrangedSubview(tail)
        return panel
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if makeSignature() != signature { render() }
    }

    private func makeSignature() -> String {
        if selection == Self.journal { return selection + "|" + String(Monitor.shared.logVersion) }
        return selection + "|" + CommandsStore.installedIDs().joined(separator: ",")
    }

    private func render() {
        signature = makeSignature()
        journalFilters.isHidden = selection != Self.journal
        let installed = CommandsCatalog.installed
        let shortcuts = LaunchShortcutActions.entries
        for (id, tile) in items {
            let on = id == selection
            tile.row.isSelected = on
            tile.title.textColor = on ? Instrument.ink : Instrument.inkDim
            let total: Int
            switch id {
            case Self.mine: total = installed.count
            case Self.shortcuts: total = shortcuts.count
            case Self.journal: total = Monitor.shared.commands.count
            default: total = CommandsCatalog.all.filter { $0.group == id }.count
            }
            tile.count.stringValue = "\(total)"
            tile.count.textColor = on ? Instrument.amber : Instrument.inkFaint
        }

        if selection == Self.journal {
            renderJournal()
            return
        }

        if selection == Self.shortcuts {
            renderShortcuts(shortcuts)
            return
        }

        let shown: [AppCommand]
        if selection == Self.mine {
            shown = installed
            headerTitle.stringValue = "Мои команды"
            headerNote.stringValue = installed.isEmpty
                ? "Пока пусто. Добавьте нужное из каталога слева"
                : "Нажмите на карточку, чтобы открыть. Кнопка убирает её из списка."
        } else {
            shown = CommandsCatalog.all.filter { $0.group == selection }
            headerTitle.stringValue = selection
            headerNote.stringValue = "Добавьте нужные команды, чтобы они появились в вашем списке."
        }
        headerCount.stringValue = "\(shown.count)"

        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if shown.isEmpty {
            let empty = NSStackView.vertical(spacing: 6, alignment: .leading)
            empty.edgeInsets = NSEdgeInsets(top: 10, left: 0, bottom: 0, right: 0)
            empty.addArrangedSubview(Instrument.capsLabel("команд пока нет", color: Instrument.inkDim))
            empty.addArrangedSubview(makeLabel("Выберите «Приложения», «Веб-сайты» или «Другое» слева.",
                                               font: Theme.text(13), color: Instrument.inkFaint))
            grid.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
            return
        }
        let perRow = 2
        for start in stride(from: 0, to: shown.count, by: perRow) {
            let row = NSStackView.horizontal(spacing: 10)
            row.distribution = .fillEqually
            for command in shown[start..<min(start + perRow, shown.count)] {
                row.addArrangedSubview(tile(for: command))
            }
            for _ in 0..<(perRow - row.arrangedSubviews.count) { row.addArrangedSubview(NSView()) }
            grid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
        if let first = grid.arrangedSubviews.first { Motion.reveal(first, rise: 4) }
    }

    static func shortcutCheck() -> Bool {
        let screen = CommandsScreen()
        screen.selection = Self.shortcuts
        screen.render()
        return screen.headerTitle.stringValue == "Ярлыки"
            && screen.grid.arrangedSubviews.contains { $0 is InstrumentButton }
            && LaunchShortcutActions.commandCheck()
    }

    static func actionJournalCheck() -> Bool {
        let screen = CommandsScreen()
        screen.selection = Self.journal
        screen.journalSearch.stringValue = "запись 199"
        screen.render()
        guard screen.headerTitle.stringValue == "Журнал действий", screen.headerCount.stringValue == "1",
              screen.grid.arrangedSubviews.count == 1 else { return false }
        screen.journalScope.selectedSegment = 1
        screen.journalSearch.stringValue = "мой"
        screen.journalFilterChanged()
        guard screen.headerCount.stringValue == "1", let row = screen.grid.arrangedSubviews.first as? NSStackView else {
            return false
        }
        return row.arrangedSubviews.compactMap { $0 as? InstrumentButton }.count == 2
    }

    @objc private func journalFilterChanged() {
        journalPageSize = 30
        render()
    }

    private func renderJournal() {
        let monitor = Monitor.shared
        let query = journalSearch.stringValue
        let pinnedOnly = journalScope.selectedSegment == 1
        let pins = monitor.pinnedCommands
        headerTitle.stringValue = "Журнал действий"
        headerNote.stringValue = "Закрепите действие, чтобы повторить его фразой «Повтори команду» и её названием."
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let count: Int
        if pinnedOnly {
            let results = pins.filter { ActionJournal.matches($0.name, query: query) }
            count = results.count
            for item in results.prefix(journalPageSize) {
                addJournalRow(item.name, detail: nil, launch: item.launch, pin: item, entry: nil)
            }
        } else {
            let results = monitor.commands.filter { entry in
                ActionJournal.matches(entry.text, query: query)
                    || entry.title.map { ActionJournal.matches($0, query: query) } == true
            }
            let pinnedByID = Dictionary(pins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            count = results.count
            for entry in results.prefix(journalPageSize) {
                let date = DateFormatter.localizedString(from: entry.date, dateStyle: .short, timeStyle: .short)
                addJournalRow(entry.text, detail: date, launch: entry.launch, pin: pinnedByID[entry.id], entry: entry)
            }
        }
        headerCount.stringValue = "\(count)"
        if count == 0 {
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (pinnedOnly ? "Закреплённых команд пока нет." : "Новые действия появятся здесь.")
                : "Совпадений нет."
            grid.addArrangedSubview(makeLabel(text, font: Theme.text(13), color: Instrument.inkFaint))
        } else if count > journalPageSize {
            let more = InstrumentButton("Показать ещё", height: 32)
            more.onTap = { [weak self] in
                self?.journalPageSize += 30
                self?.render()
            }
            grid.addArrangedSubview(more)
        }
    }

    private func addJournalRow(_ text: String, detail: String?, launch: JournalLaunch?, pin: PinnedCommand?, entry: CommandEntry?) {
        let row = NSStackView.horizontal(spacing: 8)
        row.alignment = .centerY
        let labels = NSStackView.vertical(spacing: 2, alignment: .leading)
        let title = makeLabel(text, font: Theme.text(13), color: Instrument.ink)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.toolTip = text
        labels.addArrangedSubview(title)
        title.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor).isActive = true
        if let detail { labels.addArrangedSubview(makeLabel(detail, font: Theme.text(11), color: Instrument.inkFaint)) }
        row.addArrangedSubview(labels)
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(space)
        if let launch {
            let repeatButton = InstrumentButton("Повторить", height: 32)
            repeatButton.setAccessibilityLabel("Повторить: " + text)
            repeatButton.onTap = { Monitor.shared.toast(Monitor.shared.repeatCommand(launch)) }
            row.addArrangedSubview(repeatButton)
            let pinButton = InstrumentButton(pin == nil ? "Закрепить" : "Открепить", height: 32)
            pinButton.setAccessibilityLabel((pin == nil ? "Закрепить: " : "Открепить: ") + text)
            pinButton.onTap = { [weak self] in
                if let pin { Monitor.shared.unpinCommand(pin.id) }
                else if let entry { self?.pinJournalEntry(entry) }
                self?.render()
            }
            row.addArrangedSubview(pinButton)
        }
        grid.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
    }

    private func pinJournalEntry(_ entry: CommandEntry) {
        let alert = NSAlert()
        alert.messageText = "Закрепить команду"
        alert.informativeText = "Это имя можно будет произнести после слов «Повтори команду»."
        alert.addButton(withTitle: "Закрепить")
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 310, height: 24))
        input.stringValue = String((entry.title ?? entry.text).prefix(80))
        input.setAccessibilityLabel("Название команды")
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let error = Monitor.shared.pinCommand(entry, named: input.stringValue) { Monitor.shared.toast(error) }
    }

    private func renderShortcuts(_ shortcuts: [LaunchShortcut]) {
        headerTitle.stringValue = "Ярлыки"
        headerNote.stringValue = "Открывайте из поиска или скажите «Открой ярлык» и его название."
        headerCount.stringValue = "\(shortcuts.count)"
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let add = InstrumentButton("Новый ярлык", key: true, height: 32)
        add.onTap = { LaunchShortcutActions.edit() }
        grid.addArrangedSubview(add)

        for shortcut in shortcuts {
            let row = NSStackView.horizontal(spacing: 8)
            let open = InstrumentButton(shortcut.name, height: 32)
            open.onTap = { Monitor.shared.toast(LaunchShortcutActions.open(shortcut.id)) }
            open.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(open)
            let space = NSView()
            space.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(space)
            let edit = InstrumentButton("Изменить", height: 32)
            edit.setAccessibilityLabel("Изменить ярлык " + shortcut.name)
            edit.onTap = { LaunchShortcutActions.edit(shortcut) }
            let remove = InstrumentButton("Убрать", height: 32)
            remove.setAccessibilityLabel("Убрать ярлык " + shortcut.name)
            remove.onTap = { LaunchShortcutActions.remove(shortcut.id) }
            row.addArrangedSubview(edit)
            row.addArrangedSubview(remove)
            grid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
    }

    /// Плитка команды: иконка или монограмма, название, подпись,
    /// и ссылка внизу — добавить в «Мои» или убрать оттуда.
    private func tile(for command: AppCommand) -> NSView {
        let installed = CommandsStore.isInstalled(command.id)
        let tile = InstrumentRow(inset: NSEdgeInsets(top: 14, left: 12, bottom: 14, right: 12))
        let surface = GradientTile(radius: Theme.radiusSmall, colors: [
            Theme.cardStrong.blended(withFraction: 0.08, of: Theme.accent) ?? Theme.cardStrong, Theme.cardStrong,
        ])
        tile.addSubview(surface, positioned: .below, relativeTo: tile.content)
        surface.pin(to: tile)
        tile.layer?.borderWidth = 1
        tile.layer?.borderColor = Theme.accent.withAlphaComponent(installed ? 0.40 : 0.22).cgColor

        let icon: NSView
        if let name = command.appName, let path = NSWorkspace.shared.appPath(named: name) {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            image.image = NSWorkspace.shared.icon(forFile: path)
            image.imageScaling = .scaleProportionallyUpOrDown
            NSLayoutConstraint.activate([
                image.widthAnchor.constraint(equalToConstant: 30),
                image.heightAnchor.constraint(equalToConstant: 30),
            ])
            icon = image
        } else {
            // Монограмма: две первые буквы названия в квадрате прибора.
            let mark = Instrument.plateView(fill: Instrument.well)
            mark.widthAnchor.constraint(equalToConstant: 30).isActive = true
            mark.heightAnchor.constraint(equalToConstant: 30).isActive = true
            let letters = String(command.title.uppercased().prefix(2))
            let label = makeLabel(letters, font: Theme.text(13, .medium),
                                  color: installed ? Instrument.amber : Instrument.inkDim, align: .center)
            mark.addSubview(label)
            label.pin(to: mark)
            icon = mark
        }

        let title = makeLabel(command.title, font: Theme.text(13, .medium),
                              color: Instrument.ink, align: .center)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.lineBreakMode = .byTruncatingTail
        let note = makeLabel(command.subtitle, font: Theme.text(11), color: Instrument.inkFaint, align: .center)
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        note.lineBreakMode = .byTruncatingTail

        let link = InstrumentButton(installed ? "Убрать" : "Добавить", key: !installed, height: 28)
        link.onTap = { [weak self] in self?.toggle(command) }

        let stack = NSStackView.vertical(spacing: 4, alignment: .centerX)
        stack.addArrangedSubview(icon)
        stack.setCustomSpacing(8, after: icon)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(note)
        stack.setCustomSpacing(8, after: note)
        stack.addArrangedSubview(link)
        tile.content.addArrangedSubview(stack)
        // Ширину задаёт плитка, а не длинное название: иначе плитка растягивает ряд.
        stack.widthAnchor.constraint(equalTo: tile.content.widthAnchor).isActive = true
        title.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        note.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        tile.toolTip = "Открыть «\(command.title)»"
        tile.onTap = { CommandsCatalog.open(command) }
        tile.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        return tile
    }

    // MARK: Действия

    func showActionJournal() {
        select(Self.journal)
    }

    private func select(_ id: String) {
        selection = id
        DispatchQueue.main.async { [weak self] in self?.render() }
    }

    private func toggle(_ command: AppCommand) {
        if CommandsStore.isInstalled(command.id) {
            CommandsStore.uninstall(command.id)
            Monitor.shared.toast("«\(command.title)» убрано из команд")
        } else {
            CommandsStore.install(command.id)
            Monitor.shared.toast("«\(command.title)» добавлено в команды")
        }
        render()
    }
}

extension NSWorkspace {
    /// Путь к приложению по имени («Safari», «Telegram»). Замена устаревшему fullPath(forApplication:):
    /// ищем в обычных папках программ, а если не нашли — спрашиваем Spotlight через LaunchServices.
    func appPath(named name: String) -> String? {
        // Плитки «Команд» спрашивают путь при каждой отрисовке — ответ (и «не нашлось») запоминаем.
        if let known = AppPathCache.paths[name] { return known.isEmpty ? nil : known }
        let found = lookUpApp(named: name)
        AppPathCache.paths[name] = found ?? ""
        return found
    }

    private func lookUpApp(named name: String) -> String? {
        let file = name.hasSuffix(".app") ? name : name + ".app"
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                     "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        for root in roots {
            let path = root + "/" + file
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["kMDItemContentType == com.apple.application-bundle && kMDItemFSName == '\(file)'"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").first.map(String.init)
    }
}

private enum AppPathCache {
    static var paths: [String: String] = [:]
}
