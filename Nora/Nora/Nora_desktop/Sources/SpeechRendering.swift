import Foundation

enum SpeechRendering {
    static let sample = "Привет, я Нора! Хочешь услышать мой голос? Сейчас открою каталог и напомню про договор."

    private static let specialStress: [String: String] = [
        "нора": "н+ора", "норы": "н+оры", "норе": "н+оре", "нору": "н+ору",
        "норой": "н+орой", "норою": "н+орою",
        "звонит": "звон+ит", "звонишь": "звон+ишь", "звонят": "звон+ят",
        "позвонит": "позвон+ит", "позвонишь": "позвон+ишь", "позвонят": "позвон+ят",
        "включит": "включ+ит", "включишь": "включ+ишь", "включат": "включ+ат",
        "договор": "догов+ор", "договоры": "догов+оры",
        "каталог": "катал+ог", "каталога": "катал+ога", "каталоги": "катал+оги",
        "квартал": "кварт+ал", "квартала": "кварт+ала", "кварталы": "кварт+алы",
        "торты": "т+орты", "торта": "т+орта", "тортов": "т+ортов",
        "жалюзи": "жалюз+и", "баловать": "балов+ать", "облегчить": "облегч+ить",
    ]

    private static let words = try? NSRegularExpression(pattern: #"[А-Яа-яЁё+]+"#)
    private static let phraseEnd = try? NSRegularExpression(pattern: #"(?<=[.!?…])[»”")\]]*(?=\s|$)|\r?\n[ \t\r]*\n+"#)

    static func withStress(_ text: String) -> String {
        let markedText = text.replacingOccurrences(of: "([АЕЁИОУЫЭЮЯаеёиоуыэюя])\u{0301}",
                                                   with: "+$1", options: .regularExpression)
        var output = markedText
        let matches = words?.matches(in: markedText, range: NSRange(markedText.startIndex..., in: markedText)) ?? []
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else { continue }
            let word = String(output[range])
            if word.contains("+") { continue }
            let lower = word.lowercased()
            guard let pronounced = specialStress[lower] else { continue }
            if pronounced.hasPrefix("н+ор"), word == lower { continue }
            let marked: String
            if word == word.uppercased() {
                marked = pronounced.uppercased()
            } else if word.first?.isUppercase == true {
                marked = pronounced.prefix(1).uppercased() + pronounced.dropFirst()
            } else {
                marked = pronounced
            }
            output.replaceSubrange(range, with: marked)
        }
        return output
    }

    static func phrases(_ text: String) -> [String] {
        var start = text.startIndex
        var result: [String] = []
        let matches = phraseEnd?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        let boundaries = matches.compactMap { Range($0.range, in: text)?.upperBound }
        for end in boundaries + [text.endIndex] {
            let phrase = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !phrase.isEmpty { result.append(phrase) }
            start = end
        }
        return result
    }

    static func systemProsody(for phrase: String) -> (pitch: Float, pause: TimeInterval) {
        let ending = phrase.last(where: { !("»”\")]".contains($0) || $0.isWhitespace) })
        switch ending {
        case "?": return (0.04, 0.23)
        case "!": return (0.06, 0.20)
        case "…": return (-0.02, 0.27)
        default: return (0, 0.16)
        }
    }
}
