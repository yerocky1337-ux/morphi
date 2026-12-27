import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}
func response(_ command: String) -> String { TelegramControl.response(command: command) ?? "" }
let monitor = Monitor.shared

for command in ["/volume", "/volume -1", "/volume 101", "/volume 1.5", "/volume 5 extra"] {
    check(response(command).contains("от 0 до 100"), "invalid volume: \(command)")
}
for command in ["/timer", "/timer 0", "/timer 1441", "/timer 1.5", "/timer 5 extra"] {
    check(response(command).contains("от 1 до 1440"), "invalid timer: \(command)")
}
for command in ["/todo", "/todo   ", "/todo " + String(repeating: "я", count: 501)] {
    check(response(command).contains("до 500 знаков"), "invalid todo")
}
for command in ["/remind", "/remind 1", "/remind 0 тест", "/remind 10081 тест", "/remind a тест", "/remind 1 " + String(repeating: "я", count: 501)] {
    check(response(command).contains("от 1 до 10080"), "invalid reminder: \(command.prefix(30))")
}
check(monitor.calls.isEmpty, "invalid commands must not mutate state")
check(response("/volume 0").contains("0%") && response("/volume 100").contains("100%"), "volume boundaries")
check(monitor.calls == ["volume", "log", "volume", "log"], "volume boundary actions")
monitor.calls = []
check(response("/todo задача").contains("Добавлено"), "valid todo")
check(response("/timer 1440").contains("1440"), "timer maximum")
check(response("/remind 10080 тест").contains("10080"), "reminder maximum")
check(monitor.calls == ["todo:задача", "timer:86400.0", "remind:604800.0:тест"], "valid commands and units")

monitor.todos = (0..<18).map { Monitor.Todo(text: $0 == 0 ? String(repeating: "я", count: 200) : "дело-\($0)") }
monitor.todos.append(Monitor.Todo(text: "завершённое", done: true))
let todos = response("/todos")
check(todos.contains("Ещё 3") && todos.contains("15. дело-14"), "list item count")
check(!todos.contains("дело-15") && !todos.contains("завершённое"), "list excludes overflow and done")
check(!todos.contains(String(repeating: "я", count: 161)), "long list item must be truncated")
monitor.reminders = (0..<17).map { Monitor.Reminder(text: "напоминание-\($0)", due: Date(timeIntervalSince1970: Double($0))) }
monitor.timers = (0..<16).map { Monitor.Timer(title: "таймер-\($0)") }
check(response("/reminders").contains("Ещё 2") && !response("/reminders").contains("напоминание-15"), "reminders limit")
check(response("/timers").contains("Ещё 1") && !response("/timers").contains("таймер-15"), "timers limit")
check(response("/unknown") == "", "unknown command")
for category in ["music", "mac", "tasks", "scenarios"] {
    let menu = TelegramControl.menu(category: category)
    check(menu.rows.last?.first?.command == "/menu", "menu must contain back: \(category)")
}
let home = TelegramControl.menu(category: "other")
check(home.rows.flatMap { $0 }.contains { $0.command == "/menu_music" }, "default menu")
ScenarioStore.all = (0..<22).map { Scenario(id: "\($0)", name: String(repeating: "я", count: 60), steps: []) }
let scenarios = TelegramControl.menu(category: "scenarios")
check(scenarios.rows.count == 10 && scenarios.text.contains("22"), "scenario menu pagination")
check(scenarios.rows[0][0].title.count == 48, "scenario title limit")
let site = Scenario.Step(kind: .site, target: "https://example.com", title: "Сайт")
let command = Scenario.Step(kind: .command, target: "test", title: "Команда")
ScenarioStore.all = [Scenario(id: "blocked", name: "Заблокирован", steps: [site, command])]
monitor.calls = []
check(response("/scenario blocked").contains("содержит команды"), "command step must reject whole scenario")
check(monitor.calls.isEmpty, "blocked scenario must not execute or log")
check(response("/scenario unknown").contains("не найден"), "unknown scenario")
print("TelegramControl checks passed")
monitor.todos = [Monitor.Todo(id: "todo-1", text: "Проверка")]
check(response("/done missing").contains("не найдено"), "missing todo")
check(response("/done todo-1").contains("Выполнено"), "mark todo complete")
check(monitor.todos[0].done, "todo model updated")
let changes = monitor.calls.count
check(response("/done todo-1").contains("уже выполнено") && monitor.calls.count == changes, "done is idempotent")
monitor.timers = [Monitor.Timer(id: "timer-1", title: "Проверка")]
check(response("/timer_pause timer-1").contains("паузе") && !monitor.timers[0].running, "pause timer")
let pauseChanges = monitor.calls.count
_ = response("/timer_pause timer-1")
check(monitor.calls.count == pauseChanges, "pause does not toggle twice")
check(response("/timer_resume timer-1").contains("работает") && monitor.timers[0].running, "resume timer")
monitor.timers[0].fired = true
check(response("/timer_resume timer-1").contains("завершён"), "finished timer cannot restart")
check(TelegramControl.menu(category: "todos").rows.last?.first?.command == "/menu", "todo menu back")
print("Telegram task-control checks passed")
