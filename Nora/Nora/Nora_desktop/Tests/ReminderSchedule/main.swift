import Foundation
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 0)!
func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}
let now = date(29, 14)
func parse(_ input: String) -> ReminderSchedule.ParseResult { ReminderSchedule.parse(input, now: now, calendar: calendar) }
assert(parse("через десять минут позвонить") == .scheduled(.init(text: "позвонить", due: date(29, 14, 10), weekly: nil)))
assert(parse("через двадцать три минуты Позвонить маме") == .scheduled(.init(text: "Позвонить маме", due: date(29, 14, 23), weekly: nil)))
assert(parse("завтра в 9 проверить почту") == .scheduled(.init(text: "проверить почту", due: date(30, 9), weekly: nil)))
assert(parse("каждый вторник в 9:05 позвонить") == .scheduled(.init(text: "позвонить", due: date(31, 9, 5), weekly: .init(weekday: 3, hour: 9, minute: 5))))
assert(parse("сегодня в 24:00 забрать Заказ") == .invalid)
assert(parse("сегодня в 09:30 забрать Заказ") == .invalid)
assert(parse("через ноль минут забрать Заказ") == .invalid)
assert(parse("через 10 минут") == .invalid)
assert(parse("забрать Заказ") == .unspecified)
assert(parse("завтра в девять Прочитать отчёт") == .scheduled(.init(text: "Прочитать отчёт", due: date(30, 9), weekly: nil)))
assert(parse("каждый вторник проверить список") == .scheduled(.init(text: "проверить список", due: date(31, 9), weekly: .init(weekday: 3, hour: 9, minute: 0))))
assert(parse("через час записать итог") == .scheduled(.init(text: "записать итог", due: date(29, 15), weekly: nil)))
assert(parse("завтра в 9:1 проверить почту") == .invalid)
assert(parse("Позвонить завтра в девять.") == .scheduled(.init(text: "Позвонить", due: date(30, 9), weekly: nil)))
assert(parse("Проверить плиту через десять минут") == .scheduled(.init(text: "Проверить плиту", due: date(29, 14, 10), weekly: nil)))
assert(parse("Принять лекарство каждый вторник в 9:05") == .scheduled(.init(text: "Принять лекарство", due: date(31, 9, 5), weekly: .init(weekday: 3, hour: 9, minute: 5))))
assert(parse("завтра в офисе забрать отчёт") == .scheduled(.init(text: "в офисе забрать отчёт", due: date(30, 9), weekly: nil)))
assert(parse("Позвонить завтра в 9:1") == .invalid)
assert(parse("завтра в тридцать проверить почту") == .invalid)
assert(parse("завтра в 9 вечера проверить почту") == .scheduled(.init(text: "проверить почту", due: date(30, 21), weekly: nil)))
assert(parse("завтра в девять утра проверить почту") == .scheduled(.init(text: "проверить почту", due: date(30, 9), weekly: nil)))
assert(parse("завтра в 12 ночи Проверить плиту") == .scheduled(.init(text: "Проверить плиту", due: date(31, 0), weekly: nil)))
assert(parse("сегодня в 7 вечера позвонить") == .scheduled(.init(text: "позвонить", due: date(29, 19), weekly: nil)))
assert(parse("Позвонить завтра в 9:05 вечера.") == .scheduled(.init(text: "Позвонить", due: date(30, 21, 5), weekly: nil)))
assert(parse("Проверить почту сегодня в 12 ночи") == .scheduled(.init(text: "Проверить почту", due: date(30, 0), weekly: nil)))
assert(parse("каждую субботу в 12 ночи проверить плиту") == .scheduled(.init(text: "проверить плиту", due: date(36, 0), weekly: .init(weekday: 1, hour: 0, minute: 0))))
assert(parse("сегодня в 3 дня позвонить") == .scheduled(.init(text: "позвонить", due: date(29, 15), weekly: nil)))
if case .draft(let text) = ReminderSchedule.command("Нора, напомни завтра в девять Письмо") {
    assert(text == "завтра в девять Письмо")
} else { fatalError("Reminder command") }
guard case .save = ReminderSchedule.command("Нора, сохрани напоминание!") else { fatalError("Save") }
guard case .cancel = ReminderSchedule.command("Отмени напоминание.") else { fatalError("Cancel") }
assert(ReminderSchedule.command("да") == nil)
let weekly = ReminderSchedule.Weekly(weekday: 3, hour: 9, minute: 0)
assert(weekly.next(after: date(31, 9), calendar: calendar) == date(38, 9))
print("PASS: Russian relative and calendar times, weekly dates, description preservation and invalid input")
