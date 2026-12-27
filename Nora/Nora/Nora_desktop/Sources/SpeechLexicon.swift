import Foundation

enum SpeechLexicon {
    static let builtInPhrases = [
        "Нора", "Норочка", "открой", "закрой", "ютуб", "YouTube", "Safari", "Finder",
        "Telegram", "телеграм", "таймер", "напоминание", "заметка", "погода",
        "громкость", "пауза", "дальше", "скриншот", "загрузки", "рабочий стол",
        "который час", "что играет", "музыка", "браузер",
    ]

    static let maximumTerms = 64
    static let maximumTermLength = 100

    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/speech-lexicon.json")
    }

    static var customPhrases: [String] { (try? load(from: fileURL)) ?? [] }

    static var phrases: [String] { builtInPhrases + customPhrases }

    static var whisperPrompt: String? {
        let terms = customPhrases
        return terms.isEmpty ? nil : terms.joined(separator: ", ") + "."
    }

    enum ValidationError: LocalizedError {
        case tooManyTerms
        case termTooLong

        var errorDescription: String? {
            switch self {
            case .tooManyTerms: return "Можно сохранить до \(SpeechLexicon.maximumTerms) слов и фраз."
            case .termTooLong: return "Каждая строка должна быть не длиннее \(SpeechLexicon.maximumTermLength) символов."
            }
        }
    }

    static func load(from url: URL) throws -> [String] {
        do {
            let terms = try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
            return try normalize(terms)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    static func save(_ text: String, to url: URL) throws {
        let terms = try normalize(text.split(whereSeparator: \.isNewline).map(String.init))
        _ = try load(from: url)
        try PrivateSecretsFile.replace(JSONEncoder().encode(terms), at: url)
    }

    private static func normalize(_ terms: [String]) throws -> [String] {
        var seen = Set(builtInPhrases.map { $0.lowercased() })
        var cleaned: [String] = []
        for term in terms {
            let value = term.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !value.isEmpty, seen.insert(value.lowercased()).inserted else { continue }
            guard value.count <= maximumTermLength else { throw ValidationError.termTooLong }
            cleaned.append(value)
        }
        guard cleaned.count <= maximumTerms else { throw ValidationError.tooManyTerms }
        return cleaned
    }

    /// Уточнение может исправить слова, но совпадающий обрывок не должен
    /// выкидывать уже распознанное начало или конец команды.
    static func preferredTranscript(native: String, alternate: String?) -> String {
        let original = native.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = alternate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        func words(in phrase: String) -> [Substring] {
            phrase.precomposedStringWithCanonicalMapping.lowercased()
                .split { !$0.isLetter && !$0.isNumber }
        }

        let candidateWords = words(in: candidate)
        guard !candidateWords.isEmpty else { return original }

        let originalWords = words(in: original)
        if candidateWords.count < originalWords.count,
           originalWords.starts(with: candidateWords) ||
           originalWords.suffix(candidateWords.count).elementsEqual(candidateWords) {
            return original
        }
        return candidate
    }

    /// Склеивает уже сказанное и новый кусок, не повторяя одно и то же дважды.
    static func join(_ base: String, _ next: String) -> String {
        let head = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = next.trimmingCharacters(in: .whitespacesAndNewlines)
        if tail.isEmpty { return head }
        if head.isEmpty { return tail }
        if tail.hasPrefix(head) { return tail }
        if head.hasSuffix(tail) { return head }
        return head + " " + tail
    }
}

