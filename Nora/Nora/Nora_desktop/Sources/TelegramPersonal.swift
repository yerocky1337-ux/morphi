import Foundation
import CryptoKit

enum TelegramPersonal {
    typealias Button = (title: String, command: String)
    private static let pageSize = 8
    private static let back: [Button] = [("‹ Главное меню", "/menu")]

    private static func target(_ index: Int, _ text: String) -> String {
        let hash = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(index):\(hash)"
    }

    private static func resolve(_ value: String, texts: [String]) -> Int? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let index = Int(parts[0]), texts.indices.contains(index),
              target(index, texts[index]) == value else { return nil }
        return index
    }

    private static func shopSnapshot(_ item: Monitor.ShopItem) -> String { item.name + "\u{0}" + (item.done ? "1" : "0") }
    private static func compact(_ text: String, limit: Int = 45) -> String {
        String(text.replacingOccurrences(of: "\n", with: " ").prefix(limit))
    }
    private static func validText(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 500 && !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0 != "\n" })
    }
    private static func pageRows(_ rows: [[Button]], page: Int, category: String) -> [[Button]] {
        let last = max(0, (rows.count - 1) / pageSize)
        let selected = max(0, min(page, last))
        var result = Array(rows.dropFirst(selected * pageSize).prefix(pageSize))
        var navigation: [Button] = []
        if selected > 0 { navigation.append(("‹ Назад", "/menu_\(category) \(selected - 1)")) }
        if selected < last { navigation.append(("Далее ›", "/menu_\(category) \(selected + 1)")) }
        if !navigation.isEmpty { result.append(navigation) }
        result.append(back)
        return result
    }
    private static func time(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
    private static func id(_ value: String) -> Bool { UUID(uuidString: value) != nil }

    private static func fingerprint<T: Encodable>(_ item: T) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(item) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func deletionPreview(command: String) -> (text: String, fingerprint: String)? {
        let parts = command.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard parts.count == 2 else { return nil }
        let name = String(parts[0]).lowercased()
        let value = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        let monitor = Monitor.shared
        switch name {
        case "/delete_note":
            guard let index = resolve(value, texts: monitor.notes) else { return nil }
            return ("Удалить заметку: \(compact(monitor.notes[index], limit: 400))?", value)
        case "/delete_reminder":
            guard id(value), let item = monitor.reminders.first(where: { $0.id == value }),
                  let hash = fingerprint(item) else { return nil }
            return ("Удалить напоминание «\(compact(item.text, limit: 400))» на \(time(item.due, format: "dd.MM.yyyy HH:mm"))?", hash)
        case "/delete_alarm":
            guard id(value), let item = monitor.alarms.first(where: { $0.id == value }),
                  let hash = fingerprint(item) else { return nil }
            return ("Удалить будильник «\(compact(item.label, limit: 400))» на \(time(item.time, format: "dd.MM.yyyy HH:mm"))?", hash)
        case "/delete_event":
            guard id(value), let item = monitor.events.first(where: { $0.id == value }),
                  let hash = fingerprint(item) else { return nil }
            return ("Удалить событие «\(compact(item.title, limit: 400))» на \(time(item.start, format: item.allDay ? "dd.MM.yyyy" : "dd.MM.yyyy HH:mm"))?", hash)
        default: return nil
        }
    }

    static func menu(category: String, page: Int = 0) -> (text: String, rows: [[Button]])? {
        let monitor = Monitor.shared
        var rows: [[Button]] = []
        var heading = ""
        var add: [Button] = []
        switch category {
        case "notes":
            heading = "Заметки · \(monitor.notes.count)\nОткройте запись или удалите её после подтверждения."
            add = [("＋ Заметка", "/input_note")]
            rows = monitor.notes.enumerated().map { index, text in
                let key = target(index, text)
                return [("📄 " + compact(text), "/note_view \(key)"), ("Удалить", "/delete_note \(key)")]
            }
        case "shopping":
            heading = "Покупки · \(monitor.shopping.count)\nНажмите на покупку, чтобы изменить отметку."
            add = [("＋ Покупка", "/input_buy")]
            rows = monitor.shopping.enumerated().map { index, item in
                let key = target(index, shopSnapshot(item))
                return [((item.done ? "✓ " : "○ ") + compact(item.name), "\(item.done ? "/shop_undo" : "/shop_done") \(key)")]
            }
        case "reminders":
            heading = "Напоминания · \(monitor.reminders.count)\nВремя указано по часам Mac."
            add = [("＋ Напоминание", "/input_remind")]
            rows = monitor.reminders.map { item in
                var row: [Button] = [((item.done ? "✓ " : "○ ") + compact(item.text, limit: 30) + " · " + time(item.due, format: "dd.MM HH:mm"), item.done ? "/reminder_view \(item.id)" : "/reminder_done \(item.id)")]
                row.append(("Удалить", "/delete_reminder \(item.id)"))
                return row
            }
        case "alarms":
            heading = "Будильники · \(monitor.alarms.count)\nДля срабатывания Nora и Mac должны работать."
            add = [("＋ Будильник", "/input_alarm")]
            rows = monitor.alarms.map { item in
                [("\(item.enabled ? "●" : "○") \(time(item.time, format: "HH:mm")) · \(compact(item.label, limit: 28))", "\(item.enabled ? "/alarm_off" : "/alarm_on") \(item.id)"),
                 ("Удалить", "/delete_alarm \(item.id)")]
            }
        case "calendar":
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            let end = calendar.date(byAdding: .day, value: 7, to: today) ?? today
            let events = monitor.events.filter { $0.start >= today && $0.start < end }.sorted { $0.start < $1.start }
            heading = "Календарь Nora · ближайшие 7 дней\nСобытий: \(events.count). Это локальный календарь Nora."
            add = [("＋ Событие на весь день", "/input_event")]
            rows = events.map { event in
                [("\(time(event.start, format: event.allDay ? "dd.MM" : "dd.MM HH:mm")) · \(compact(event.title, limit: 32))", "/event_view \(event.id)"),
                 ("Удалить", "/delete_event \(event.id)")]
            }
        default: return nil
        }
        if !add.isEmpty { rows.insert(add, at: 0) }
        if rows.isEmpty { heading += "\nПока пусто." }
        return (heading, pageRows(rows, page: page, category: category))
    }

    static func response(command: String) -> String? {
        let parts = command.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard let first = parts.first else { return nil }
        let name = String(first).lowercased()
        let value = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let monitor = Monitor.shared
        switch name {
        case "/note":
            guard validText(value) else { return "Введите текст заметки: /note Текст (до 500 знаков)." }
            monitor.addNote(value)
            if monitor.noteSaveError != nil { return "Не удалось сохранить заметку." }
            return "Заметка сохранена. /menu_notes — открыть список."
        case "/note_view", "/delete_note":
            guard let index = resolve(value, texts: monitor.notes) else { return "Запись изменилась или была удалена. Откройте /menu_notes заново." }
            if name == "/delete_note" {
                monitor.removeNote(at: index)
                return monitor.noteSaveError == nil ? "Заметка удалена." : "Не удалось удалить заметку."
            }
            return "Заметка:\n" + String(monitor.notes[index].prefix(3400))
        case "/buy":
            guard validText(value) else { return "Введите покупку: /buy Молоко (до 500 знаков)." }
            monitor.addShopItem(value)
            return "Добавлено в покупки. /menu_shopping — открыть список."
        case "/shop_done", "/shop_undo":
            guard let index = resolve(value, texts: monitor.shopping.map(shopSnapshot)) else { return "Покупка изменилась. Откройте /menu_shopping заново." }
            monitor.toggleShopItem(index, done: name == "/shop_done")
            return name == "/shop_done" ? "Отмечено как купленное." : "Возвращено в список покупок."
        case "/reminder_view", "/reminder_done", "/delete_reminder":
            guard id(value), let index = monitor.reminders.firstIndex(where: { $0.id == value }) else { return "Напоминание не найдено. Обновите список." }
            if name == "/delete_reminder" { monitor.removeReminder(index); return "Напоминание удалено." }
            if name == "/reminder_done" { monitor.setReminderDone(index, true); return "Напоминание отмечено выполненным." }
            return "Напоминание: \(String(monitor.reminders[index].text.prefix(500)))\n\(time(monitor.reminders[index].due, format: "dd.MM.yyyy HH:mm"))"
        case "/alarm":
            let input = value.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard input.count == 2, validText(String(input[1])),
                  input[0].range(of: "^[0-9]{2}:[0-9]{2}$", options: .regularExpression) != nil else { return "Формат: /alarm ЧЧ:ММ Название." }
            let clock = input[0].split(separator: ":").compactMap { Int($0) }
            guard clock.count == 2, (0...23).contains(clock[0]), (0...59).contains(clock[1]),
                  let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: clock[0], minute: clock[1]), matchingPolicy: .nextTime) else { return "Укажите корректное время: /alarm 07:30 Подъём." }
            monitor.addAlarm(at: next, label: String(input[1]), daily: false)
            return "Однократный будильник: \(time(next, format: "dd.MM HH:mm")). Mac и Nora должны работать."
        case "/alarm_on", "/alarm_off", "/delete_alarm":
            guard id(value), let index = monitor.alarms.firstIndex(where: { $0.id == value }) else { return "Будильник не найден. Обновите список." }
            if name == "/delete_alarm" { monitor.removeAlarm(index); return "Будильник удалён." }
            if name == "/alarm_on", monitor.alarms[index].time <= Date() { return "Время будильника прошло. Создайте новый." }
            monitor.setAlarmEnabled(index, name == "/alarm_on")
            return name == "/alarm_on" ? "Будильник включён." : "Будильник выключен."
        case "/event_view", "/delete_event":
            guard id(value), let index = monitor.events.firstIndex(where: { $0.id == value }) else { return "Событие не найдено. Обновите календарь." }
            if name == "/delete_event" { monitor.removeEvent(at: index); return "Событие удалено." }
            let event = monitor.events[index]
            return "\(time(event.start, format: event.allDay ? "dd.MM.yyyy" : "dd.MM.yyyy HH:mm")) · \(String(event.title.prefix(500)))"
        case "/event":
            let input = value.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard input.count == 2, validText(String(input[1])),
                  input[0].range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil,
                  let year = Int(input[0].prefix(4)), (2000...2100).contains(year) else {
                return "Формат: /event ГГГГ-ММ-ДД Название (на весь день, до 500 знаков)."
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd"
            formatter.isLenient = false
            let raw = String(input[0])
            guard let date = formatter.date(from: raw), formatter.string(from: date) == raw else {
                return "Дата не существует. Используйте формат ГГГГ-ММ-ДД."
            }
            monitor.addEvent(String(input[1]), on: date)
            return "Событие на весь день добавлено: \(raw)."
        default: return nil
        }
    }
}
