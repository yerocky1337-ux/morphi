import Foundation

final class NoraCharacter {
    static let shared = NoraCharacter(defaults: .standard)
    private let defaults: UserDefaults
    private let key = "nora_character_stats_v1"
    private let enabledKey = "nora_character_learning"

    private struct Stats: Codable {
        var samples = 0
        var length = 0.5
        var formal = 0.5
        var emoji = 0.0
        var conversational = 0.5
        var lengthPreference: String?
        var addressPreference: String?
        var noEmoji = false
    }

    init(defaults: UserDefaults) { self.defaults = defaults }

    var enabled: Bool {
        get { defaults.object(forKey: enabledKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: enabledKey) }
    }

    private var stats: Stats {
        get { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Stats.self, from: $0) } ?? Stats() }
        set { if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: key) } }
    }

    func reset() { defaults.removeObject(forKey: key) }

    func learn(_ text: String) {
        guard enabled else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 600, !clean.hasPrefix("/") else { return }
        let normalized = clean.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        var state = stats
        switch normalized {
        case "покороче", "отвечай покороче", "отвечай кратко": state.lengthPreference = "short"
        case "подробнее", "отвечай подробнее": state.lengthPreference = "long"
        case "без эмодзи", "не используй эмодзи": state.noEmoji = true
        case "можно эмодзи", "используй эмодзи": state.noEmoji = false
        case "на ты", "обращайся на ты": state.addressPreference = "informal"
        case "на вы", "обращайся на вы": state.addressPreference = "formal"
        default: break
        }
        func blend(_ old: Double, _ sample: Double) -> Double { min(1, max(0, old * 0.9 + sample * 0.1)) }
        let words = clean.split(whereSeparator: { $0.isWhitespace }).count
        let tokens = Set(normalized.split(whereSeparator: { !$0.isLetter }).map(String.init))
        state.length = blend(state.length, words > 25 ? 1 : 0)
        state.formal = blend(state.formal, !tokens.isDisjoint(with: ["вы", "ваш", "ваша", "вам"]) ? 1 : 0)
        state.emoji = blend(state.emoji, clean.unicodeScalars.contains { $0.properties.isEmojiPresentation } ? 1 : 0)
        state.conversational = blend(state.conversational, !tokens.isDisjoint(with: ["привет", "спасибо", "пожалуйста", "ага"]) ? 1 : 0)
        state.samples = min(100, state.samples + 1)
        stats = state
    }

    var instruction: String {
        guard enabled else { return "" }
        let state = stats
        var parts = ["Сохраняй собственный тёплый и любознательный стиль, уважай самостоятельность человека. Без эмоционального давления. Безопасность и контекст важнее привычек."]
        if state.lengthPreference == "short" { parts.append("Предпочтительны краткие ответы.") }
        else if state.lengthPreference == "long" { parts.append("Предпочтительны подробные ответы, когда это уместно.") }
        else if state.samples >= 5 && state.length < 0.25 { parts.append("Обычно отвечай кратко.") }
        if state.addressPreference == "formal" { parts.append("Обращайся на вы.") }
        else if state.addressPreference == "informal" { parts.append("Обращайся на ты.") }
        else if state.samples >= 10 && state.formal > 0.8 { parts.append("Предпочтительно обращаться на вы.") }
        if state.noEmoji { parts.append("Не используй эмодзи.") }
        else if state.samples >= 10 && state.emoji > 0.65 { parts.append("Допускай редкие эмодзи, когда это уместно.") }
        if state.samples >= 10 && state.conversational > 0.7 { parts.append("Используй естественную разговорную речь.") }
        return parts.joined(separator: " ")
    }

    var summary: String {
        let state = stats
        guard state.samples > 0 else { return "Пока нет наблюдений о манере общения." }
        var parts: [String] = []
        if state.lengthPreference == "short" { parts.append("кратко") }
        if state.lengthPreference == "long" { parts.append("подробнее") }
        if state.addressPreference == "formal" { parts.append("на вы") }
        if state.addressPreference == "informal" { parts.append("на ты") }
        if state.noEmoji { parts.append("без эмодзи") }
        return parts.isEmpty ? "Учитываются обезличенные признаки общения." : "Учтено: " + parts.joined(separator: ", ") + "."
    }
}
