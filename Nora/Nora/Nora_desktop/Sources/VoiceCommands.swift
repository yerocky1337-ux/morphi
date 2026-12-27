import AppKit

// MARK: - Голосовые команды для компьютера

/// Что Нора поняла из фразы: действие на этом Mac.
enum VoiceIntent: Equatable {
    case openBrowser
    case openURL(String)
    case webSearch(String)
    case youtubeSearch(String)
    case finderSearch(String)
    case openFolder(String)
    case openApp(String)
    case quitApp(String)
    case openMusic(VoiceCommands.MusicDestination?)
    case musicPlay, musicPause, musicNext, musicPrevious
    case volumeUp, volumeDown, mute, setVolume(Int)
    case screenshot
}

/// Разбор фразы отделён от исполнения: так его можно проверить в самотесте,
/// не открывая ни браузер, ни Finder.
enum VoiceCommands {

    enum CommandInput: String, CaseIterable {
        case voice, text

        var title: String {
            switch self {
            case .voice: return "Голосом"
            case .text: return "Текстом"
            }
        }

        private var musicPreferenceKey: String { "nora_music_open_destination_" + rawValue }

        func musicDestination(in defaults: UserDefaults = .standard) -> MusicDestination {
            let stored = defaults.string(forKey: musicPreferenceKey).flatMap(MusicDestination.init(rawValue:))
            return stored ?? (self == .voice ? .apple : .nora)
        }

        func setMusicDestination(_ destination: MusicDestination, in defaults: UserDefaults = .standard) {
            defaults.set(destination.rawValue, forKey: musicPreferenceKey)
        }
    }

    enum MusicDestination: String, CaseIterable {
        case nora, yandex, apple

        var title: String {
            switch self {
            case .nora: return "Музыка в Норе"
            case .yandex: return "Яндекс Музыка"
            case .apple: return "Apple Music"
            }
        }

        static func resolve(_ requested: Self?, input: CommandInput?, defaults: UserDefaults = .standard) -> Self {
            requested ?? input?.musicDestination(in: defaults) ?? .apple
        }
    }

    enum GuideGroup: String, CaseIterable {
        case apps = "Приложения и сайты"
        case search = "Поиск"
        case music = "Музыка и звук"
        case mac = "Управление Mac"
    }

    struct GuideExample {
        let group: GuideGroup
        let phrase: String
        let intent: VoiceIntent
    }

    private static let exactRules: [(group: GuideGroup, phrases: [String], intent: VoiceIntent)] = [
        (.music, ["включи музыку", "продолжи", "продолжи музыку", "играй", "возобнови",
                  "играй музыку", "поставь музыку"], .musicPlay),
        (.music, ["пауза", "поставь на паузу", "останови музыку", "стоп музыка",
                  "выключи музыку", "останови", "поставь музыку на паузу"], .musicPause),
        (.music, ["следующий трек", "дальше", "следующий", "следующая песня", "переключи трек",
                  "переключи песню", "другую песню"], .musicNext),
        (.music, ["предыдущий трек", "предыдущий", "предыдущая песня", "верни трек",
                  "прошлый трек"], .musicPrevious),
        (.music, ["громче", "сделай громче", "прибавь звук", "прибавь громкость",
                  "увеличь громкость"], .volumeUp),
        (.music, ["тише", "сделай тише", "убавь звук", "убавь громкость", "уменьши громкость"], .volumeDown),
        (.music, ["выключи звук", "без звука", "отключи звук"], .mute),
        (.mac, ["сделай скриншот", "скриншот", "сними экран", "сделай снимок экрана", "снимок экрана"], .screenshot),
    ]

    private static let youtubeNames = ["ютубе", "ютьюбе", "ютуб", "youtube"]
    private static let youtubeVerbs = youtubeNames.flatMap { name in
        ["найди на \(name)", "поищи на \(name)", "включи на \(name)", "найди в \(name)", "поищи в \(name)"]
    }
    private static let youtubeTails = youtubeNames.flatMap { [" на \($0)", " в \($0)"] }
    private static let volumeVerbs = ["громкость на", "громкость", "поставь громкость на", "сделай громкость"]

    private static let siteVerbs = ["открой сайт", "зайди на сайт", "перейди на сайт", "открой страницу",
                                    "зайди на", "перейди на", "зайди в", "открой в браузере"]
    private static let openVerbs = ["открой", "запусти", "открой приложение", "запусти приложение"]
    private static let explicitAddress = try? NSRegularExpression(pattern: #"https?://[^\s«»"<>]+"#, options: .caseInsensitive)
    private static let musicNames: Set<String> = ["музыка", "музыку"]
    private static let noraMusicNames: Set<String> = ["музыка норы", "музыку норы", "музыка в норе", "музыку в норе",
                                                       "музыку внутри норы", "раздел музыки в норе"]
    private static let yandexMusicNames: Set<String> = ["яндекс музыка", "яндекс музыку", "яндекс.музыка", "яндекс.музыку",
                                                         "yandex music", "музыку яндекса", "музыку в яндексе",
                                                         "музыку в яндекс музыке", "музыку в яндекс.музыке"]
    private static let appleMusicNames: Set<String> = ["apple music", "эпл мьюзик", "эпл музыку", "музыку в apple music"]
    static let yandexMusicWebsite = URL(string: "https://music.yandex.ru/")!

    private static func literalAddress(in raw: String) -> String? {
        guard let match = explicitAddress?.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let range = Range(match.range, in: raw),
              (siteVerbs + openVerbs).contains(normalize(String(raw[..<range.lowerBound]))),
              raw[range.upperBound...].allSatisfy({ $0.isWhitespace || "»\"!?….".contains($0) }),
              let url = URL(string: String(raw[range])), url.host?.isEmpty == false else { return nil }
        return url.absoluteString
    }

    static let guideExamples: [GuideExample] = {
        let templates: [GuideExample] = [
            .init(group: .apps, phrase: "Открой браузер", intent: .openBrowser),
            .init(group: .apps, phrase: "Открой калькулятор", intent: .openApp("калькулятор")),
            .init(group: .apps, phrase: "Закрой калькулятор", intent: .quitApp("калькулятор")),
            .init(group: .apps, phrase: "Открой рабочий стол", intent: .openFolder("~/Desktop")),
            .init(group: .apps, phrase: "Открой YouTube", intent: .openURL("https://www.youtube.com")),
            .init(group: .search, phrase: "Найди файл отчёт", intent: .finderSearch("отчет")),
            .init(group: .search, phrase: "Найди в интернете рецепт блинов", intent: .webSearch("рецепт блинов")),
            .init(group: .search, phrase: "Найди на YouTube обзор Mac", intent: .youtubeSearch("обзор mac")),
            .init(group: .music, phrase: "Открой музыку", intent: .openMusic(nil)),
            .init(group: .music, phrase: "Открой Яндекс Музыку", intent: .openMusic(.yandex)),
            .init(group: .music, phrase: volumeVerbs[0].prefix(1).uppercased() + volumeVerbs[0].dropFirst() + " 30 процентов", intent: .setVolume(30)),
        ]
        let fixed = exactRules.compactMap { rule -> GuideExample? in
            guard let phrase = rule.phrases.first else { return nil }
            return GuideExample(group: rule.group, phrase: phrase.prefix(1).uppercased() + phrase.dropFirst(), intent: rule.intent)
        }
        return GuideGroup.allCases.flatMap { group in
            (fixed + templates).filter { $0.group == group }
        }
    }()

    /// Убирает обращение, вежливые слова и знаки: «Нора, открой, пожалуйста, ютуб!» → «открой ютуб».
    static func normalize(_ raw: String) -> String {
        var text = raw.lowercased().replacingOccurrences(of: "ё", with: "е")
        for mark in [",", "!", "?", "«", "»", "\"", ";", ":"] {
            text = text.replacingOccurrences(of: mark, with: " ")
        }
        // Распознавание диктует адреса словами: «ютуб точка ком».
        text = text.replacingOccurrences(of: " точка ", with: ".")
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        while let first = words.first, ["нора", "норочка", "эй", "слушай"].contains(first) {
            words.removeFirst()
        }
        words.removeAll { ["пожалуйста", "можешь", "можно", "плиз"].contains($0) }
        if let first = words.first, first.hasSuffix("-ка"), first.count > 3 {
            words[0] = String(first.dropLast(3))
        }
        var result = words.joined(separator: " ")
        while result.hasSuffix(".") { result.removeLast() }
        return result.trimmingCharacters(in: .whitespaces)
    }

    static func parse(_ raw: String) -> VoiceIntent? {
        if let address = literalAddress(in: raw) { return .openURL(address) }
        let text = normalize(raw)
        guard !text.isEmpty else { return nil }

        /// Остаток фразы после глагола. Длинные глаголы проверяем первыми:
        /// «открой сайт» раньше «открой».
        func rest(after verbs: [String]) -> (verb: String, rest: String)? {
            for verb in verbs.sorted(by: { $0.count > $1.count }) where text.hasPrefix(verb + " ") {
                let value = String(text.dropFirst(verb.count + 1)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { return (verb, value) }
            }
            return nil
        }

        if let rule = exactRules.first(where: { $0.phrases.contains(text) }) {
            return rule.intent
        }
        if let value = rest(after: volumeVerbs)?.rest {
            let words = value.split(whereSeparator: \.isWhitespace)
            let units: Set<Substring> = ["%", "процент", "процента", "процентов"]
            guard let first = words.first,
                  words.count == 1 || (words.count == 2 && units.contains(words[1])),
                  let number = Int(first.hasSuffix("%") ? first.dropLast() : first) else { return nil }
            return .setVolume(min(100, max(0, number)))
        }
        // ─── Поиск в Finder ───
        let finderVerbs = ["найди в finder", "найди в файндере", "найди в файндер",
                           "поищи в finder", "поищи в файндере", "найди на компьютере",
                           "поищи на компьютере", "найди на маке", "найди файл", "найди файлы",
                           "найди документ", "найди папку", "поищи файл", "где файл", "где лежит"]
        if let found = rest(after: finderVerbs) { return .finderSearch(found.rest) }
        for tail in [" в finder", " в файндере", " на компьютере", " на маке"] where text.hasSuffix(tail) {
            if let found = rest(after: ["найди", "поищи"]) {
                let query = String(found.rest.dropLast(tail.count)).trimmingCharacters(in: .whitespaces)
                if !query.isEmpty { return .finderSearch(query) }
            }
        }

        // ─── Поиск на YouTube ───
        if let found = rest(after: youtubeVerbs) { return .youtubeSearch(found.rest) }
        for tail in youtubeTails where text.hasSuffix(tail) {
            if let found = rest(after: ["найди", "поищи", "включи"]) {
                let query = String(found.rest.dropLast(tail.count)).trimmingCharacters(in: .whitespaces)
                if !query.isEmpty { return .youtubeSearch(query) }
            }
        }

        // ─── Поиск в интернете ───
        if let found = rest(after: ["найди в гугле", "поищи в гугле"]) {
            return .openURL(searchURL(found.rest, engine: .google))
        }
        if let found = rest(after: ["найди в яндексе", "поищи в яндексе"]) {
            return .openURL(searchURL(found.rest, engine: .yandex))
        }
        if let found = rest(after: ["найди в интернете", "поищи в интернете", "найди в сети",
                                    "поищи в сети", "загугли", "погугли", "найди", "поищи"]) {
            return .webSearch(found.rest)
        }
        if rest(after: ["что такое", "кто такой", "кто такая", "кто такие"]) != nil {
            return .webSearch(text)
        }

        // ─── Открыть: браузер, папку, сайт или приложение ───
        if let found = rest(after: siteVerbs + openVerbs) {
            let target = found.rest
            let isSite = siteVerbs.contains(found.verb)
            if yandexMusicNames.contains(target) {
                return isSite ? .openURL(yandexMusicWebsite.absoluteString) : .openMusic(.yandex)
            }
            if !isSite {
                if musicNames.contains(target) { return .openMusic(nil) }
                if noraMusicNames.contains(target) { return .openMusic(.nora) }
                if appleMusicNames.contains(target) { return .openMusic(.apple) }
            }
            if browserWords.contains(target) { return .openBrowser }
            if !isSite, let folder = folder(for: target) { return .openFolder(folder) }
            if let url = siteURL(for: target) { return .openURL(url) }
            if isSite { return .webSearch(target) }
            return .openApp(target)
        }

        // «Включи телеграм» — только для известных приложений: «включи таймер»
        // и другие просьбы разбирает основной обработчик.
        if let found = rest(after: ["включи"]), appAliases[found.rest] != nil {
            return .openApp(found.rest)
        }

        if let found = rest(after: ["закрой приложение", "закрой", "выйди из", "заверши"]) {
            return .quitApp(found.rest)
        }
        return nil
    }

    // MARK: Словари

    static let browserWords: Set<String> = ["браузер", "браузере", "интернет", "веб", "новую вкладку"]

    /// Сайты, которые называют словом, а не адресом.
    static let knownSites: [String: String] = [
        "ютуб": "https://www.youtube.com", "ютьюб": "https://www.youtube.com",
        "youtube": "https://www.youtube.com",
        "гугл": "https://www.google.com", "google": "https://www.google.com",
        "яндекс": "https://ya.ru", "yandex": "https://ya.ru",
        "вк": "https://vk.com", "вконтакте": "https://vk.com", "vk": "https://vk.com",
        "гитхаб": "https://github.com", "github": "https://github.com",
        "википедия": "https://ru.wikipedia.org", "википедию": "https://ru.wikipedia.org",
        "wikipedia": "https://ru.wikipedia.org",
        "кинопоиск": "https://www.kinopoisk.ru", "озон": "https://www.ozon.ru",
        "вайлдберриз": "https://www.wildberries.ru", "валдберис": "https://www.wildberries.ru",
        "wildberries": "https://www.wildberries.ru", "авито": "https://www.avito.ru",
        "хабр": "https://habr.com", "твич": "https://www.twitch.tv",
        "реддит": "https://www.reddit.com", "чат gpt": "https://chatgpt.com",
        "чатgpt": "https://chatgpt.com", "клод": "https://claude.ai", "claude": "https://claude.ai",
        "гугл карты": "https://maps.google.com", "яндекс карты": "https://yandex.ru/maps",
        "переводчик": "https://translate.yandex.ru", "яндекс почту": "https://mail.yandex.ru",
        "гмейл": "https://mail.google.com", "gmail": "https://mail.google.com",
    ]

    /// Папки по-русски — в разных падежах, как их говорят.
    static let folders: [String: String] = [
        "загрузки": "~/Downloads", "загрузок": "~/Downloads", "downloads": "~/Downloads",
        "документы": "~/Documents", "документов": "~/Documents",
        "рабочий стол": "~/Desktop", "рабочего стола": "~/Desktop",
        "программы": "/Applications", "приложения": "/Applications",
        "домашнюю": "~", "домашнюю папку": "~", "домашняя папка": "~",
        "изображения": "~/Pictures", "картинки": "~/Pictures",
        "фильмы": "~/Movies", "видео": "~/Movies",
        "корзину": "~/.Trash", "корзина": "~/.Trash",
    ]

    /// Как приложения называют вслух → их имя в системе.
    static let appAliases: [String: String] = [
        "сафари": "Safari", "safari": "Safari",
        "хром": "Google Chrome", "гугл хром": "Google Chrome", "chrome": "Google Chrome",
        "файрфокс": "Firefox", "firefox": "Firefox", "мозиллу": "Firefox",
        "телеграм": "Telegram", "телеграмм": "Telegram", "телегу": "Telegram", "telegram": "Telegram",
        "ватсап": "WhatsApp", "вотсап": "WhatsApp", "whatsapp": "WhatsApp",
        "дискорд": "Discord", "discord": "Discord",
        "спотифай": "Spotify", "spotify": "Spotify",
        "музыку": "Music", "эпл мьюзик": "Music", "apple music": "Music",
        "почту": "Mail", "почта": "Mail", "календарь": "Calendar",
        "заметки": "Notes", "напоминания": "Reminders", "карты": "Maps",
        "фото": "Photos", "фотографии": "Photos", "терминал": "Terminal",
        "калькулятор": "Calculator", "настройки": "System Settings",
        "системные настройки": "System Settings", "app store": "App Store", "апстор": "App Store",
        "стим": "Steam", "steam": "Steam", "зум": "zoom.us", "zoom": "zoom.us",
        "ворд": "Microsoft Word", "эксель": "Microsoft Excel", "пауэрпоинт": "Microsoft PowerPoint",
        "вс код": "Visual Studio Code", "vs code": "Visual Studio Code", "икскод": "Xcode",
        "xcode": "Xcode", "монитор активности": "Activity Monitor", "текстэдит": "TextEdit",
        "просмотр": "Preview", "превью": "Preview", "finder": "Finder", "файндер": "Finder",
        "проводник": "Finder", "facetime": "FaceTime", "фейстайм": "FaceTime",
        "сообщения": "Messages", "яндекс браузер": "Yandex",
    ]

    static func folder(for target: String) -> String? {
        var name = target
        if name.hasPrefix("папку ") { name.removeFirst("папку ".count) }
        return folders[name]
    }

    /// Сайт по слову («ютуб») или по адресу («habr.com», «ya.ru/maps»).
    static func siteURL(for target: String) -> String? {
        var name = target
        if name.hasPrefix("сайт ") { name.removeFirst("сайт ".count) }
        if let known = knownSites[name] { return known }
        var compact = name.replacingOccurrences(of: " ", with: "")
        // Продиктованный адрес: «ютуб.ком» — известное имя перед точкой,
        // «хабр.ком», «яндекс.ру» — русские окончания адресов.
        let parts = compact.split(separator: ".").map(String.init)
        if parts.count >= 2 {
            if let known = knownSites[parts[0]] { return known }
            let zones = ["ком": "com", "ру": "ru", "нет": "net", "орг": "org", "ио": "io"]
            if let zone = zones[parts[parts.count - 1]] {
                compact = (parts.dropLast() + [zone]).joined(separator: ".")
            }
        }
        let domain = "^(https?://)?[a-z0-9а-я-]+(\\.[a-z0-9а-я-]+)+(/\\S*)?$"
        guard compact.range(of: domain, options: .regularExpression) != nil else { return nil }
        return compact.hasPrefix("http") ? compact : "https://" + compact
    }

    enum Engine { case google, yandex, youtube }

    static func searchURL(_ query: String, engine: Engine = .google) -> String {
        var address = URLComponents()
        address.scheme = "https"
        switch engine {
        case .google:
            address.host = "www.google.com"
            address.path = "/search"
            address.queryItems = [URLQueryItem(name: "q", value: query)]
        case .yandex:
            address.host = "yandex.ru"
            address.path = "/search/"
            address.queryItems = [URLQueryItem(name: "text", value: query)]
        case .youtube:
            address.host = "www.youtube.com"
            address.path = "/results"
            address.queryItems = [URLQueryItem(name: "search_query", value: query)]
        }
        // Search engines decode query values as forms, where a literal plus is a space.
        address.percentEncodedQuery = address.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return address.string!
    }
}

#if !VOICE_COMMANDS_TEST
// MARK: - Исполнение

extension Monitor {

    /// Выполняет понятую команду и возвращает, что ответить вслух.
    func perform(_ intent: VoiceIntent, commandInput: VoiceCommands.CommandInput? = nil) -> String {
        switch intent {
        case .openBrowser:
            guard let probe = URL(string: "https://example.com"),
                  let browser = NSWorkspace.shared.urlForApplication(toOpen: probe) else {
                return "Не нашла браузер на этом Mac."
            }
            guard NSWorkspace.shared.open(browser) else { return "Не удалось открыть браузер." }
            logCommand("Голос: открыт браузер", title: "Браузер", launch: .browser)
            return "Открываю браузер."

        case .openURL(let address):
            guard let url = URL(string: address), NSWorkspace.shared.open(url) else {
                return "Не получилось открыть адрес."
            }
            let host = url.host?.replacingOccurrences(of: "www.", with: "") ?? address
            logCommand("Голос: открыт " + address, title: host, launch: .website(url))
            CommandsStore.noteOpened(address)
            return url.path.contains("search") ? "Ищу." : "Открываю \(host)."

        case .webSearch(let query):
            NSWorkspace.shared.open(URL(string: VoiceCommands.searchURL(query))!)
            logCommand("Голос: поиск в интернете — " + query)
            return "Ищу в интернете: \(query)."

        case .youtubeSearch(let query):
            NSWorkspace.shared.open(URL(string: VoiceCommands.searchURL(query, engine: .youtube))!)
            logCommand("Голос: поиск на YouTube — " + query)
            return "Ищу на ютубе: \(query)."

        case .finderSearch(let query):
            return openFinderSearch(query)

        case .openFolder(let path):
            let full = (path as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: full)
            guard FileManager.default.fileExists(atPath: full), NSWorkspace.shared.open(url) else {
                return "Не удалось открыть папку."
            }
            logCommand("Голос: открыта папка " + full, title: FileManager.default.displayName(atPath: full),
                       launch: .file(url))
            return "Открываю папку."

        case .openApp(let spoken):
            guard let app = Monitor.findApplication(spoken) else {
                return "Не нашла приложение «\(spoken)». Можно назвать его так, как оно подписано в «Программах»."
            }
            let name = FileManager.default.displayName(atPath: app.path)
                .replacingOccurrences(of: ".app", with: "")
            guard NSWorkspace.shared.open(app) else { return "Не удалось открыть «\(name)»." }
            logCommand("Голос: открыто " + name, title: name, launch: .file(app))
            CommandsStore.noteOpenedApp(name)
            return "Открываю \(name)."

        case .quitApp(let spoken):
            guard let target = Monitor.findApplication(spoken) else {
                return "Не поняла, какое приложение закрыть."
            }
            if target == Bundle.main.bundleURL { return "Себя я закрывать не буду." }
            let running = NSWorkspace.shared.runningApplications.filter {
                $0.bundleURL?.standardizedFileURL == target.standardizedFileURL
            }
            guard !running.isEmpty else { return "Это приложение и так закрыто." }
            running.forEach { $0.terminate() }
            logCommand("Голос: закрыто " + target.deletingPathExtension().lastPathComponent)
            return "Закрываю."

        case .openMusic(let requested):
            let destination = VoiceCommands.MusicDestination.resolve(requested, input: commandInput)
            switch destination {
            case .nora:
                NotificationCenter.default.post(name: .noraOpenScreen, object: 1)
                NSApp?.activate(ignoringOtherApps: true)
                logCommand("Открыта музыка в Норе")
                return "Открываю музыку в Норе."
            case .yandex:
                if Monitor.isDemo { return "Открываю Яндекс Музыку." }
                let workspace = NSWorkspace.shared
                if let url = URL(string: "yandexmusic://"), workspace.open(url) {
                    logCommand("Открыта Яндекс Музыка")
                    return "Открываю Яндекс Музыку."
                }
                let website = VoiceCommands.yandexMusicWebsite
                guard workspace.open(website) else { return "Не удалось открыть Яндекс Музыку." }
                logCommand("Открыта Яндекс Музыка", title: destination.title, launch: .website(website))
                return "Открываю Яндекс Музыку в браузере."
            case .apple:
                if Monitor.isDemo { return "Открываю Apple Music." }
                return perform(.openApp("apple music"))
            }

        case .musicPlay:
            if !isPlaying { togglePlay() }
            return "Включаю."
        case .musicPause:
            if isPlaying { togglePlay() }
            return "Пауза."
        case .musicNext:
            nextTrack()
            return "Следующий трек."
        case .musicPrevious:
            previousTrack()
            return "Предыдущий трек."

        case .volumeUp:
            setMuted(false)
            setVolume(min(1, volume + 0.1))
            return "Громче."
        case .volumeDown:
            setVolume(max(0, volume - 0.1))
            return "Тише."
        case .mute:
            setMuted(true)
            return "Звук выключен."
        case .setVolume(let percent):
            setMuted(false)
            setVolume(Double(percent) / 100)
            return "Громкость \(percent) процентов."

        case .screenshot:
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"
            let name = "Nora-\(formatter.string(from: Date())).png"
            let path = (NSHomeDirectory() as NSString).appendingPathComponent("Desktop/\(name)")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", path]
            try? process.run()
            logCommand("Голос: скриншот " + name)
            return "Сделала скриншот, он на рабочем столе."
        }
    }

    /// Поиск в Finder: окно поиска по всему Mac, как если бы имя набрали
    /// в поле поиска Finder. Делается через сохранённый поиск (.savedSearch).
    private func openFinderSearch(_ query: String) -> String {
        let clean = query.replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "*", with: "")
        let raw = "(kMDItemDisplayName == \"*\(clean)*\"cd)"
        let search: [String: Any] = [
            "CompatibleVersion": 1,
            "RawQuery": raw,
            "RawQueryDict": [
                "FinderFilesOnly": true,
                "RawQuery": raw,
                "SearchScopes": ["kMDQueryScopeComputer"],
                "UserFilesOnly": true,
            ],
            "SearchCriteria": [
                "FXScope": 0,
                "FXScopeArrayOfPaths": ["kMDQueryScopeComputer"],
            ],
        ]
        let folder = (NSTemporaryDirectory() as NSString).appendingPathComponent("nora-search")
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let safeName = clean.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: " ")
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Поиск «\(safeName)».savedSearch")
        guard let data = try? PropertyListSerialization.data(fromPropertyList: search,
                                                              format: .xml, options: 0),
              (try? data.write(to: url)) != nil else {
            return "Не получилось начать поиск."
        }
        // Finder открывает .savedSearch как окно с результатами.
        if let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
            NSWorkspace.shared.open([url], withApplicationAt: finder, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
        logCommand("Голос: поиск в Finder — " + clean)
        return "Ищу «\(clean)» в Finder."
    }

    /// Приложение по сказанному имени: сначала словарь («телеграм» → Telegram),
    /// потом имя как есть, потом поиск по папкам программ с учётом падежа
    /// («открой телеграмму», «закрой калькулятор»).
    static func findApplication(_ spoken: String) -> URL? {
        let workspace = NSWorkspace.shared
        if let alias = VoiceCommands.appAliases[spoken], let path = workspace.appPath(named: alias) {
            return URL(fileURLWithPath: path)
        }
        if let path = workspace.appPath(named: spoken) { return URL(fileURLWithPath: path) }

        // Сказанное слово без падежного окончания: «телеграмму» → «телеграмм».
        var stem = spoken
        while let last = stem.last, "уюаяеиоыь".contains(last), stem.count > 3 { stem.removeLast() }

        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                     "/Applications/Utilities", home + "/Applications"]
        var best: URL?
        for root in roots {
            guard let items = try? manager.contentsOfDirectory(atPath: root) else { continue }
            for item in items where item.hasSuffix(".app") {
                let path = root + "/" + item
                let names = [item.replacingOccurrences(of: ".app", with: ""),
                             manager.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")]
                    .map { $0.lowercased() }
                if names.contains(spoken) { return URL(fileURLWithPath: path) }
                if best == nil, names.contains(where: { $0.hasPrefix(stem) }) {
                    best = URL(fileURLWithPath: path)
                }
            }
        }
        return best
    }
}

#endif
