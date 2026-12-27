import Foundation

// MARK: - Слово «Нора»

/// Фоновое слушание реагирует только на фразы со словом «Нора»:
/// «Нора, открой ютуб», «включи музыку, Нора», или просто «Нора» — и потом просьба.
enum WakeWord {

    /// Как распознавание пишет имя: «Нора», «Норочка», иногда «Лора» и «Нора,».
    private static let pattern = "(?<![а-яё])(нора|норочка|норушка|лора)(?![а-яё])"

    /// Просьба после слова «Нора». nil — Нору не звали; "" — позвали, но без просьбы.
    static func command(in raw: String) -> String? {
        let text = raw.lowercased()
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let range = Range(match.range, in: text) else { return nil }
        let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        // Берём то, что сказано после последнего «Нора»; если после пусто — то, что до него
        // («включи музыку, Нора»).
        let after = String(text[range.upperBound...]).trimmingCharacters(in: separators)
        if !after.isEmpty { return after }
        let before = String(text[..<range.lowerBound]).trimmingCharacters(in: separators)
        // Слишком длинное «до» — скорее разговор о Норе, а не обращение к ней.
        return before.split(separator: " ").count <= 8 ? before : ""
    }
}
