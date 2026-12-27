import Foundation

/// The dashboard choice is separate from the window layout and the user's appearance.
enum PistachioStyle: String, CaseIterable {
    case pistachio, glass, organic, precision, editorial, spatial

    static let key = "nora_pistachio_overview"
    static let didChange = Notification.Name("noraPistachioStyleChanged")

    static func preferred(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .pistachio
    }

    var name: String {
        switch self {
        case .pistachio: return "Фисташка"
        case .glass: return "Матовое стекло"
        case .organic: return "Органика"
        case .precision: return "Точность"
        case .editorial: return "Журнал"
        case .spatial: return "Пространство"
        }
    }

    var hasLandscape: Bool { self == .glass || self == .spatial }
    var hasRail: Bool { self == .organic || self == .spatial }

    func choose(in defaults: UserDefaults = .standard) {
        guard self != Self.preferred(in: defaults) else { return }
        defaults.set(rawValue, forKey: Self.key)
        if defaults === UserDefaults.standard { NotificationCenter.default.post(name: Self.didChange, object: nil) }
    }
}

enum NoraFlowState: Int, CaseIterable {
    case idle, listening, thinking, answering
    var title: String {
        switch self {
        case .idle: return "Ожидание"
        case .listening: return "Слушаю"
        case .thinking: return "Думаю"
        case .answering: return "Отвечаю"
        }
    }
    var period: Double {
        switch self {
        case .idle: return 4.8
        case .listening: return 1.6
        case .thinking: return 2.4
        case .answering: return 1.2
        }
    }
}

enum PistachioTaskFilter: String, CaseIterable {
    case today, all, overdue, upcoming, important, completed
    var title: String {
        switch self {
        case .today: return "Сегодня"
        case .all: return "Все задачи"
        case .overdue: return "Просрочено"
        case .upcoming: return "Предстоящие"
        case .important: return "Важные"
        case .completed: return "Выполнено"
        }
    }

    func includes(due: Date?, priority: Int, done: Bool, completedAt: Date? = nil, now: Date, calendar: Calendar = .current) -> Bool {
        let start = calendar.startOfDay(for: now)
        switch self {
        case .today:
            if let due { return calendar.isDate(due, inSameDayAs: now) }
            return !done || completedAt.map { calendar.isDate($0, inSameDayAs: now) } == true
        case .all: return true
        case .overdue: return !done && (due.map { $0 < start } ?? false)
        case .upcoming: return due.map { $0 > start && !calendar.isDate($0, inSameDayAs: now) } ?? false
        case .important: return priority == 2
        case .completed: return done
        }
    }
}
