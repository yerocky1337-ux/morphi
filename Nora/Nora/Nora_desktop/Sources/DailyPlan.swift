import Foundation

struct DailyPlan: Codable {
    private(set) var marks: [String: Set<Date>] = [:]
    private(set) var focus: [Date: Int] = [:]
    private(set) var completed: [String: Date] = [:]
    var lastNudge: Date?
    var nudges = 0

    mutating func record(_ name: String, date: Date, calendar: Calendar) -> Bool {
        let key = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.count <= 64, marks[key] != nil || marks.count < 50 else { return false }
        let today = calendar.startOfDay(for: date)
        return marks[key, default: []].insert(today).inserted
    }

    mutating func remove(_ name: String) { marks[name] = nil }
    mutating func finishFocus(minutes: Int, date: Date, calendar: Calendar) {
        let day = calendar.startOfDay(for: date)
        focus[day, default: 0] += min(180, max(0, minutes))
    }
    mutating func finishTodo(id: String, date: Date?) { completed[id] = date }

    func streak(_ name: String, on date: Date, calendar: Calendar) -> Int {
        guard let days = marks[name] else { return 0 }
        var current = calendar.startOfDay(for: date)
        if !days.contains(current) { current = calendar.date(byAdding: .day, value: -1, to: current) ?? current }
        var count = 0
        while days.contains(current), let prior = calendar.date(byAdding: .day, value: -1, to: current), prior < current {
            count += 1
            current = prior
        }
        return count
    }

    func week(_ name: String, on date: Date, calendar: Calendar) -> Int {
        let end = calendar.startOfDay(for: date)
        let start = calendar.date(byAdding: .day, value: -6, to: end) ?? end
        return marks[name]?.filter { $0 >= start && $0 <= end }.count ?? 0
    }

    static func nudge(at now: Date, last: Date?, count: Int, quiet: Bool, calendar: Calendar) -> Bool {
        !quiet && count < 3 && (9..<20).contains(calendar.component(.hour, from: now))
            && now.timeIntervalSince(last ?? .distantPast) >= 7200
    }

    enum Mood: String, CaseIterable {
        case energy = "Бодрое", calm = "Спокойное", study = "Для работы"
        case party = "Вечеринка", night = "Ночная поездка", heart = "Для двоих"
        var terms: [String] {
            switch self {
            case .energy: return ["dance", "pop", "house", "энерг", "бодр", "рок", "rock", "gym", "трениров", "драйв", "танц", "techno"]
            case .calm: return ["relax", "сон", "sleep", "chill", "акуст", "тих", "вечер", "спокой", "acoustic"]
            case .party: return ["party", "club", "disco", "rave", "вечерин", "диско", "клуб", "ремикс", "remix"]
            case .night: return ["drive", "night", "ноч", "дорог", "трасс", "synthwave", "trap", "phonk", "фонк"]
            case .heart: return ["love", "with you", "вдвоём", "вдвоем", "люб", "вместе", "сердц", "поцелуй"]
            case .study: return ["фокус", "учеб", "работ", "lofi", "lo-fi", "focus", "piano", "instrumental", "ambient"]
            }
        }
        func score(_ description: String, liked: Bool, heard: Double) -> Double {
            let text = description.lowercased().replacingOccurrences(of: "ё", with: "е")
            let matched = terms.contains { text.contains($0) }
            let opposite = Mood.allCases.contains { mood in mood != self && mood.terms.contains { text.contains($0) } }
            return (matched ? 8 : opposite ? -6 : 0) + (liked ? 2 : 0) + min(2, max(0, heard / 600))
        }
    }

    static func mood(_ input: String) -> Mood? {
        let text = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for mood in Mood.allCases {
            for verb in ["включи ", "включи что-то ", "включи что-нибудь ", "включи музыку ", "поставь "] {
                if text == verb + mood.rawValue.lowercased() { return mood }
            }
        }
        return nil
    }

    static func alert(_ value: Double, cap: Double) -> Int {
        guard value.isFinite, cap.isFinite, cap > 0 else { return 0 }
        return value >= cap ? 100 : value >= cap * 0.8 ? 80 : 0
    }
}
