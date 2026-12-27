import Foundation

var failures = 0
func check(_ condition: Bool, _ message: String) {
    if condition { print("ok — " + message) } else { failures += 1; print("FAIL — " + message) }
}

check(NoteTemplates.all.count >= 5, "шаблонов не меньше пяти")
check(Set(NoteTemplates.all.map(\.id)).count == NoteTemplates.all.count, "идентификаторы уникальны")
check(Set(NoteTemplates.all.map(\.title)).count == NoteTemplates.all.count, "названия уникальны")
check(NoteTemplates.all.allSatisfy { !$0.title.isEmpty }, "у каждого шаблона есть название")
check(NoteTemplates.all.allSatisfy { !$0.symbol.isEmpty }, "у каждого шаблона есть символ")
check(NoteTemplates.all.first?.id == NoteTemplates.blankID, "первым идёт пустой шаблон")
check(NoteTemplates.text(for: NoteTemplates.blankID).isEmpty, "пустой шаблон даёт пустой текст")
check(NoteTemplates.text(for: "tasks").contains("☐ "), "шаблон задач содержит чек-лист")
check(NoteTemplates.text(for: "missing").isEmpty, "неизвестный шаблон даёт пустой текст")
check(NoteTemplates.template("meeting") != nil, "шаблон встречи находится по идентификатору")
check(NoteTemplates.all.contains { $0.text.contains("#") }, "есть шаблон с тегом")
check(NoteTemplates.all.filter { $0.text.components(separatedBy: "\n").count > 3 }.count >= 3,
      "у большинства шаблонов несколько строк")
check(NoteTemplates.all.allSatisfy { !$0.text.contains("\r") }, "шаблоны без возврата каретки")
check(NoteTemplates.all.allSatisfy { $0.text == $0.text.trimmingCharacters(in: .whitespacesAndNewlines) || $0.text.isEmpty },
      "шаблоны без пустых краёв")

print(failures == 0 ? "\nВСЕ ПРОВЕРКИ ПРОЙДЕНЫ" : "\nОШИБОК: \(failures)")
exit(failures == 0 ? 0 : 1)
