import Foundation
import Darwin

var failures = 0
func check(_ condition: Bool, _ message: String) {
    if condition {
        print("ok — " + message)
    } else {
        failures += 1
        print("FAIL — " + message)
    }
}

// Фиксированная дата: 5 марта 2026, 14:07:00 UTC
var calendar = Calendar(identifier: .gregorian)
let utc = TimeZone(secondsFromGMT: 0)!
calendar.timeZone = utc
let fixedDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 14, minute: 7, second: 0))!

// 1. Базовые подстановки: {дата}, {дата:длинная}, {время}, {буфер}
check(
    TextTemplateRenderer.render("Дата: {дата}", date: fixedDate, timeZone: utc) == "Дата: 05.03.2026",
    "{дата} подставляется в формате dd.MM.yyyy"
)
check(
    TextTemplateRenderer.render("Длинная: {дата:длинная}", date: fixedDate, timeZone: utc) == "Длинная: 5 марта 2026",
    "{дата:длинная} подставляется на русском (d MMMM yyyy)"
)
check(
    TextTemplateRenderer.render("Время: {время}", date: fixedDate, timeZone: utc) == "Время: 14:07",
    "{время} подставляется в формате HH:mm"
)
check(
    TextTemplateRenderer.render("Буфер: {буфер}", clipboard: "Привет, мир", date: fixedDate, timeZone: utc) == "Буфер: Привет, мир",
    "{буфер} подставляет переданный текст буфера обмена"
)

// 2. Безопасность: нерекурсивная подстановка (если в буфере есть {дата} или {время})
check(
    TextTemplateRenderer.render("Цитата: {буфер} | {дата}", clipboard: "сегодня {дата} и {время}", date: fixedDate, timeZone: utc)
        == "Цитата: сегодня {дата} и {время} | 05.03.2026",
    "плейсхолдеры внутри {буфер} не раскрываются повторно"
)

// 3. Неизвестные плейсхолдеры сохраняются без изменений
let unknownBody = "Привет, {неизвестно}! Сегодня {дата}, код {ещё_один}."
check(
    TextTemplateRenderer.render(unknownBody, date: fixedDate, timeZone: utc)
        == "Привет, {неизвестно}! Сегодня 05.03.2026, код {ещё_один}.",
    "неизвестные плейсхолдеры сохраняются дословно"
)
check(
    TextTemplateRenderer.unknownPlaceholders(in: unknownBody) == ["{неизвестно}", "{ещё_один}"],
    "unknownPlaceholders возвращает список неизвестных плейсхолдеров"
)

// 4. Пустой или nil буфер обмена
check(
    TextTemplateRenderer.render("До[{буфер}]После", clipboard: nil, date: fixedDate, timeZone: utc) == "До[]После",
    "nil буфер подставляется как пустая строка"
)
check(
    TextTemplateRenderer.render("До[{буфер}]После", clipboard: "", date: fixedDate, timeZone: utc) == "До[]После",
    "пустой буфер подставляется как пустая строка"
)

// 5. CRUD + сохранение на диск с правами 0600
let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("nora-text-templates-test-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let storeURL = tempDir.appendingPathComponent("text-templates.json", isDirectory: false)
let store = TextTemplateStore(fileURL: storeURL)
check(store.templates.isEmpty, "новое хранилище изначально пустое")

let first = TextTemplate(name: "Ответ клиенту", body: "Добрый день! {дата}", details: "Письмо в поддержку")
let second = TextTemplate(name: "Ежедневник", body: "План на {дата:длинная}\n{буфер}", details: "Утренняя заметка с Ёлкой")
try store.add(first)
try store.add(second)
check(store.templates.count == 2, "add сохраняет шаблоны в память")

var fileStat = stat()
let statOK = stat(storeURL.path, &fileStat) == 0
let mode = fileStat.st_mode & 0o777
check(statOK && mode == 0o600, "файл text-templates.json сохранён с правами 0600")

let reloaded = TextTemplateStore(fileURL: storeURL)
check(reloaded.templates == [first, second], "после перечитывания с диска шаблоны совпадают")

let updatedFirst = TextTemplate(id: first.id, name: "Ответ клиенту v2", body: "Здравствуйте! {время}", details: "Обновлённое письмо")
let didUpdate = try reloaded.update(updatedFirst)
check(didUpdate, "update возвращает true для существующего шаблона")

let afterUpdate = TextTemplateStore(fileURL: storeURL)
check(afterUpdate.templates.first == updatedFirst, "обновлённый шаблон сохраняется на диск")

// 6. Поиск по имени и описанию (регистро- и диакритико-независимый)
check(afterUpdate.search("клиенту").map(\.id) == [first.id], "поиск находит шаблон по имени")
check(afterUpdate.search("елкой").map(\.id) == [second.id], "поиск находит шаблон по описанию без учёта диакритики")
check(afterUpdate.search("   ").count == 2, "пустой запрос возвращает все шаблоны")

// 7. Поиск по имени find(named:)
check(afterUpdate.find(named: "ежедневник")?.id == second.id, "find(named:) находит шаблон без учёта регистра")
check(afterUpdate.find(named: "несуществующий") == nil, "find(named:) возвращает nil для отсутствующего имени")

// 8. Удаление
let didRemove = try afterUpdate.remove(id: first.id)
check(didRemove, "remove возвращает true при удалении")
let afterRemove = TextTemplateStore(fileURL: storeURL)
check(afterRemove.templates.map(\.id) == [second.id], "после удаления на диске остаётся только второй шаблон")

print(failures == 0 ? "\nВСЕ ПРОВЕРКИ ПРОЙДЕНЫ" : "\nОШИБОК: \(failures)")
exit(failures == 0 ? 0 : 1)
