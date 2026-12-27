import Foundation

enum AlarmSchedule {
    static func nextOccurrence(of scheduledTime: Date, after now: Date, calendar: Calendar = .current) -> Date? {
        let clock = calendar.dateComponents([.hour, .minute, .second], from: scheduledTime)
        return calendar.nextDate(after: now, matching: clock, matchingPolicy: .nextTimePreservingSmallerComponents)
    }

    /// Единый разбор цифрового времени для формы будильника и команд.
    static func parseTime(_ raw: String) -> (hour: Int, minute: Int)? {
        let raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.range(of: #"^(?:[0-9]{1,4}|[0-9]{1,2}(?:\s*[:.]\s*|\s+)[0-9]{1,2})$"#,
                        options: .regularExpression) != nil else { return nil }
        let digits = raw.filter(\.isNumber)
        let parts = raw.split(whereSeparator: { !$0.isNumber }).map(String.init)
        var hour: Int?, minute: Int?
        if parts.count >= 2 {
            hour = Int(parts[0]); minute = Int(parts[1])
        } else if digits.count == 3 || digits.count == 4 {
            hour = Int(digits.prefix(digits.count - 2)); minute = Int(digits.suffix(2))
        } else if digits.count <= 2, !digits.isEmpty {
            hour = Int(digits); minute = 0
        }
        guard let h = hour, let m = minute, (0...23).contains(h), (0...59).contains(m) else { return nil }
        return (h, m)
    }
}
