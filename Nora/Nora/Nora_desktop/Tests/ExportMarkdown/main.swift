import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

let attachment = URL(fileURLWithPath: "/tmp/photo.png")
let message = ExportMarkdown.Message(said: "Что на экране?", reply: "Вот снимок.",
                                     date: Date(timeIntervalSince1970: 0), steps: ["Снимок экрана"],
                                     attachments: [attachment])
let chat = ExportMarkdown.chat(title: "Тест", messages: [message], links: [attachment: "attachments/photo.png"])
check(chat.hasPrefix("# Тест"), "chat title")
check(chat.contains("**Вы:** Что на экране?"), "user line")
check(chat.contains("**Нора:** Вот снимок."), "reply line")
check(chat.contains("- Снимок экрана"), "steps")
check(chat.contains("[photo.png](attachments/photo.png)"), "attachment link")
check(chat.contains("\n## "), "message timestamp")

let note = ExportMarkdown.note(title: "День", date: Date(timeIntervalSince1970: 0),
                               text: "Строка 1\nСтрока 2", folder: "Работа", tags: ["#план"])
check(note.hasPrefix("# День"), "note title")
check(note.contains("Папка: Работа"), "note folder")
check(note.contains("#план"), "note tags")
check(note.contains("Строка 1\nСтрока 2"), "note body")
print("ExportMarkdown checks passed")
