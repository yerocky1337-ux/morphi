import Foundation

enum ConverterEngine {
    enum Category: String, CaseIterable {
        case currency = "Валюта", length = "Длина", mass = "Масса", temperature = "Температура"
        case volume = "Объём", time = "Время", speed = "Скорость"
    }
    struct Unit {
        let id: String
        let title: String
        let factor: Double
        var offset: Double = 0
    }
    enum Failure: Error, LocalizedError {
        case number, unit, unavailableRate, absoluteZero, overflow
        var errorDescription: String? {
            switch self {
            case .number: return "Введите число. Дробную часть можно отделить запятой."
            case .unit: return "Выберите единицы одной категории."
            case .unavailableRate: return "Курс пока недоступен. Обновите курсы или повторите позже."
            case .absoluteZero: return "Температура не может быть ниже абсолютного нуля."
            case .overflow: return "Число слишком большое для расчёта."
            }
        }
    }
    static func units(_ category: Category) -> [Unit] {
        switch category {
        case .currency:
            return [("RUB", "Российский рубль"), ("USD", "Доллар США"), ("EUR", "Евро"),
                    ("CNY", "Юань"), ("KZT", "Тенге"), ("TRY", "Турецкая лира"), ("PLN", "Злотый")]
                .map { Unit(id: $0.0, title: "\($0.0) · \($0.1)", factor: 1) }
        case .length:
            return [Unit(id: "м", title: "Метры", factor: 1), Unit(id: "км", title: "Километры", factor: 1000),
                    Unit(id: "см", title: "Сантиметры", factor: 0.01), Unit(id: "мм", title: "Миллиметры", factor: 0.001),
                    Unit(id: "мили", title: "Мили", factor: 1609.344), Unit(id: "ft", title: "Футы", factor: 0.3048),
                    Unit(id: "in", title: "Дюймы", factor: 0.0254)]
        case .mass:
            return [Unit(id: "кг", title: "Килограммы", factor: 1), Unit(id: "г", title: "Граммы", factor: 0.001),
                    Unit(id: "т", title: "Тонны", factor: 1000), Unit(id: "lb", title: "Фунты", factor: 0.45359237)]
        case .temperature:
            return [Unit(id: "°C", title: "Цельсий", factor: 1, offset: 273.15),
                    Unit(id: "°F", title: "Фаренгейт", factor: 5 / 9, offset: 255.3722222222222),
                    Unit(id: "K", title: "Кельвин", factor: 1)]
        case .volume:
            return [Unit(id: "л", title: "Литры", factor: 1), Unit(id: "мл", title: "Миллилитры", factor: 0.001),
                    Unit(id: "м³", title: "Кубические метры", factor: 1000)]
        case .time:
            return [Unit(id: "с", title: "Секунды", factor: 1), Unit(id: "мин", title: "Минуты", factor: 60),
                    Unit(id: "ч", title: "Часы", factor: 3600), Unit(id: "дн", title: "Дни", factor: 86400)]
        case .speed:
            return [Unit(id: "м/с", title: "Метры в секунду", factor: 1), Unit(id: "км/ч", title: "Километры в час", factor: 1 / 3.6),
                    Unit(id: "mph", title: "Мили в час", factor: 0.44704)]
        }
    }
    static func parse(_ raw: String) -> Double? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{2009}", with: "").replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }
    static func convert(_ value: Double, category: Category, from: String, to: String,
                        rate: Double? = nil) throws -> Double {
        guard value.isFinite else { throw Failure.number }
        let choices = units(category)
        guard let source = choices.first(where: { $0.id == from }),
              let target = choices.first(where: { $0.id == to }) else { throw Failure.unit }
        if from == to { return value }
        let result: Double
        if category == .currency {
            guard let rate, rate > 0, rate.isFinite else { throw Failure.unavailableRate }
            result = value * rate
        } else {
            let base = value * source.factor + source.offset
            guard category != .temperature || base >= -0.0000001 else { throw Failure.absoluteZero }
            result = (base - target.offset) / target.factor
        }
        guard result.isFinite else { throw Failure.overflow }
        return abs(result) < 1e-12 ? 0 : result
    }
    static func formatted(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.numberStyle = abs(value) >= 1e12 || (value != 0 && abs(value) < 1e-8) ? .scientific : .decimal
        formatter.maximumFractionDigits = 8
        formatter.usesGroupingSeparator = true
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
