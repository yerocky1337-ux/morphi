import Foundation

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
func at(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
}
let now = at(12, 15, 55)
func check(_ raw: String, _ expected: LocalRequest?, after: LocalRequest.Question? = nil) {
    let value = LocalRequest.parse(raw, after: after, now: now, calendar: calendar)
    precondition(value == expected, "\(raw) → \(String(describing: value)), expected \(String(describing: expected))")
}
let alarm = LocalRequest.alarm(at(12, 17, 30), daily: false)
for phrase in ["Нора, поставь будильник во вкладке «Будильник» на 17.30.",
               "Поставь будильник на 17:30", "установи мне будильник на 17 30!",
               "Будильник 1730", "Разбуди меня в 5:30 вечера",
               "Норочка, можешь поставить будильник в Норе на 17:30?",
               "Нора, поставь, пожалуйста, будильник на 17:30",
               "Заведи будильник на семнадцать часов тридцать минут"] {
    check(phrase, alarm)
}
check("разбуди меня в семь тридцать", .alarm(at(13, 7, 30), daily: false))
check("поставь будильник на завтра в семь утра", .alarm(at(13, 7, 0), daily: false))
check("будильник на 00:00", .alarm(at(13, 0, 0), daily: false))
check("будильник на 15:55", .alarm(at(13, 15, 55), daily: false))
check("ставить будильник на 17:30 не надо", nil)
check("разбуди меня через полчаса", .alarm(at(12, 16, 25), daily: false))
check("будильник на каждый день в 8", .alarm(at(13, 8, 0), daily: true))
check("Поставь ежедневный будильник на 08:00", .alarm(at(13, 8, 0), daily: true))
check("Поставь ежедневный будильник", .clarify(.dailyAlarm))
check("в шесть утра", .alarm(at(13, 6, 0), daily: true), after: .dailyAlarm)
check("ежедневно", nil)
check("поставь будильник", .clarify(.alarm))
check("17:30", nil)
check("17:30", alarm, after: .alarm)
check("Расскажи о музыке", nil, after: .alarm)
check("какие у меня будильники?", .alarmList)
check("Поставь таймер на 1 час 15 минут и 40 секунд", .timer(4540))
check("таймер на пять минут", .timer(300))
check("включи таймер на минуту", .timer(60))
check("таймер", .clarify(.timer))
check("на десять минут", .timer(600), after: .timer)
check("Нора, создай заметку: План на 17:30", .note("План на 17:30"))
check("Добавь дело Позвонить Ане", .todo("Позвонить Ане"))
check("Нора, добавь в список покупок Сыр", .shopping("Сыр"))
check("Запиши заметку «Будильник на 17:30»", .note("«Будильник на 17:30»"))
for request in ["как поставить будильник на 17:30?", "не ставь будильник на 17.30", "что такое таймер?",
                "Нора, объясни, как запустить таймер", "расскажи о будильниках", "«поставь таймер на 10 минут»",
                "поставь будильник на 17:30 и открой календарь", "поставь песню Будильник",
                "напомни завтра в девять поставить таймер", "переведи фразу «Поставь будильник на 6»"] { check(request, nil) }
for request in ["Будильник на 24:00", "Будильник на 7 минут", "будильник на сегодня в 14", "Будильник на 17.65", "Будильник в 7:00 или 8:00",
                "таймер на 0 минут", "таймер на -10 секунд", "таймер на 1 час 2 часа",
                "таймер на 9223372036854775807 часов", "будильник через -30 минут"] {
    guard case .invalid = LocalRequest.parse(request, now: now, calendar: calendar) else { fatalError(request) }
}
print("PASS: direct requests, alarms, timer duration, replies, notes, tasks, shopping and no execution inside questions or quotes")

for request in ["Нора, создай папку Фото на рабочем столе", "поставь будильник на 17:30 и открой календарь",
                "покажи мои загрузки", "Найди самый большой файл в папке Загрузки", "Сделай скриншот"] {
    precondition(LocalRequest.requestsTools(request), request)
}
for request in ["Нора, как поставить будильник?", "продолжи", "Напиши код таймера", "Найди ошибку в тексте",
                "Что такое файл?", "переведи «открой приложение»", "не отправь письмо", "«открой Safari»"] {
    precondition(!LocalRequest.requestsTools(request), request)
}
print("PASS: tool routing distinguishes explicit tasks from ordinary text")

do {
    let cal = Calendar(identifier: .gregorian)
    let date = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 21))!
    precondition(QuickPhrase.parse("таймер 10 минут") == .timer(600))
    precondition(QuickPhrase.parse("таймер на час 15 минут") == .timer(4500))
    for raw in ["таймер 0 минут","напомни завтра в 25","как поставить таймер 10 минут", "сохрани напоминание", "напомни", "удали файл"] {
        precondition(QuickPhrase.parse(raw) == nil, raw)
    }
    for text in ["", "Позвонить Саше"] {
        guard case .reminder(let result) = QuickPhrase.parse("напомни завтра в 9 " + text, now: date, calendar: cal) else { fatalError(text) }
        precondition(result.text == text)
        precondition(result.due == cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9)))
    }
    print("QuickPhrase OK")
}
