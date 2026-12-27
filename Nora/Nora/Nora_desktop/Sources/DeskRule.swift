import Foundation

struct DeskRule: Codable, Equatable {
    enum Trigger: Int, CaseIterable, Codable {
        case application, wifi, boot, clock
        var title: String {
            switch self {
            case .application: return "Переход в приложение"
            case .wifi: return "Подключение к Wi-Fi"
            case .boot: return "Минут после запуска Mac"
            case .clock: return "Время суток"
            }
        }
        var hint: String {
            switch self {
            case .application: return "Название приложения, например Safari"
            case .wifi: return "Точное имя сети"
            case .boot: return "Например, 30"
            case .clock: return "ЧЧ:ММ, например 09:30"
            }
        }
    }
    let id: UUID
    let trigger: Trigger
    let value: String
    let message: String
    let scenario: String?
    var previous: Date?

    init?(_ trigger: Trigger, value input: String, message: String, scenario: String? = nil) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...140).contains(value.count), (1...256).contains(text.count) else { return nil }
        switch trigger {
        case .clock:
            guard value.range(of: #"^([01][0-9]|2[0-3]):[0-5][0-9]$"#, options: .regularExpression) != nil else { return nil }
        case .boot: guard let n = Int(value), (1...1440).contains(n) else { return nil }
        case .wifi: guard value.utf8.count <= 32 else { return nil }
        case .application: break
        }
        self.id = UUID()
        self.trigger = trigger
        self.value = value
        self.message = text
        self.scenario = scenario
    }

    func ready(at date: Date, application: String? = nil, wifi: String? = nil,
               uptime: TimeInterval? = nil, calendar: Calendar = .current) -> Bool {
        if let previous, date.timeIntervalSince(previous) < 60 { return false }
        switch trigger {
        case .application: return application?.localizedCaseInsensitiveCompare(value) == .orderedSame
        case .wifi: return wifi == value
        case .boot:
            guard let uptime, let n = Double(value), uptime >= n*60 else { return false }
            return previous.map { date.timeIntervalSince($0) > uptime } ?? true
        case .clock:
            guard uptime != nil, previous.map({ !calendar.isDate($0, inSameDayAs: date) }) ?? true else { return false }
            return value == String(format: "%02d:%02d", calendar.component(.hour, from: date),
                                   calendar.component(.minute, from: date))
        }
    }
}
