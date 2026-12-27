import Foundation

// MARK: - Издания и статьи

/// Издание, добавленное по ссылке: сайт и найденная у него лента.
/// Если ленты нет, заголовки берутся прямо со страницы сайта.
struct NewsOutlet: Codable, Identifiable {
    var id: String
    var name: String
    /// Ссылка, которую вставил человек.
    var site: String
    /// Найденная RSS/Atom-лента. Пусто — ленты нет или её ещё не искали.
    var feed: String?
    var added: Date
    var isPinned: Bool?

    var pinned: Bool { isPinned ?? false }
    var host: String {
        URL(string: site)?.host?.replacingOccurrences(of: "www.", with: "") ?? site
    }
}

/// Полный текст статьи, вытащенный со страницы.
struct NewsArticle {
    var title: String
    var source: String
    var date: Date?
    var image: String?
    var paragraphs: [String]
    var link: String
    /// Текста не нашлось — показываем анонс из ленты и ссылку.
    var failed: Bool = false
}

/// Сеть и разбор для «Новостей»: лента издания, заголовки со страницы, текст статьи.
/// Разбор — чистые функции, самотест проверяет их на готовом тексте.
enum NewsReader {

    typealias Item = Monitor.NewsItem

    // MARK: Загрузка издания

    struct OutletLoad {
        var name: String?
        var feed: String?
        var items: [Item]
        var error: String?
    }

    /// Ищет у издания ленту и собирает заголовки. Блокирует — вызывать в фоне.
    static func loadOutlet(site: String, feed: String?) -> OutletLoad {
        // Лента уже известна — сразу читаем её.
        if let feed, let url = URL(string: feed),
           let data = NewsDigestLoader.fetch(url, timeout: 8) {
            let text = NewsDigestLoader.decode(data)
            if NewsDigestLoader.looksLikeFeed(text) {
                let items = parseHeadlines(xml: text, base: url)
                if !items.isEmpty { return OutletLoad(name: channelTitle(text), feed: feed, items: items) }
            }
        }
        guard let siteURL = URL(string: site), let data = NewsDigestLoader.fetch(siteURL, timeout: 10) else {
            return OutletLoad(items: [], error: "Сайт не открылся")
        }
        let text = NewsDigestLoader.decode(data)
        if NewsDigestLoader.looksLikeFeed(text) {
            return OutletLoad(name: channelTitle(text), feed: site, items: parseHeadlines(xml: text, base: siteURL))
        }
        let name = siteName(html: text)

        // Лента, которую сайт объявляет сам, затем — типовые адреса лент.
        var candidates = discoverFeeds(html: text, base: siteURL)
        if let scheme = siteURL.scheme, let host = siteURL.host {
            let root = scheme + "://" + host
            // Типовые адреса и те, что встречаются у крупных русских изданий.
            candidates += ["/rss", "/rss/news", "/feed", "/rss.xml", "/feed.xml", "/atom.xml", "/rss/all",
                           "/rss/v2.xml", "/RSS/main.xml", "/export/rss2/index.xml", "/rss/index.xml"]
                .map { root + $0 }
        }
        // Адреса проверяем разом, а не по очереди: у несуществующих ответ ждётся
        // до таймаута, и по одному поиск растягивался на минуты.
        var seen = Set<String>()
        let unique = Array(candidates.filter { seen.insert($0).inserted }.prefix(16))
        var texts = [String?](repeating: nil, count: unique.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: unique.count) { index in
            guard let url = URL(string: unique[index]),
                  let feedData = NewsDigestLoader.fetch(url, timeout: 8) else { return }
            let feedText = NewsDigestLoader.decode(feedData)
            guard NewsDigestLoader.looksLikeFeed(feedText) else { return }
            lock.lock()
            texts[index] = feedText
            lock.unlock()
        }
        // Первой берём ту, что сайт объявил сам, — порядок кандидатов сохраняется.
        for (index, feedText) in texts.enumerated() {
            guard let feedText, let url = URL(string: unique[index]) else { continue }
            let items = parseHeadlines(xml: feedText, base: url)
            if !items.isEmpty {
                return OutletLoad(name: name ?? channelTitle(feedText), feed: unique[index], items: items)
            }
        }

        // Ленты нет — заголовки прямо со страницы: ссылки с длинным текстом.
        let items = headlinesFromPage(html: text, base: siteURL)
        return OutletLoad(name: name, feed: nil, items: items,
                          error: items.isEmpty ? "На странице не нашлось заголовков" : nil)
    }

    /// Скачивает статью и достаёт её текст. Блокирует — вызывать в фоне.
    static func loadArticle(_ item: Item) -> NewsArticle {
        guard let url = URL(string: item.link), let data = NewsDigestLoader.fetch(url, timeout: 12) else {
            return fallbackArticle(item)
        }
        var article = extractArticle(html: NewsDigestLoader.decode(data), link: item.link,
                                     fallbackTitle: item.title)
        if article.paragraphs.isEmpty { return fallbackArticle(item, image: article.image) }
        if article.source.isEmpty { article.source = item.source }
        if article.date == nil { article.date = item.date }
        // Заголовок ленты обычно точнее, чем <title> страницы с хвостом « — Издание».
        article.title = item.title
        return article
    }

    static func fallbackArticle(_ item: Item, image: String? = nil) -> NewsArticle {
        NewsArticle(title: item.title, source: item.source, date: item.date, image: image,
                    paragraphs: item.summary.isEmpty ? [] : [item.summary], link: item.link, failed: true)
    }

    /// Свежая ли новость: за последние сутки.
    static func isFresh(_ date: Date?, now: Date = Date()) -> Bool {
        guard let date else { return false }
        return now.timeIntervalSince(date) < 24 * 3600 && date.timeIntervalSince(now) < 3600
    }

    /// Заголовки за день: свежие по дате. Если дат нет совсем (заголовки со страницы) —
    /// всё, что есть. Если за сутки ничего — последние, с пометкой «не за сегодня».
    static func today(_ items: [Item], now: Date = Date()) -> (items: [Item], fresh: Bool) {
        let dated = items.filter { $0.date != nil }
        if dated.isEmpty { return (items, true) }
        let fresh = items.filter { isFresh($0.date, now: now) }
        if !fresh.isEmpty { return (sortedByDate(fresh), true) }
        return (Array(sortedByDate(items).prefix(15)), false)
    }

    static func sortedByDate(_ items: [Item]) -> [Item] {
        items.enumerated().sorted { a, b in
            switch (a.element.date, b.element.date) {
            case let (x?, y?): return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.offset < b.offset
            }
        }.map { $0.element }
    }

    // MARK: Разбор ленты

    /// Заголовки RSS/Atom: название, ссылка, дата, анонс и картинка.
    static func parseHeadlines(xml: String, base: URL? = nil, limit: Int = 60) -> [Item] {
        var blocks = matches(xml, "<item[\\s>][\\s\\S]*?</item>", group: 0)
        if blocks.isEmpty { blocks = matches(xml, "<entry[\\s>][\\s\\S]*?</entry>", group: 0) }
        var result: [Item] = []
        var titles = Set<String>()
        for block in blocks {
            let title = clean(tag("title", in: block) ?? "")
            guard !title.isEmpty, titles.insert(title).inserted else { continue }
            var link = clean(tag("link", in: block) ?? "")
            if link.isEmpty {
                link = first(block, "<link[^>]*rel=[\"']alternate[\"'][^>]*href=[\"']([^\"']+)[\"']")
                    ?? first(block, "<link[^>]*href=[\"']([^\"']+)[\"']") ?? ""
            }
            if link.isEmpty, let guid = tag("guid", in: block), clean(guid).hasPrefix("http") { link = clean(guid) }
            link = resolve(decodeEntities(link), base: base) ?? link
            let dateText = tag("pubDate", in: block) ?? tag("dc:date", in: block)
                ?? tag("published", in: block) ?? tag("updated", in: block)
            let rawSummary = tag("description", in: block) ?? tag("summary", in: block)
                ?? tag("content", in: block) ?? ""
            var summary = clean(rawSummary)
            if summary == title { summary = "" }
            if summary.count > 400 { summary = String(summary.prefix(400)) + "…" }
            let image = first(block, "<enclosure[^>]+url=[\"']([^\"']+)[\"'][^>]*type=[\"']image")
                ?? first(block, "<enclosure[^>]+type=[\"']image[^\"']*[\"'][^>]*url=[\"']([^\"']+)[\"']")
                ?? first(block, "<media:(?:content|thumbnail)[^>]+url=[\"']([^\"']+)[\"']")
                ?? first(stripCDATA(rawSummary), "<img[^>]+src=[\"']([^\"']+)[\"']")
            result.append(Item(title: title, link: link, date: dateText.flatMap { parseDate(clean($0)) },
                               summary: summary, image: image.map(decodeEntities)))
            if result.count >= limit { break }
        }
        return result
    }

    static func channelTitle(_ xml: String) -> String? {
        let head = xml.components(separatedBy: "<item").first ?? xml
        let headPart = head.components(separatedBy: "<entry").first ?? head
        return tag("title", in: headPart).map(clean).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Даты лент: RFC 822 («Tue, 28 Oct 2026 14:05:00 +0300») и ISO 8601.
    static func parseDate(_ text: String) -> Date? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz",
                       "EEE, d MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z",
                       "EEE, dd MMM yyyy HH:mm Z", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    // MARK: Разбор страницы сайта

    /// Ленты, которые сайт объявляет в <link rel="alternate" type="application/rss+xml">.
    static func discoverFeeds(html: String, base: URL) -> [String] {
        matches(html, "<link[^>]+>", group: 0).compactMap { tag in
            let lower = tag.lowercased()
            guard lower.contains("alternate"),
                  lower.contains("application/rss+xml") || lower.contains("application/atom+xml"),
                  let href = first(tag, "href=[\"']([^\"']+)[\"']") else { return nil }
            return resolve(decodeEntities(href), base: base)
        }
    }

    /// Название издания: og:site_name, иначе <title> без хвоста после « — » / « | ».
    static func siteName(html: String) -> String? {
        if let name = meta("og:site_name", in: html).map(clean), !name.isEmpty { return name }
        guard var title = first(html, "<title[^>]*>([\\s\\S]*?)</title>").map(clean), !title.isEmpty else {
            return nil
        }
        for separator in [" — ", " | ", " - ", " :: "] {
            if let range = title.range(of: separator) {
                let head = String(title[..<range.lowerBound])
                let tail = String(title[range.upperBound...])
                title = head.count <= tail.count ? head : tail
                break
            }
        }
        return title.count > 40 ? String(title.prefix(40)) : title
    }

    /// Заголовки прямо со страницы: ссылки внутри сайта с текстом в одну-две строки.
    static func headlinesFromPage(html raw: String, base: URL, limit: Int = 30) -> [Item] {
        let html = stripServiceBlocks(raw)
        let host = base.host?.replacingOccurrences(of: "www.", with: "") ?? ""
        var result: [Item] = []
        var seenLinks = Set<String>()
        var seenTitles = Set<String>()
        let pattern = "<a\\s[^>]*href=[\"']([^\"'#]+)[\"'][^>]*>([\\s\\S]*?)</a>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        for match in regex.matches(in: html, range: range) {
            guard let hrefRange = Range(match.range(at: 1), in: html),
                  let textRange = Range(match.range(at: 2), in: html) else { continue }
            let title = clean(String(html[textRange]))
            let words = title.split(separator: " ").count
            guard title.count >= 25, title.count <= 220, words >= 4 else { continue }
            guard let link = resolve(decodeEntities(String(html[hrefRange])), base: base),
                  let url = URL(string: link),
                  let linkHost = url.host?.replacingOccurrences(of: "www.", with: ""),
                  linkHost == host || linkHost.hasSuffix("." + host) else { continue }
            // Статья, а не раздел или меню: в адресе номер (/doc/8012345)
            // или длинное название словами через дефис (/news/new-macbook-pro-m6).
            let numbered = url.path.range(of: "\\d{4,}", options: .regularExpression) != nil
            let slug = (url.path.split(separator: "/").last ?? "").split(separator: "-").count >= 3
            guard numbered || slug else { continue }
            let lower = title.lowercased()
            guard !menuWords.contains(where: { lower.contains($0) }) else { continue }
            guard seenLinks.insert(link).inserted, seenTitles.insert(title).inserted else { continue }
            result.append(Item(title: title, link: link))
            if result.count >= limit { break }
        }
        return result
    }

    private static let menuWords = ["слушать", "прямой эфир", "в архив", "подпис", "войти", "реклам",
                                    "скачать приложение", "все новости", "читать далее"]

    // MARK: Разбор статьи

    /// Текст статьи: абзацы из <article> (или из всей страницы), заголовок, картинка, дата.
    static func extractArticle(html raw: String, link: String, fallbackTitle: String) -> NewsArticle {
        var html = stripServiceBlocks(raw)
        for name in ["nav", "header", "footer", "aside", "form", "figcaption", "button", "select"] {
            html = html.replacingOccurrences(of: "<\(name)[\\s>][\\s\\S]*?</\(name)>", with: " ",
                                             options: [.regularExpression, .caseInsensitive])
        }
        let title = meta("og:title", in: raw).map(clean).flatMap { $0.isEmpty ? nil : $0 }
            ?? first(html, "<h1[^>]*>([\\s\\S]*?)</h1>").map(clean).flatMap { $0.isEmpty ? nil : $0 }
            ?? first(raw, "<title[^>]*>([\\s\\S]*?)</title>").map(clean)
            ?? fallbackTitle
        let image = meta("og:image", in: raw).map(decodeEntities)
            .flatMap { resolve($0, base: URL(string: link)) }
        let date = (meta("article:published_time", in: raw)
            ?? first(raw, "<time[^>]+datetime=[\"']([^\"']+)[\"']")).flatMap(parseDate)
        let source = meta("og:site_name", in: raw).map(clean) ?? ""

        // Самый длинный <article> — обычно сама статья, а не карточки «читайте также».
        let articles = matches(html, "<article[^>]*>([\\s\\S]*?)</article>", group: 1)
        let region = articles.max { $0.count < $1.count }
        var paragraphs = paragraphsIn(region ?? "")
        if paragraphs.count < 2 { paragraphs = paragraphsIn(html) }
        return NewsArticle(title: title, source: source, date: date, image: image,
                           paragraphs: Array(paragraphs.prefix(120)), link: link)
    }

    private static let junk = ["cookie", "подпишитесь", "подписывайтесь", "все права защищены", "©",
                               "реклама", "javascript", "читайте также", "читайте нас", "telegram-канал"]

    static func paragraphsIn(_ html: String) -> [String] {
        var result: [String] = []
        for fragment in matches(html, "<p[^>]*>([\\s\\S]*?)</p>", group: 1) {
            let text = clean(fragment)
            let lower = text.lowercased()
            guard text.count >= 40 || (text.count >= 20 && ".!?»…".contains(text.last ?? " ")) else { continue }
            guard !junk.contains(where: { lower.contains($0) }) else { continue }
            if result.last == text { continue }
            result.append(text)
        }
        return result
    }

    // MARK: Помощники

    static func stripServiceBlocks(_ raw: String) -> String {
        var html = raw
        for pattern in ["<script[^>]*>[\\s\\S]*?</script>", "<style[^>]*>[\\s\\S]*?</style>",
                        "<noscript[^>]*>[\\s\\S]*?</noscript>", "<svg[^>]*>[\\s\\S]*?</svg>",
                        "<!--[\\s\\S]*?-->"] {
            html = html.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        return html
    }

    /// Текст без CDATA, тегов и HTML-сущностей, пробелы схлопнуты.
    static func clean(_ text: String) -> String {
        var value = stripCDATA(text)
        value = value.replacingOccurrences(of: "<br\\s*/?>", with: " ", options: [.regularExpression, .caseInsensitive])
        value = value.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        // Сущности могут быть экранированы дважды: «&amp;quot;».
        value = decodeEntities(decodeEntities(value))
        return value.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stripCDATA(_ text: String) -> String {
        text.replacingOccurrences(of: "<![CDATA[", with: "").replacingOccurrences(of: "]]>", with: "")
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var value = text
        let named: [(String, String)] = [
            ("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&laquo;", "«"),
            ("&raquo;", "»"), ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…"), ("&lt;", "<"),
            ("&gt;", ">"), ("&rsquo;", "’"), ("&lsquo;", "‘"), ("&ldquo;", "“"), ("&rdquo;", "”"),
            ("&bdquo;", "„"), ("&times;", "×"), ("&deg;", "°"), ("&euro;", "€"), ("&amp;", "&"),
        ]
        for (from, to) in named { value = value.replacingOccurrences(of: from, with: to) }
        // Числовые: &#8212; и &#x2014;
        guard value.contains("&#"),
              let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") else { return value }
        let ns = value as NSString
        var output = ""
        var last = 0
        for match in regex.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
            output += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let hex = ns.substring(with: match.range(at: 1)) == "x"
            let digits = ns.substring(with: match.range(at: 2))
            if let code = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(code) {
                output.append(Character(scalar))
            }
            last = match.range.location + match.range.length
        }
        output += ns.substring(from: last)
        return output
    }

    static func resolve(_ href: String, base: URL?) -> String? {
        let value = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.hasPrefix("javascript:"), !value.hasPrefix("mailto:") else { return nil }
        if value.hasPrefix("http://") || value.hasPrefix("https://") { return value }
        if value.hasPrefix("//") { return (base?.scheme ?? "https") + ":" + value }
        guard let base, let url = URL(string: value, relativeTo: base) else { return nil }
        return url.absoluteURL.absoluteString
    }

    /// Содержимое тега: <name …>…</name>.
    static func tag(_ name: String, in text: String) -> String? {
        first(text, "<\(NSRegularExpression.escapedPattern(for: name))(?:\\s[^>]*)?>([\\s\\S]*?)</\(NSRegularExpression.escapedPattern(for: name))>")
    }

    /// Значение <meta property|name="…" content="…"> при любом порядке атрибутов.
    static func meta(_ name: String, in html: String) -> String? {
        let key = NSRegularExpression.escapedPattern(for: name)
        return first(html, "<meta[^>]+(?:property|name)=[\"']\(key)[\"'][^>]*content=[\"']([^\"']*)[\"']")
            ?? first(html, "<meta[^>]+content=[\"']([^\"']*)[\"'][^>]*(?:property|name)=[\"']\(key)[\"']")
    }

    static func first(_ text: String, _ pattern: String) -> String? {
        matches(text, pattern, group: 1, limit: 1).first
    }

    static func matches(_ text: String, _ pattern: String, group: Int, limit: Int = .max) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        var result: [String] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard match.numberOfRanges > group, let range = Range(match.range(at: group), in: text) else { continue }
            result.append(String(text[range]))
            if result.count >= limit { break }
        }
        return result
    }

    // MARK: Демо

    static let demoOutlets: [NewsOutlet] = [
        NewsOutlet(id: "demo-lenta", name: "Лента.ру", site: "https://lenta.ru",
                   feed: "https://lenta.ru/rss/news", added: Date(), isPinned: true),
        NewsOutlet(id: "demo-habr", name: "Хабр", site: "https://habr.com/ru/news/",
                   feed: "https://habr.com/ru/rss/news/", added: Date()),
        NewsOutlet(id: "demo-tech", name: "Технологии недели", site: "https://example.com/tech",
                   feed: nil, added: Date()),
    ]

    static func demoHeadlines(now: Date) -> [String: [Item]] {
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        return [
            "demo-lenta": [
                Item(title: "В Москве открыли ещё три станции метро", link: "https://lenta.ru/news/1",
                     date: ago(25), summary: "Новые станции появились на Большой кольцевой линии — пассажиры смогут сэкономить до 20 минут в пути."),
                Item(title: "Первый снег ожидается в выходные", link: "https://lenta.ru/news/2",
                     date: ago(70), summary: "Синоптики обещают похолодание до −3 градусов и мокрый снег в ночь на субботу."),
                Item(title: "Курс рубля: что ждать на следующей неделе", link: "https://lenta.ru/news/3",
                     date: ago(160), summary: "Аналитики считают, что курс останется в коридоре последних двух недель."),
                Item(title: "Музей современного искусства продлил часы работы", link: "https://lenta.ru/news/4",
                     date: ago(300), summary: ""),
            ],
            "demo-habr": [
                Item(title: "Apple показала новые MacBook Pro на чипах M6", link: "https://habr.com/ru/news/5",
                     date: ago(45), summary: "Новые ноутбуки стали на треть быстрее в задачах машинного обучения и получили экран с частотой 144 Гц."),
                Item(title: "Вышла новая версия Swift с ускоренной сборкой", link: "https://habr.com/ru/news/6",
                     date: ago(210), summary: "Сборка больших проектов ускорилась почти вдвое благодаря новому кэшу модулей."),
                Item(title: "Исследователи научили нейросеть читать древние свитки", link: "https://habr.com/ru/news/7",
                     date: ago(520), summary: ""),
            ],
            "demo-tech": [
                Item(title: "Крупные компании договорились о едином стандарте зарядки", link: "https://example.com/tech/1"),
                Item(title: "Стартап показал умные очки с переводом речи в реальном времени", link: "https://example.com/tech/2"),
            ],
        ]
    }

    static func demoArticle(for item: Item) -> NewsArticle {
        let lead = item.summary.isEmpty ? item.title + "." : item.summary
        return NewsArticle(title: item.title, source: item.source, date: item.date, image: nil, paragraphs: [
            lead,
            "Это пример полного текста: в обычном режиме Нора скачивает страницу статьи и оставляет только сам текст — без меню, рекламы и блоков «читайте также».",
            "Абзацы идут подряд, как в режиме чтения браузера. Если сайт не отдаёт текст, Нора покажет анонс из ленты и кнопку, чтобы открыть статью на сайте.",
            "Вернуться к заголовкам можно кнопкой «Назад» над статьёй.",
        ], link: item.link)
    }
}

extension DateFormatter {
    /// Дата в виде, как её пишут RSS-ленты, — для самотеста.
    static func rfc822Sample(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.string(from: date)
    }
}
