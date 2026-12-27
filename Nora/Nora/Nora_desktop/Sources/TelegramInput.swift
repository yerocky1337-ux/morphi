import Foundation

struct TelegramInput {
    enum Kind: String, CaseIterable {
        case note, buy, todo, timer, remind, alarm, event

        var prompt: String {
            switch self {
            case .note: return "Пришлите текст заметки — до 500 знаков."
            case .buy: return "Что добавить в покупки? Пришлите название — до 500 знаков."
            case .todo: return "Пришлите название дела — до 500 знаков."
            case .timer: return "На сколько минут поставить таймер? Введите число от 1 до 1440."
            case .remind: return "Пришлите число минут и текст. Например: 30 Проверить духовку. Срок: от 1 до 10080 минут."
            case .alarm: return "Пришлите время по часам Mac и название. Например: 07:30 Подъём. Будильник однократный; Mac и Nora должны работать."
            case .event: return "Пришлите дату и название события на весь день. Например: 2026-12-20 Встреча. Формат даты: ГГГГ-ММ-ДД."
            }
        }
    }

    enum Submission {
        case command(String), invalid(String), expired
    }

    private struct Pending { let kind: Kind; let owner: Int64; let generation: Int; let expires: Date }
    private var pending: Pending?
    var active: Bool { pending != nil }

    mutating func begin(_ kind: Kind, owner: Int64, generation: Int, now: Date = Date()) -> String {
        pending = Pending(kind: kind, owner: owner, generation: generation, expires: now.addingTimeInterval(300))
        return kind.prompt + "\n\nВвод доступен 5 минут. Отмена: /cancel"
    }

    mutating func cancel() { pending = nil }

    mutating func submit(_ raw: String, owner: Int64, generation: Int, now: Date = Date()) -> Submission? {
        guard let pending else { return nil }
        guard pending.owner == owner, pending.generation == generation, pending.expires > now else {
            self.pending = nil
            return .expired
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.valid(text, kind: pending.kind) else { return .invalid(pending.kind.prompt) }
        self.pending = nil
        return .command("/\(pending.kind.rawValue) " + text)
    }

    private static func body(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 500 && !text.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0) && $0 != "\n"
        }
    }

    private static func valid(_ text: String, kind: Kind) -> Bool {
        switch kind {
        case .note, .buy, .todo: return body(text)
        case .timer: return Int(text).map { (1...1440).contains($0) } ?? false
        case .remind, .alarm, .event:
            let parts = text.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2, body(String(parts[1])) else { return false }
            let value = String(parts[0])
            if kind == .remind { return Int(value).map { (1...10080).contains($0) } ?? false }
            if kind == .alarm {
                guard value.range(of: "^[0-9]{2}:[0-9]{2}$", options: .regularExpression) != nil else { return false }
                let clock = value.split(separator: ":").compactMap { Int($0) }
                return clock.count == 2 && (0...23).contains(clock[0]) && (0...59).contains(clock[1])
            }
            guard value.range(of: "^(20[0-9]{2}|2100)-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil else { return false }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd"
            formatter.isLenient = false
            guard let date = formatter.date(from: value) else { return false }
            return formatter.string(from: date) == value
        }
    }
}
