import Foundation

struct ReminderSchedule: Equatable {
    let text: String
    let due: Date
    let weekly: Weekly?

    struct Weekly: Codable, Equatable {
        let weekday: Int
        let hour: Int
        let minute: Int

        func next(after date: Date, calendar: Calendar = .current) -> Date? {
            guard (1...7).contains(weekday), (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
            let time = DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday)
            return calendar.nextDate(after: date, matching: time, matchingPolicy: .nextTimePreservingSmallerComponents)
        }
    }

    enum Command {
        case draft(String)
        case save
        case cancel
    }

    private static let commandPrefix = try? NSRegularExpression(
        pattern: #"^(?:нора[\s,.!?]+)?напомни(?:ть)?(?:[\s,:]+|$)"#, options: .caseInsensitive)

    static func command(_ text: String) -> Command? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = NSRange(raw.startIndex..., in: raw)
        if let match = commandPrefix?.firstMatch(in: raw, range: full), let prefix = Range(match.range, in: raw) {
            return .draft(String(raw[prefix.upperBound...]))
        }
        let plain = raw.replacingOccurrences(of: #"[.!?,]"#, with: " ", options: .regularExpression)
            .lowercased().split(whereSeparator: \.isWhitespace)
        let words = (plain.first == "нора" ? plain.dropFirst() : plain[...]).joined(separator: " ")
        switch words {
        case "сохрани напоминание", "подтверди напоминание": return .save
        case "отмени напоминание": return .cancel
        default: return nil
        }
    }

    enum ParseResult: Equatable {
        case scheduled(ReminderSchedule)
        case invalid
        case unspecified
    }

    private static let weekdays = ["воскресенье": 1, "понедельник": 2, "вторник": 3,
                                   "среду": 4, "среда": 4, "четверг": 5,
                                   "пятницу": 6, "пятница": 6, "субботу": 7, "суббота": 7]
    private static let relative = try? NSRegularExpression(
        pattern: #"^через\s+([0-9]+|[а-яё]+(?:\s+[а-яё]+)?)\s+(секунд(?:у|ы)?|минут(?:у|ы)?|час(?:а|ов)?|день|дня|дней)\b[\s,:—]*(.*)$"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let singleUnit = try? NSRegularExpression(
        pattern: #"^через\s+(секунду|минуту|час|день)(?:[\s,:—]+(.*)|$)"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let calendarTime = try? NSRegularExpression(
        pattern: #"^(сегодня|завтра|послезавтра|(?:каждый|каждую|каждое|в)\s+[а-яё]+)\s+в\s+([0-9]{1,2}(?::[0-9]{2})?|двадцать\s+(?:один|два|три)|ноль|один|два|три|четыре|пять|шесть|семь|восемь|девять|десять|одиннадцать|двенадцать|тринадцать|четырнадцать|пятнадцать|шестнадцать|семнадцать|восемнадцать|девятнадцать|двадцать)(?:\s+(утра|дня|вечера|ночи)\b)?(?:[\s,;—]+(.*)|$)"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let calendarDay = try? NSRegularExpression(
        pattern: #"^(сегодня|завтра|послезавтра|(?:каждый|каждую|каждое|в)\s+[а-яё]+)(?:[\s,:—]+(.*)|$)"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    private static let trailing = try? NSRegularExpression(
        pattern: #"\s+(через\s+(?:(?:[0-9]+|[а-яё]+(?:\s+[а-яё]+)?)\s+)?(?:секунд(?:у|ы)?|минут(?:у|ы)?|час(?:а|ов)?|день|дня|дней)|(?:сегодня|завтра|послезавтра|(?:каждый|каждую|каждое|в)\s+(?:воскресенье|понедельник|вторник|среду|четверг|пятницу|субботу))(?:\s+в\s+(?:[0-9]+(?::[0-9]+)?|(?:двадцать\s+)?[а-яё]+)(?:\s+(?:утра|дня|вечера|ночи))?)?)\s*[.!?]?$"#,
        options: .caseInsensitive)

    static func parse(_ raw: String, now: Date, calendar: Calendar) -> ParseResult {
        let body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = leading(body, now: now, calendar: calendar)
        guard result == .unspecified else { return result }
        let full = NSRange(body.startIndex..., in: body)
        guard let match = trailing?.firstMatch(in: body, range: full),
              let suffix = Range(match.range, in: body) else { return .unspecified }
        let text = body[..<suffix.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .invalid }
        return leading(part(1, of: match, in: body) + " " + text, now: now, calendar: calendar)
    }

    private static func leading(_ body: String, now: Date, calendar: Calendar) -> ParseResult {
        let range = NSRange(body.startIndex..., in: body)
        if let match = relative?.firstMatch(in: body, range: range) {
            guard let count = number(part(1, of: match, in: body)) else { return .invalid }
            return after(count, unit: part(2, of: match, in: body), text: part(3, of: match, in: body),
                         now: now, calendar: calendar)
        }
        if let match = singleUnit?.firstMatch(in: body, range: range) {
            return after(1, unit: part(1, of: match, in: body), text: part(2, of: match, in: body),
                         now: now, calendar: calendar)
        }
        if let match = calendarTime?.firstMatch(in: body, range: range) {
            let time = part(2, of: match, in: body).split(separator: ":")
            guard let hour = time.first.flatMap({ number(String($0)) }) else { return .invalid }
            let minute = time.count == 2 ? (Int(time[1]) ?? -1) : 0
            let dayPart = part(3, of: match, in: body).lowercased()
            let midnight = hour == 12 && dayPart == "ночи"
            let afternoon = (1..<12).contains(hour) && (dayPart == "дня" || dayPart == "вечера")
            let resolvedHour = midnight ? 0 : afternoon ? hour + 12 : hour
            return on(part(1, of: match, in: body), hour: resolvedHour, minute: minute,
                      text: part(4, of: match, in: body), nextDay: midnight, now: now, calendar: calendar)
        }
        if let match = calendarDay?.firstMatch(in: body, range: range) {
            let text = part(2, of: match, in: body)
            let day = part(1, of: match, in: body)
            if day.lowercased().hasPrefix("в "), weekdays[String(day.split(whereSeparator: \.isWhitespace).last ?? "").lowercased()] == nil {
                return .unspecified
            }
            let words = text.lowercased().split(whereSeparator: \.isWhitespace)
            if words.count >= 2, words[0] == "в",
               words[1].first?.isNumber == true || number(String(words[1])) != nil { return .invalid }
            return on(day, hour: 9, minute: 0, text: text, now: now, calendar: calendar)
        }
        return body.lowercased().split(whereSeparator: \.isWhitespace).first == "через" ? .invalid : .unspecified
    }

    private static func after(_ count: Int, unit: String, text: String, now: Date, calendar: Calendar) -> ParseResult {
        let unit = unit.lowercased()
        let component: Calendar.Component
        if unit.hasPrefix("секунд") { component = .second }
        else if unit.hasPrefix("минут") { component = .minute }
        else if unit.hasPrefix("час") { component = .hour }
        else { component = .day }
        guard count > 0, count <= Int32.max, !text.isEmpty,
              let due = calendar.date(byAdding: component, value: count, to: now), due > now else { return .invalid }
        return .scheduled(.init(text: text, due: due, weekly: nil))
    }

    private static func on(_ day: String, hour: Int, minute: Int, text: String, nextDay: Bool = false,
                           now: Date, calendar: Calendar) -> ParseResult {
        guard (0..<24).contains(hour), (0..<60).contains(minute), !text.isEmpty else { return .invalid }
        let day = day.lowercased()
        if let offset = ["сегодня": 0, "завтра": 1, "послезавтра": 2][day] {
            guard let start = calendar.date(byAdding: .day, value: offset + (nextDay ? 1 : 0), to: calendar.startOfDay(for: now)),
                  let due = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start),
                  calendar.isDate(due, inSameDayAs: start), due > now else { return .invalid }
            return .scheduled(.init(text: text, due: due, weekly: nil))
        }
        let words = day.split(whereSeparator: \.isWhitespace)
        guard words.count == 2, let weekday = weekdays[String(words[1])] else { return .invalid }
        let weekly = Weekly(weekday: nextDay ? weekday % 7 + 1 : weekday, hour: hour, minute: minute)
        guard let due = weekly.next(after: now, calendar: calendar) else { return .invalid }
        return .scheduled(.init(text: text, due: due, weekly: words[0] == "в" ? nil : weekly))
    }

    private static func part(_ index: Int, of match: NSTextCheckingResult, in text: String) -> String {
        guard let range = Range(match.range(at: index), in: text) else { return "" }
        return text[range].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func number(_ text: String) -> Int? {
        if let value = Int(text) { return value }
        let single = ["ноль": 0, "один": 1, "одну": 1, "одна": 1, "два": 2, "две": 2, "три": 3, "четыре": 4,
                      "пять": 5, "шесть": 6, "семь": 7, "восемь": 8, "девять": 9, "десять": 10,
                      "одиннадцать": 11, "двенадцать": 12, "тринадцать": 13, "четырнадцать": 14,
                      "пятнадцать": 15, "шестнадцать": 16, "семнадцать": 17, "восемнадцать": 18, "девятнадцать": 19]
        let tens = ["двадцать": 20, "тридцать": 30, "сорок": 40, "пятьдесят": 50, "шестьдесят": 60,
                    "семьдесят": 70, "восемьдесят": 80, "девяносто": 90]
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if words.count == 1 { return single[words[0]] ?? tens[words[0]] }
        if words.count == 2, let first = tens[words[0]], let second = single[words[1]], (1...9).contains(second) {
            return first + second
        }
        return nil
    }
}
