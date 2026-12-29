import Foundation

final class Monitor {
    static let shared = Monitor()
    struct ShopItem { var name: String; var done = false }
    struct ReminderItem: Codable { var id: String; var text: String; var due: Date; var done = false }
    struct AlarmItem: Codable { var id: String; var time: Date; var label: String; var enabled = true; var repeatDaily = false }
    struct EventItem: Codable { var id: String; var title: String; var start: Date; var allDay = true }
    var notes: [String] = []
    var shopping: [ShopItem] = []
    var reminders: [ReminderItem] = []
    var alarms: [AlarmItem] = []
    var events: [EventItem] = []
    var noteSaveError: String?
    func addNote(_ value: String) { notes.insert(value, at: 0) }
    func removeNote(at index: Int) { notes.remove(at: index) }
    func addShopItem(_ value: String) { shopping.append(ShopItem(name: value)) }
    func toggleShopItem(_ index: Int, done: Bool) { shopping[index].done = done }
    func removeReminder(_ index: Int) { reminders.remove(at: index) }
    func setReminderDone(_ index: Int, _ done: Bool) { reminders[index].done = done }
    func addAlarm(at date: Date, label: String, daily: Bool) { alarms.append(AlarmItem(id: UUID().uuidString, time: date, label: label, repeatDaily: daily)) }
    func removeAlarm(_ index: Int) { alarms.remove(at: index) }
    func setAlarmEnabled(_ index: Int, _ on: Bool) { alarms[index].enabled = on }
    func removeEvent(at index: Int) { events.remove(at: index) }
    func addEvent(_ title: String, on day: Date) { events.append(EventItem(id: UUID().uuidString, title: title, start: day)) }
}
func check(_ value: @autoclosure () -> Bool, _ text: String) { if !value() { fputs("FAIL: \(text)\n", stderr); exit(1) } }
let monitor = Monitor.shared
_ = TelegramPersonal.response(command: "/note Первая")
let noteRows = TelegramPersonal.menu(category: "notes")!.rows
let deleteOld = noteRows.flatMap { $0 }.first { $0.command.hasPrefix("/delete_note ") }!.command
_ = TelegramPersonal.response(command: "/note Вторая")
check(TelegramPersonal.response(command: deleteOld)!.contains("изменилась"), "stale note")
check(monitor.notes.count == 2, "note remains")
let currentDelete = TelegramPersonal.menu(category: "notes")!.rows.flatMap { $0 }.first { $0.command.hasPrefix("/delete_note ") }!.command
check(TelegramPersonal.deletionPreview(command: currentDelete)?.text.contains("Вторая") == true, "note preview")
_ = TelegramPersonal.response(command: currentDelete)
check(monitor.notes == ["Первая"], "correct note deleted")
_ = TelegramPersonal.response(command: "/buy Молоко")
let shopAction = TelegramPersonal.menu(category: "shopping")!.rows.flatMap { $0 }.first { $0.command.hasPrefix("/shop_done ") }!.command
_ = TelegramPersonal.response(command: shopAction)
check(monitor.shopping[0].done, "shopping state")
check(TelegramPersonal.response(command: shopAction)!.contains("изменилась"), "stale shopping state")
let reminderID = UUID().uuidString
monitor.reminders = [.init(id: reminderID, text: "Напоминание", due: Date())]
let reminderBefore = TelegramPersonal.deletionPreview(command: "/delete_reminder \(reminderID)")!
check(monitor.reminders.count == 1, "preview is read only")
_ = TelegramPersonal.response(command: "/reminder_done \(reminderID)")
check(monitor.reminders[0].done, "reminder done")
check(TelegramPersonal.deletionPreview(command: "/delete_reminder \(reminderID)")!.fingerprint != reminderBefore.fingerprint, "changed reminder snapshot")
_ = TelegramPersonal.response(command: "/delete_reminder \(reminderID)")
check(monitor.reminders.isEmpty, "reminder removed")
check(TelegramPersonal.response(command: "/alarm 25:00 Ошибка")!.contains("корректное"), "alarm range")
_ = TelegramPersonal.response(command: "/alarm 07:30 Подъём")
check(monitor.alarms.count == 1 && !monitor.alarms[0].repeatDaily, "one-time alarm")
let alarmID = monitor.alarms[0].id
let alarmBefore = TelegramPersonal.deletionPreview(command: "/delete_alarm \(alarmID)")!
_ = TelegramPersonal.response(command: "/alarm_off \(alarmID)")
check(!monitor.alarms[0].enabled, "alarm off")
check(TelegramPersonal.deletionPreview(command: "/delete_alarm \(alarmID)")!.fingerprint != alarmBefore.fingerprint, "changed alarm snapshot")
_ = TelegramPersonal.response(command: "/alarm_on \(alarmID)")
check(monitor.alarms[0].enabled, "alarm on")
_ = TelegramPersonal.response(command: "/delete_alarm \(alarmID)")
check(monitor.alarms.isEmpty, "alarm delete")
let eventID = UUID().uuidString
monitor.events = [.init(id: eventID, title: "Встреча", start: Date())]
let eventBefore = TelegramPersonal.deletionPreview(command: "/delete_event \(eventID)")!
monitor.events[0].title = "Другая встреча"
check(TelegramPersonal.deletionPreview(command: "/delete_event \(eventID)")!.fingerprint != eventBefore.fingerprint, "changed event snapshot")
check(TelegramPersonal.menu(category: "calendar")!.rows.flatMap { $0 }.contains(where: { $0.command == "/event_view \(eventID)" }), "calendar entry")
_ = TelegramPersonal.response(command: "/delete_event \(eventID)")
check(monitor.events.isEmpty, "event delete")
check(TelegramPersonal.response(command: "/event 2026-02-31 Ошибка")!.contains("не существует"), "invalid event date")
check(TelegramPersonal.response(command: "/event 1999-01-01 Ошибка")!.contains("Формат"), "event year bounds")
check(TelegramPersonal.response(command: "/event 2026-03-29 Встреча")!.contains("добавлено"), "event created on DST date")
check(monitor.events.count == 1 && monitor.events[0].allDay && monitor.events[0].title == "Встреча", "all day event")
check(TelegramPersonal.response(command: "/event 2026-01-01 " + String(repeating: "a", count: 501))!.contains("Формат"), "event title bound")
for index in 0..<20 { monitor.addNote("Запись \(index)") }
let second = TelegramPersonal.menu(category: "notes", page: 1)!
check(second.rows.flatMap { $0 }.contains(where: { $0.command == "/menu_notes 0" }), "page navigation")
check(TelegramPersonal.menu(category: "notes", page: Int.max)!.rows.count <= 10, "page clamped")
check(TelegramPersonal.menu(category: "unknown") == nil, "unknown menu")
check(TelegramPersonal.response(command: "/unknown") == nil, "unknown command")
check(TelegramPersonal.deletionPreview(command: "/delete_reminder \(UUID().uuidString)") == nil, "missing preview")
print("Telegram personal checks passed")
