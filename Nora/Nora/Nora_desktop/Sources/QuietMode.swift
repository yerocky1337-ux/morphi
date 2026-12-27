import Foundation

enum QuietModePreference: Equatable {
    case off
    case indefinite
    case until(Date)

    private static let enabledKey = "nora_quiet_mode"
    private static let deadlineKey = "nora_quiet_until"

    static func load(from defaults: UserDefaults) -> Self {
        if let deadline = defaults.object(forKey: deadlineKey) as? Date {
            return .until(deadline)
        }
        return defaults.bool(forKey: enabledKey) ? .indefinite : .off
    }

    func store(in defaults: UserDefaults) {
        switch self {
        case .off:
            defaults.set(false, forKey: Self.enabledKey)
            defaults.removeObject(forKey: Self.deadlineKey)
        case .indefinite:
            defaults.set(true, forKey: Self.enabledKey)
            defaults.removeObject(forKey: Self.deadlineKey)
        case let .until(deadline):
            defaults.set(deadline, forKey: Self.deadlineKey)
            defaults.set(false, forKey: Self.enabledKey)
        }
    }

    func isActive(at date: Date) -> Bool {
        switch self {
        case .off: return false
        case .indefinite: return true
        case let .until(deadline): return deadline > date
        }
    }
}

final class QuietModeSettings {
    private let defaults: UserDefaults
    private let onChange: () -> Void
    private var timer: Timer?

    init(defaults: UserDefaults, onChange: @escaping () -> Void) {
        self.defaults = defaults
        self.onChange = onChange
    }

    deinit { timer?.invalidate() }

    var preference: QuietModePreference { QuietModePreference.load(from: defaults) }

    func set(_ preference: QuietModePreference) {
        preference.store(in: defaults)
        restore()
        onChange()
    }

    func restore() {
        timer?.invalidate()
        timer = nil
        guard case let .until(deadline) = preference else { return }
        guard deadline > Date() else {
            QuietModePreference.off.store(in: defaults)
            return
        }
        let expiration = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            guard let self, self.preference == .until(deadline) else { return }
            if deadline > Date() { self.restore() }
            else { self.set(.off) }
        }
        timer = expiration
        RunLoop.main.add(expiration, forMode: .common)
    }
}

enum QuietModeCommand: Equatable {
    case enable, disable, timed(Int), invalidDuration

    static let maximumMinutes = 24 * 60
    static let durationHelp = "Назови срок от 1 минуты до 24 часов. Например: «не беспокой меня полчаса»."

    static func parse(_ raw: String) -> Self? {
        var words = raw.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.!?«»\";:")))
            .filter { !$0.isEmpty && $0 != "пожалуйста" }
        while let first = words.first, ["нора", "норочка", "эй", "слушай"].contains(first) {
            words.removeFirst()
        }
        let text = words.joined(separator: " ")
        let off = ["можешь говорить", "можно говорить", "вернись", "я вернулся", "я вернулась",
                   "можешь болтать", "выйди из тишины", "хватит молчать", "беспокой меня",
                   "выключи тихий режим", "выключи режим не беспокоить"]
        if off.contains(text) { return .disable }

        let on = ["включи режим не беспокоить", "режим не беспокоить", "включи тихий режим",
                  "оставь меня", "не отвлекай", "не беспокой", "помолчи", "не мешай", "тихий режим", "тишина"]
        guard let prefix = on.first(where: { text == $0 || text.hasPrefix($0 + " ") }) else { return nil }
        var suffix = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        if suffix == "меня" { return .enable }
        if suffix.hasPrefix("меня ") { suffix = String(suffix.dropFirst(5)) }
        let explicitDuration = suffix == "на" || suffix.hasPrefix("на ")
        if explicitDuration { suffix = String(suffix.dropFirst(3)) }
        if let minutes = duration(suffix) { return .timed(minutes) }
        let parts = suffix.split(separator: " ")
        let timePrefixes = ["минут", "мин", "час", "ч", "полчаса", "полтора"]
        let numericStart = parts.first?.drop(while: { $0 == "-" || $0 == "+" }).first?.isNumber == true
        let endsWithUnit = parts.last.map { unit in timePrefixes.contains(String(unit)) ||
            unit.hasPrefix("минут") || unit.hasPrefix("часа") || unit.hasPrefix("часов") } ?? false
        return explicitDuration || numericStart || endsWithUnit ? .invalidDuration : .enable
    }

    private static func duration(_ text: String) -> Int? {
        switch text {
        case "полчаса", "пол часа": return 30
        case "час": return 60
        case "полтора часа": return 90
        default: break
        }
        var parts = text.split(separator: " ")
        guard let unit = parts.popLast() else { return nil }
        let factor: Int
        switch unit {
        case "минута", "минуту", "минуты", "минут", "мин": factor = 1
        case "час", "часа", "часов", "ч": factor = 60
        default: return nil
        }
        guard let amount = number(parts), (1...(maximumMinutes / factor)).contains(amount) else { return nil }
        return amount * factor
    }

    private static func number(_ words: [Substring]) -> Int? {
        let numbers: [Substring: Int] = [
            "один": 1, "одна": 1, "одну": 1, "два": 2, "две": 2, "три": 3, "четыре": 4,
            "пять": 5, "шесть": 6, "семь": 7, "восемь": 8, "девять": 9, "десять": 10,
            "одиннадцать": 11, "двенадцать": 12, "тринадцать": 13, "четырнадцать": 14,
            "пятнадцать": 15, "шестнадцать": 16, "семнадцать": 17, "восемнадцать": 18, "девятнадцать": 19,
            "двадцать": 20, "тридцать": 30, "сорок": 40, "пятьдесят": 50, "шестьдесят": 60,
        ]
        switch words.count {
        case 1: return Int(words[0]) ?? numbers[words[0]]
        case 2:
            guard let tens = numbers[words[0]], tens >= 20, tens.isMultiple(of: 10),
                  let ones = numbers[words[1]], ones < 10 else { return nil }
            return tens + ones
        default: return nil
        }
    }
}
