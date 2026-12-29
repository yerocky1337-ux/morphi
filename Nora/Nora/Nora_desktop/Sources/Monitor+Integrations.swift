import AppKit
import AVFoundation
import Speech
import UniformTypeIdentifiers
import CoreServices

extension Monitor {
    // MARK: - Свои подключения

    /// Пользовательский сервис в библиотеке: имя, иконка и чем открывать.
    struct CustomConnection: Codable {
        var title: String
        var symbol: String
        /// Схема приложения (spotify://) или http(s)-ссылка сайта.
        var url: String
    }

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

    func saveNewsOutlets() {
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
    func rebuildAllNews() {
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

    /// Курс валютной пары, например rate("USD", "RUB") — сколько RUB за 1 USD.
    func rate(_ from: String, _ to: String) -> Double? {
        guard let src = rates[from], let dst = rates[to], src > 0 else { return nil }
        /* Курсы приходят с базой RUB: rates[X] — сколько X за 1 рубль.
           «Сколько Y за 1 X» = rates[Y] / rates[X]. Раньше делилось
           наоборот, и «100 долларов» давало 1.2 рубля. */
        return dst / src
    }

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

    // MARK: - Связь с сервером Норы по MQTT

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
