import Foundation

/// Правило повторения дела.
enum TodoRepeatRule: String, CaseIterable, Codable, Equatable {
    case none = "Без повтора"
    case daily = "Каждый день"
    case weekdays = "По будням"
    case weekly = "Каждую неделю"
    case monthly = "Каждый месяц"

    var shortLabel: String? {
        switch self {
        case .none: return nil
        case .daily: return "Ежедневно"
        case .weekdays: return "Будни"
        case .weekly: return "Еженедельно"
        case .monthly: return "Ежемесячно"
        }
    }

    /// Следующая дата срока после `base` с сохранением времени суток.
    func nextDue(after base: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .none:
            return nil
        case .daily:
            return calendar.date(byAdding: .day, value: 1, to: base)
        case .weekdays:
            let weekday = calendar.component(.weekday, from: base)
            let offset: Int
            switch weekday {
            case 6: offset = 3 // Пт -> Пн
            case 7: offset = 2 // Сб -> Пн
            default: offset = 1 // Вс..Чт -> следующий день (Пн..Пт)
            }
            return calendar.date(byAdding: .day, value: offset, to: base)
        case .weekly:
            return calendar.date(byAdding: .day, value: 7, to: base)
        case .monthly:
            return calendar.date(byAdding: .month, value: 1, to: base)
        }
    }
}

/// Нормализация и дедупликация названий проектов для дел.
enum TodoProjectHelper {
    static let maxLength = 48

    static func normalize(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let capped = String(trimmed.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        return capped.isEmpty ? nil : capped
    }

    static func uniqueProjects(from names: [String?]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in names {
            guard let normalized = normalize(raw) else { continue }
            let key = normalized.localizedLowercase
            if seen.insert(key).inserted {
                result.append(normalized)
            }
        }
        return result.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }
}

/// Расчёт следующего срока при завершении повторяющегося дела.
enum TodoRecurrencePlan {
    static func nextOccurrenceDue(
        currentDue: Date?,
        completedAt: Date,
        rule: TodoRepeatRule?,
        calendar: Calendar = .current
    ) -> Date? {
        guard let rule, rule != .none else { return nil }
        let start = currentDue ?? completedAt
        var candidate = rule.nextDue(after: start, calendar: calendar)
        var steps = 0
        while let next = candidate, next <= completedAt, steps < 5000 {
            candidate = rule.nextDue(after: next, calendar: calendar)
            steps += 1
        }
        return candidate
    }
}

/// Компактное форматирование метаданных дела (приоритет, повтор, проект).
enum TodoBadgeFormatter {
    static func priorityLabel(_ priority: Int, includeNormal: Bool = false) -> String? {
        switch priority {
        case 2: return "важное"
        case 0: return "низкий"
        default: return includeNormal ? "обычный" : nil
        }
    }

    static func format(
        priority: Int,
        repeatRule: TodoRepeatRule?,
        project: String?,
        includeNormalPriority: Bool = false
    ) -> String? {
        var parts: [String] = []
        if let priorityText = priorityLabel(priority, includeNormal: includeNormalPriority) {
            parts.append(priorityText)
        }
        if let repeatText = repeatRule?.shortLabel {
            parts.append(repeatText)
        }
        if let projectText = TodoProjectHelper.normalize(project) {
            parts.append(projectText.hasPrefix("#") ? projectText : "#" + projectText)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
