import Foundation

/// Сводка с обычной страницы издания: заголовок и первые абзацы текста.
/// Нужна, чтобы можно было вставить любую ссылку на новостной сайт и увидеть,
/// о чём там пишут, — без RSS и без ключей.
struct NewsDigest: Codable, Identifiable {
    var id: String
    var url: String
    var title: String
    var summary: String
    var added: Date
    /// Сводка пунктами — по абзацам страницы. У старых записей поля нет,
    /// поэтому оно необязательное.
    var items: [String]?
    /// Закреплённый источник держится вверху списка.
    var isPinned: Bool?

    var pinned: Bool { isPinned ?? false }
}

enum NewsDigestLoader {

    /// Забирает страницу и вытаскивает из неё заголовок и сводку.
    static func load(_ url: URL, timeout: TimeInterval = 10)
        -> (title: String, summary: String, items: [String])? {
        guard let data = fetch(url, timeout: timeout) else { return nil }
        let html = decode(data)
        guard !html.isEmpty else { return nil }
        return extract(html: html, fallbackTitle: url.host ?? url.absoluteString)
    }

    /// Похоже ли содержимое на ленту, а не на обычную страницу.
    static func looksLikeFeed(_ text: String) -> Bool {
        text.contains("<item>") || text.contains("<item ") || text.contains("<entry>")
    }

    static func fetch(_ url: URL, timeout: TimeInterval) -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Nora/1.0",
                         forHTTPHeaderField: "User-Agent")
        var result: Data?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, _, _ in
            result = data
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 2)
        return result
    }

    static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .windowsCP1251) { return text }
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        return ""
    }

    /// Заголовок и сводка из HTML. Вынесено отдельно: разбор проверяется
    /// на готовом тексте, без сети.
    static func extract(html raw: String, fallbackTitle: String)
        -> (title: String, summary: String, items: [String]) {
        var html = raw
        // Служебные блоки: их текст в сводку не нужен.
        for pattern in ["<script[^>]*>[\\s\\S]*?</script>",
                        "<style[^>]*>[\\s\\S]*?</style>",
                        "<noscript[^>]*>[\\s\\S]*?</noscript>",
                        "<!--[\\s\\S]*?-->"] {
            html = html.replacingOccurrences(of: pattern, with: " ",
                                             options: .regularExpression)
        }

        let title = firstMatch(in: html, pattern: "<title[^>]*>([\\s\\S]*?)</title>")
            .map(plainText)
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? firstMatch(in: html, pattern: "<meta[^>]+property=\"og:title\"[^>]+content=\"([^\"]+)\"")
                .map(plainText)
            ?? fallbackTitle

        // Абзацы: обычно именно в них основной текст новости.
        var paragraphs: [String] = []
        for match in allMatches(in: html, pattern: "<p[^>]*>([\\s\\S]*?)</p>") {
            let text = plainText(match)
            if text.count >= 60 { paragraphs.append(text) }
            if paragraphs.count >= 4 { break }
        }
        // Если абзацев мало — это лента новостей (например, tvrain.tv/news):
        // там заголовки лежат в пунктах списка.
        if paragraphs.count < 3 {
            for match in allMatches(in: html, pattern: "<li[^>]*>([\\s\\S]*?)</li>") {
                let text = plainText(match)
                if text.count >= 25 && !text.hasPrefix("Поддержать") {
                    paragraphs.append(text)
                    if paragraphs.count >= 6 { break }
                }
            }
        }
        if paragraphs.isEmpty {
            let body = firstMatch(in: html, pattern: "<body[^>]*>([\\s\\S]*)</body>") ?? html
            let text = plainText(body)
            if !text.isEmpty { paragraphs = [text] }
        }

        var summary = paragraphs.joined(separator: " ")
        summary = summary.replacingOccurrences(of: "\\s+", with: " ",
                                               options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if summary.count > 700 {
            let cut = summary.prefix(700)
            summary = cut + (cut.contains(".") ? "…" : "…")
        }
        // Пункты — те же абзацы, но по отдельности: их показываем нумерованным
        // списком, а не сплошным полотном текста.
        var items: [String] = []
        for paragraph in paragraphs {
            let clean = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.count >= 40 { items.append(clean) }
            if items.count >= 5 { break }
        }
        if items.isEmpty, !summary.isEmpty {
            let sentences = summary
                .split(whereSeparator: { $0 == "." || $0 == "!" || $0 == "?" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) + "." }
                .filter { $0.count >= 40 }
            items = Array(sentences.prefix(5))
        }
        return (title.isEmpty ? fallbackTitle : title, summary, items)
    }

    /// Убирает теги и раскрывает частые HTML-сущности.
    static func plainText(_ fragment: String) -> String {
        var text = fragment.replacingOccurrences(of: "<[^>]+>", with: " ",
                                                 options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&laquo;", "«"),
            ("&raquo;", "»"), ("&mdash;", "—"), ("&ndash;", "–"), ("&amp;", "&"),
            ("&lt;", "<"), ("&gt;", ">"), ("&hellip;", "…"),
        ]
        for (from, to) in entities { text = text.replacingOccurrences(of: from, with: to) }
        text = text.replacingOccurrences(of: "&#\\d+;", with: " ", options: .regularExpression)
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let found = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[found])
    }

    private static func allMatches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            guard match.numberOfRanges > 1, let found = Range(match.range(at: 1), in: text)
            else { return nil }
            return String(text[found])
        }
    }
}
