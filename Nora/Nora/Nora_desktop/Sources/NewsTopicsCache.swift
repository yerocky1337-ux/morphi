import Foundation

enum NewsTopic: String, Codable, Sendable {
    case tech, world, science, economy, culture, sports, local, other
}

enum NewsTopicClassifier {
    static func classify(_ text: String) -> NewsTopic {
        let rules: [(NewsTopic, String)] = [
            (.tech, "технолог|гаджет|смартфон|программир|ии\\b|apple\\b|tech|software|ai\\b"),
            (.science, "наук|науч|учён|ученые|космос|исследован|science|research|nasa"),
            (.economy, "эконом|инфляц|финанс|бирж|рубл|econom|market|inflation"),
            (.sports, "спорт|футбол|хокке|матч|чемпион|sport|football|soccer"),
            (.culture, "культур|кино|музык|театр|выставк|culture|film|music"),
            (.local, "местн|район|городск|мэри|local|municipal"),
            (.world, "международ|миров|саммит|оон\\b|world|global|summit")
        ]
        for (topic, pattern) in rules {
            if text.range(of: "(?i)\\b(" + pattern + ")", options: .regularExpression) != nil { return topic }
        }
        return .other
    }
}

struct NewsOfflineCache {
    struct Article: Codable, Sendable {
        let id: String
        let title: String
        let body: String
        let cachedAt: Date
        var topic: NewsTopic { NewsTopicClassifier.classify(title + " " + body) }
    }

    var file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Nora/news-cache.json")
    var ttl: TimeInterval = 86400
    var maxItems = 100

    private func valid(_ items: [Article], now: Date) -> [Article] {
        var seen = Set<String>()
        return Array(items.filter {
            $0.cachedAt <= now && now.timeIntervalSince($0.cachedAt) < ttl
        }.sorted { $0.cachedAt > $1.cachedAt }
            .filter { seen.insert($0.id).inserted }.prefix(max(0, maxItems)))
    }

    func read(topic: NewsTopic? = nil, now: Date = Date()) throws -> [Article] {
        do {
            let items = try JSONDecoder().decode([Article].self, from: Data(contentsOf: file))
            return valid(items, now: now).filter { topic == nil || $0.topic == topic }
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    func store(_ items: [Article], now: Date = Date()) throws {
        let merged = try valid(items + read(now: now), now: now)
        try PrivateSecretsFile.replace(JSONEncoder().encode(merged), at: file)
    }
}

enum NewsSpeechFormatter {
    static func clean(_ text: String) -> String {
        var result = text
        for pattern in [#"(?is)<(script|style)\b[^>]*>.*?</\1\s*>"#, #"<[^>]+>"#,
                        #"\[([^\]]+)\]\([^)]+\)"#, #"(?i)\b(?:https?://|www\.)\S+"#] {
            result = result.replacingOccurrences(of: pattern, with: pattern.hasPrefix("\\[") ? "$1" : " ",
                                                 options: .regularExpression)
        }
        for (entity, value) in [("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"),
                                ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func speech(title: String, body: String = "") -> String {
        let heading = clean(title)
        let article = clean(body)
        guard !article.isEmpty, !heading.isEmpty else { return heading + article }
        return heading + (heading.last.map { ".!?…".contains($0) } == true ? " " : ". ") + article
    }
}
