import Foundation

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 0)!

func time(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day,
                                      hour: hour, minute: minute, second: second))!
}

let original = time(1, 7, 30)
let afterMissedDays = time(4, 10, 0)
precondition(AlarmSchedule.nextOccurrence(of: original, after: afterMissedDays, calendar: calendar) == time(5, 7, 30))
precondition(AlarmSchedule.nextOccurrence(of: original, after: time(4, 7, 0), calendar: calendar) == time(4, 7, 30))
precondition(AlarmSchedule.nextOccurrence(of: original, after: time(4, 7, 30), calendar: calendar) == time(5, 7, 30))
precondition(AlarmSchedule.nextOccurrence(of: time(4, 7, 30), after: time(4, 8, 0), calendar: calendar) == time(5, 7, 30))
precondition(AlarmSchedule.nextOccurrence(of: time(4, 7, 30, 15), after: time(4, 8, 0), calendar: calendar) == time(5, 7, 30, 15))

print("PASS: missed daily alarms advance directly to the next occurrence and elapsed alarms can be rearmed")
