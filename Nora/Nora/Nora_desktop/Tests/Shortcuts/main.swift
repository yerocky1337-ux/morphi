import AppKit

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok — \(name)" : "ПРОВАЛ — \(name)")
    if !ok { failures += 1 }
}

check(ShortcutCatalog.keyString("?", modifiers: [.command, .shift]) == "⇧⌘?", "вопрос со shift")
check(ShortcutCatalog.keyString("/", modifiers: [.command]) == "⌘/", "слэш с командой")
check(ShortcutCatalog.keyString("\r", modifiers: [.command]) == "⌘↩", "возврат каретки")
check(ShortcutCatalog.keyString("n", modifiers: [.command, .option]) == "⌥⌘N", "буква с опцией")
check(ShortcutCatalog.keyString("B", modifiers: [.command]) == "⇧⌘B", "заглавная добавляет shift")
check(ShortcutCatalog.keyString("1", modifiers: [.command]) == "⌘1", "цифра")

let menu = NSMenu(title: "Тест")
let top = NSMenuItem()
let sub = NSMenu(title: "Файл")
let withKey = NSMenuItem(title: "Новая заметка", action: nil, keyEquivalent: "n")
let noKey = NSMenuItem(title: "Без клавиши", action: nil, keyEquivalent: "")
sub.addItem(withKey)
sub.addItem(noKey)
sub.addItem(.separator())
sub.addItem(NSMenuItem(title: "Закрыть", action: nil, keyEquivalent: "w"))
top.submenu = sub
menu.addItem(top)

let entries = ShortcutCatalog.entries(from: menu)
check(entries.count == 2, "в списке только пункты с клавишами")
check(entries.first?.section == "Файл", "раздел берётся из названия меню")
check(entries.first?.title == "Новая заметка", "название пункта сохраняется")
check(entries.first?.keys == "⌘N", "клавиша пункта меню")
check(ShortcutCatalog.entries(from: nil).isEmpty, "пустое меню даёт пустой список")

check(ShortcutCatalog.matching(" ФАЙЛ  заметка ", in: entries) == Array(entries.prefix(1)), "поиск по разделу и названию")
check(ShortcutCatalog.matching("⌘n", in: entries) == Array(entries.prefix(1)), "поиск по сочетанию")
check(ShortcutCatalog.matching("неизвестная команда", in: entries).isEmpty, "нет совпадений")
check(ShortcutCatalog.matching("  ", in: entries) == entries, "очистка возвращает весь список")

let group = NSMenuItem(title: "Инструменты", action: nil, keyEquivalent: "")
let groupMenu = NSMenu(title: "Инструменты")
let device = NSMenuItem(title: "Устройство", action: nil, keyEquivalent: "i")
device.keyEquivalentModifierMask = [.command, .option]
groupMenu.addItem(device)
group.submenu = groupMenu
sub.addItem(group)
let nested = ShortcutCatalog.entries(from: menu)
check(ShortcutCatalog.matching("инструменты устройство", in: nested)
      == [ShortcutEntry(section: "Файл › Инструменты", title: "Устройство", keys: "⌥⌘I")],
      "вложенный пункт отображается и находится по названию")
group.isHidden = true
check(ShortcutCatalog.entries(from: menu) == entries, "скрытая вложенная группа исключена")

print(failures == 0 ? "\nВСЕ ПРОВЕРКИ ПРОЙДЕНЫ" : "\nПРОВАЛЕНО: \(failures)")
exit(failures == 0 ? 0 : 1)
