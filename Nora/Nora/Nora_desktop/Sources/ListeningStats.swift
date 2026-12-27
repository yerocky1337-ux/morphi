import Foundation

// MARK: - Статистика прослушивания

/// Период для топа исполнителей. Периоды скользящие: «неделя» — последние
/// 7 дней, а не с понедельника, — иначе в начале недели топ был бы пустым.
enum ListeningPeriod: Int, CaseIterable {
    case week, month, year, all

    var title: String { ["Неделя", "Месяц", "Год", "Всё время"][rawValue] }
    var caption: String { ["за 7 дней", "за 30 дней", "за год", "за всё время"][rawValue] }
    /// Сколько последних дней входит в период; nil — все.
    var days: Int? { [7, 30, 365, nil][rawValue] }
}

struct ListeningEntry {
    let artist: String
    let seconds: Double
}

/// Столбик графика: подпись, время и «это сегодня/этот месяц».
struct ListeningBar {
    let label: String
    let seconds: Double
    let isCurrent: Bool
}

/// Подсчёты по журналу «день → исполнитель → секунды». Чистые функции:
/// их проверяет самотест без звука и без диска.
enum ListeningStats {

    static let unknownArtist = "Неизвестный исполнитель"

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "ru_RU")
        c.firstWeekday = 2
        return c
    }

    static func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }

    /// Ключи дней, входящих в период; nil — все дни.
    static func dayKeys(for period: ListeningPeriod, now: Date) -> Set<String>? {
        guard let days = period.days else { return nil }
        let today = calendar.startOfDay(for: now)
        return Set((0..<days).compactMap {
            calendar.date(byAdding: .day, value: -$0, to: today).map(dayKey)
        })
    }

    /// Исполнители за период по убыванию времени.
    static func top(_ log: [String: [String: Double]], period: ListeningPeriod,
                    now: Date = Date()) -> [ListeningEntry] {
        let keys = dayKeys(for: period, now: now)
        var sums: [String: Double] = [:]
        for (day, artists) in log where keys?.contains(day) ?? true {
            for (artist, seconds) in artists { sums[artist, default: 0] += seconds }
        }
        return sums.filter { $0.value >= 1 }
            .map { ListeningEntry(artist: $0.key, seconds: $0.value) }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.artist < $1.artist }
    }

    /// Сколько дней было с музыкой за период — для «в среднем за день».
    static func activeDays(_ log: [String: [String: Double]], period: ListeningPeriod,
                           now: Date = Date()) -> Int {
        let keys = dayKeys(for: period, now: now)
        return log.filter { (keys?.contains($0.key) ?? true) && $0.value.values.reduce(0, +) >= 1 }.count
    }

    /// Столбики графика: неделя и месяц — по дням, год — по месяцам,
    /// всё время — по месяцам, а если записей больше чем на год — по годам.
    static func series(_ log: [String: [String: Double]], period: ListeningPeriod,
                       now: Date = Date()) -> [ListeningBar] {
        var perDay: [String: Double] = [:]
        for (day, artists) in log { perDay[day] = artists.values.reduce(0, +) }
        let today = calendar.startOfDay(for: now)

        switch period {
        case .week, .month:
            let count = period.days ?? 7
            let weekday = DateFormatter()
            weekday.locale = Locale(identifier: "ru_RU")
            weekday.dateFormat = "EEEEEE"
            return (0..<count).reversed().compactMap { back in
                guard let date = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
                let label = period == .week ? weekday.string(from: date)
                    : String(calendar.component(.day, from: date))
                return ListeningBar(label: label, seconds: perDay[dayKey(date)] ?? 0, isCurrent: back == 0)
            }
        case .year:
            return months(back: 12, perDay: perDay, now: today)
        case .all:
            guard let first = perDay.filter({ $0.value >= 1 }).keys.min(),
                  let firstDate = dayFormatter.date(from: first) else { return [] }
            let span = calendar.dateComponents([.month], from: calendar.startOfDay(for: firstDate),
                                               to: today).month ?? 0
            if span < 12 { return months(back: max(span + 1, 1), perDay: perDay, now: today) }
            let firstYear = calendar.component(.year, from: firstDate)
            let thisYear = calendar.component(.year, from: today)
            return (firstYear...thisYear).map { year in
                let prefix = String(format: "%04d-", year)
                let sum = perDay.filter { $0.key.hasPrefix(prefix) }.values.reduce(0, +)
                return ListeningBar(label: String(year), seconds: sum, isCurrent: year == thisYear)
            }
        }
    }

    private static func months(back count: Int, perDay: [String: Double], now: Date) -> [ListeningBar] {
        let name = DateFormatter()
        name.locale = Locale(identifier: "ru_RU")
        name.dateFormat = "LLL"
        let month = DateFormatter()
        month.locale = Locale(identifier: "en_US_POSIX")
        month.dateFormat = "yyyy-MM-"
        return (0..<count).reversed().compactMap { back in
            guard let date = calendar.date(byAdding: .month, value: -back, to: now) else { return nil }
            let prefix = month.string(from: date)
            let sum = perDay.filter { $0.key.hasPrefix(prefix) }.values.reduce(0, +)
            let label = name.string(from: date).replacingOccurrences(of: ".", with: "")
            return ListeningBar(label: label, seconds: sum, isCurrent: back == 0)
        }
    }

    /// «12 ч 5 мин», «45 мин», «меньше минуты».
    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "меньше минуты" }
        if minutes < 60 { return "\(minutes) мин" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) ч" : "\(minutes / 60) ч \(rest) мин"
    }

    /// Коротко для подписи над столбиком: «2,5 ч», «40 м».
    static func shortDuration(_ seconds: Double) -> String {
        if seconds < 60 { return "" }
        if seconds < 3600 { return "\(Int(seconds / 60)) м" }
        let hours = seconds / 3600
        return hours < 10
            ? String(format: "%.1f ч", hours).replacingOccurrences(of: ".", with: ",")
            : "\(Int(hours.rounded())) ч"
    }

    static func artistCount(_ n: Int) -> String {
        let word = n % 10 == 1 && n % 100 != 11 ? "исполнитель"
            : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? "исполнителя" : "исполнителей")
        return "\(n) \(word)"
    }

    /// Примерный журнал за ~14 месяцев для снимков экрана и демо-режима.
    /// Последние недели слушают другое, чем в среднем, — чтобы топы различались.
    static func demoLog(now: Date) -> [String: [String: Double]] {
        let artists: [(String, Double, Double)] = [
            // имя, вес за всё время, вес в последние 3 недели
            ("Лёгкий ветер", 1.0, 0.5), ("Огни", 0.7, 1.3), ("Маяк", 0.6, 0.4),
            ("Высота", 0.45, 0.9), ("Северный берег", 0.4, 0.15), ("Полночь", 0.3, 0.6),
            ("Ретро-волна", 0.25, 0.05), ("Тихий сад", 0.15, 0.3),
        ]
        var seed: UInt64 = 20261028
        func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(UInt64(1) << 31)
        }
        var log: [String: [String: Double]] = [:]
        let today = calendar.startOfDay(for: now)
        for back in 0..<420 {
            guard let date = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            if random() < 0.22 { continue }  // дни без музыки
            var day: [String: Double] = [:]
            for (name, overall, recent) in artists {
                let weight = back < 21 ? recent : overall
                let minutes = random() * 55 * weight
                if minutes >= 3 { day[name] = (minutes * 60).rounded() }
            }
            if !day.isEmpty { log[dayKey(date)] = day }
        }
        return log
    }
}
