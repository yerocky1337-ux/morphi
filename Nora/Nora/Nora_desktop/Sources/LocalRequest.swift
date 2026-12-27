import Foundation

/// Разбираем только прямую просьбу. Упоминание действия в вопросе, цитате или заметке
/// не должно запускать его. Сохранение и ответ пользователю остаются в Monitor.
enum LocalRequest: Equatable {
    case alarm(Date, daily: Bool)
    case alarmList
    case timer(Int)
    case note(String), todo(String), shopping(String)
    case clock
    case clarify(Question)
    case invalid(Question, String)

    var question: Question? {
        switch self {
        case .clarify(let question), .invalid(let question, _): return question
        default: return nil
        }
    }

    enum Question {
        case alarm, dailyAlarm, timer
        var prompt: String {
            switch self {
            case .alarm: return "На какое время поставить будильник? Например, 17:30 или завтра в 7 утра."
            case .dailyAlarm: return "Во сколько будить вас каждый день?"
            case .timer: return "На сколько поставить таймер? Например, на 10 минут."
            }
        }
    }

    /// Приветствие и вежливые вводные слова снимаем только в начале.
    /// Внутри заметок остаются оригинальные регистр, числа и знаки препинания.
    static func body(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(?:(?:нора|норочка|эй|слушай|пожалуйста|плиз|будь добра|можешь(?: ли)?(?: ты)?|прошу тебя)[\s,!.:]+)+"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
    }

    static func parse(_ raw: String, after question: Question? = nil, now: Date = Date(),
                      calendar: Calendar = .current) -> Self? {
        let source = body(raw)
        guard !source.isEmpty else { return nil }
        let text = source.lowercased().replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: #"[,\s]+пожалуйста\b[,\s]*"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?")))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if ["который час", "сколько времени", "сколько сейчас времени", "время"].contains(text) { return .clock }
        if ["покажи будильники", "список будильников", "мои будильники", "какие у меня будильники",
            "на сколько стоит будильник", "во сколько будильник", "когда будильник",
            "когда следующий будильник", "какие будильники включены"].contains(text) { return .alarmList }

        func payload(_ pattern: String) -> String? {
            guard let match = source.range(of: "^" + pattern + #"[\s,:—]+"#, options: [.caseInsensitive, .regularExpression]) else { return nil }
            let value = source[match.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        if let value = payload(#"(?:(?:добавь|запиши|создай|сделай|сохрани)(?: мне)? (?:новую )?заметку|(?:запиши|добавь|сохрани) в заметки)"#) {
            return .note(value)
        }
        if let value = payload(#"(?:(?:добавь|запиши|создай|поставь)(?: мне)? (?:дело|задачу|в дела|в задачи|в список дел)|задача:|дело:)"#) {
            return .todo(value)
        }
        if let value = payload(#"(?:(?:добавь|запиши|внеси)(?: мне)? в (?:список покупок|покупки)|в список покупок)"#) {
            return .shopping(value)
        }

        // Не исполняем первую половину составного поручения отдельно от второй.
        guard !isCompound(text) else { return nil }
        let clean = text.replacingOccurrences(
            of: #"(?:^| )(?:во? (?:разделе|вкладке|приложении) [«"“]?(?:будильник(?:и)?|таймер(?:ы)?|нора)[»"”]?|в норе)(?= |$)"#,
            with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let verb = #"(?:(?:поставь|поставить|заведи|завести|установи|установить|создай|добавь|настрой|включи|включить|запусти|запустить|сделай)(?:-ка)?(?: мне)? )?"#
        func rest(_ pattern: String) -> String? {
            guard let prefix = clean.range(of: "^" + pattern + #"(?=$|[\s,:])"#, options: .regularExpression) else { return nil }
            return clean[prefix.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " ,:"))
        }

        if let value = rest(verb + "ежедневный будильник") {
            return alarmRequest(value, daily: true, now: now, calendar: calendar)
        }
        if let value = rest("(?:" + verb + #"(?:(?:новый|обычный) )?будильник|(?:разбуди|буди)(?: меня)?)"#) {
            if value.isEmpty { return .clarify(.alarm) }
            return alarmRequest(value, now: now, calendar: calendar)
        }
        if let value = rest(verb + "таймер") {
            if value.isEmpty { return .clarify(.timer) }
            return timerRequest(value)
        }
        // Только короткий ответ на реальный вопрос Норы, в том же разговоре.
        if let question, clean.count <= 64 {
            switch question {
            case .alarm, .dailyAlarm:
                let result = alarmRequest(clean, daily: question == .dailyAlarm, now: now, calendar: calendar)
                if case .alarm = result { return result }
            case .timer:
                let result = timerRequest(clean)
                if case .timer = result { return result }
            }
        }
        return nil
    }

    private static func alarmRequest(_ value: String, daily requestedDaily: Bool = false, now: Date, calendar: Calendar) -> Self {
        var daily = requestedDaily
        var invalid: Self { .invalid(daily ? .dailyAlarm : .alarm, "Уточните время будильника. Например, «поставь будильник на 17:30» или «разбуди меня завтра в 7 утра».") }
        var parts = value.split(separator: " ").map(String.init)
        if !daily, parts.first == "через" {
            guard let seconds = duration(Array(parts.dropFirst()), assumeMinutes: false) else { return invalid }
            return .alarm(now.addingTimeInterval(Double(seconds)), daily: false)
        }
        if let index = parts.firstIndex(of: "ежедневно") {
            parts.remove(at: index)
            daily = true
        } else if let index = parts.firstIndex(of: "каждый"), parts.indices.contains(index + 1), parts[index+1] == "день" {
            parts.removeSubrange(index...index+1)
            daily = true
        }
        if daily && (parts.isEmpty || parts == ["на"]) { return .clarify(.dailyAlarm) }
        var offset: Int?
        for (day, distance) in ["сегодня": 0, "завтра": 1, "послезавтра": 2] {
            if let index = parts.firstIndex(of: day) {
                guard offset == nil, !daily else { return invalid }
                parts.remove(at: index)
                offset = distance
            }
        }
        while let first = parts.first, ["мне", "на", "в", "к", "ровно"].contains(first) { parts.removeFirst() }
        var period: String?
        if let last = parts.last, ["утра", "дня", "вечера", "ночи"].contains(last) {
            period = parts.removeLast()
        }
        guard let (baseHour, minute) = clockTime(parts) else { return invalid }
        var hour = baseHour
        if let period {
            guard (1...12).contains(hour) else { return invalid }
            if period == "вечера" || period == "дня" { hour = hour % 12 + 12 }
            else if hour == 12 { hour = 0 }
        }
        let day = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: offset ?? 0, to: day),
              let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start,
                                       matchingPolicy: .strict, repeatedTimePolicy: .first),
              calendar.isDate(date, inSameDayAs: start) else { return invalid }
        if date > now { return .alarm(date, daily: daily) }
        guard offset == nil else { return .invalid(.alarm, "Сегодня это время уже прошло. Напишите другое время или, например, «завтра в 7 утра».") }
        guard let next = AlarmSchedule.nextOccurrence(of: date, after: now, calendar: calendar) else { return invalid }
        return .alarm(next, daily: daily)
    }

    private static func clockTime(_ parts: [String]) -> (Int, Int)? {
        let full = parts.joined(separator: " ")
        if let pair = AlarmSchedule.parseTime(full) { return pair }
        if full == "полночь" { return (0, 0) }
        if full == "полдень" { return (12, 0) }
        func number(_ slice: ArraySlice<String>) -> Int? { ReminderSchedule.number(slice.joined(separator: " ")) }
        var words = parts[...]
        if let last = words.last, ["минут", "минуты", "минута"].contains(last) {
            guard words.count >= 3 else { return nil }
            words = words.dropLast()
        }
        if let index = words.firstIndex(where: { ["час", "часа", "часов"].contains($0) }) {
            let tail = words[(index+1)...]
            guard let h = number(words[..<index]), let m = tail.isEmpty ? 0 : number(tail),
                  (0...23).contains(h), (0...59).contains(m) else { return nil }
            return (h, m)
        }
        if let h = number(words), (0...23).contains(h) { return (h, 0) }
        // Числа словами в диктовке, например «семь тридцать» или «двадцать один сорок пять».
        guard words.count >= 2, words.count <= 4 else { return nil }
        for split in [2, 1] where split < words.count {
            if let h = number(words.prefix(split)), let m = number(words.dropFirst(split)),
               (0...23).contains(h), (0...59).contains(m) { return (h, m) }
        }
        return nil
    }

    private static func timerRequest(_ raw: String) -> Self {
        var parts = raw.split(separator: " ").map(String.init)
        if let prefix = parts.first, ["на", "через"].contains(prefix) { parts.removeFirst() }
        guard let seconds = duration(parts, assumeMinutes: true) else {
            return .invalid(.timer, "Уточните длительность таймера. Например, «таймер на 1 час 15 минут».")
        }
        return .timer(seconds)
    }

    private static func duration(_ parts: [String], assumeMinutes: Bool) -> Int? {
        var words = parts[...]
        if words.count == 1, words.first == "полчаса" { return 1800 }
        if words.count == 1, assumeMinutes, let n = Int(words.first ?? ""), (1...(Int(Int32.max) / 60)).contains(n) { return n * 60 }
        var total = 0, previous = Int.max
        while !words.isEmpty {
            guard let end = words.firstIndex(where: { unit($0) != nil }), let multiplier = unit(words[end]),
                  multiplier < previous else { return nil }
            let prefix = words[..<end]
            let count = prefix.isEmpty ? 1 : ReminderSchedule.number(prefix.joined(separator: " "))
            guard let count, count > 0, count <= (Int(Int32.max) - total) / multiplier else { return nil }
            total += count * multiplier
            previous = multiplier
            words = words[(end+1)...]
            if words.first == "и", words.count > 1 { words = words.dropFirst() }
        }
        return total > 0 ? total : nil
    }

    private static func unit(_ word: String) -> Int? {
        if ["час", "часа", "часов", "ч"].contains(word) { return 3600 }
        if ["минута", "минуту", "минуты", "минут", "мин"].contains(word) { return 60 }
        if ["секунда", "секунду", "секунды", "секунд", "сек"].contains(word) { return 1 }
        return nil
    }

    /// В чате передаём помощнику только явные поручения на Mac. «Напиши код»,
    /// «что такое таймер» и цитаты остаются текстом. Каждый шаг требует согласия.
    static func requestsTools(_ raw: String) -> Bool {
        let text = body(raw).lowercased().replacingOccurrences(of: "ё", with: "е")
        guard !text.contains("\n"), !text.hasPrefix("не ") else { return false }
        let patterns = [
            #"^(?:открой|закрой|запусти|заверши|перейди|зайди|скачай|установи|переименуй|перемести|скопируй|распечатай|вставь|нажми|включи|выключи|отключи|переключи|отправь|поставь|заведи|разбуди)\s+"#,
            #"^(?:создай|измени|сохрани|добавь|запиши|удали|очисти|перенеси|отмени|найди|покажи|обнови|проверь|запланируй|сделай|настрой)\s+.*\b(?:файл|папк|документ|загрузк|рабоч(?:ем|ий) стол|скриншот|снимок экрана|окн|окно|вкладк|браузер|приложени|громкост|яркост|будильник|таймер|задач|дело|календар|событи|встреч|заметк|напоминани|покупк|плейлист|трек|музык|finder|mac\b|маке\b)"#,
            #"^(?:сколько места|сколько весит|что (?:у меня |сейчас )?на экране|что открыто на маке)\b"#
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    static func isCompound(_ text: String) -> Bool {
        text.range(of: #"\s(?:и(?: потом)?|а потом|затем|потом|после этого)\s+(?:поставь|разбуди|создай|добавь|включи|выключи|запусти|удали|открой|закрой|сделай|запиши|напомни|найди|отправь|покажи|установи|заведи)\b"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// Only these two local commands can be launched directly from the palette.
enum QuickPhrase: Equatable {
    case timer(Int)
    case reminder(ReminderSchedule)

    static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> Self? {
        guard !raw.isEmpty, raw.utf8.count <= 2048 else { return nil }
        if case .draft(let body) = ReminderSchedule.command(raw) {
            if case .scheduled(let schedule) = ReminderSchedule.parse(body, now: now, calendar: calendar) {
                return .reminder(schedule)
            }
            // A time without a message opens an empty editor, never a placeholder reminder.
            let marker = "QUICK_REMINDER"
            if case .scheduled(let schedule) = ReminderSchedule.parse(body + " " + marker, now: now, calendar: calendar),
               schedule.text == marker {
                return .reminder(.init(text: "", due: schedule.due, weekly: schedule.weekly))
            }
        }
        guard raw.localizedCaseInsensitiveContains("таймер"),
              case .timer(let seconds) = LocalRequest.parse(raw, now: now, calendar: calendar) else { return nil }
        return .timer(seconds)
    }
}
