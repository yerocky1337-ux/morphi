import Foundation

struct NoteTemplate: Equatable {
    let id: String
    let title: String
    let symbol: String
    let text: String
}

enum NoteTemplates {
    static let blankID = "blank"

    static let all: [NoteTemplate] = [
        NoteTemplate(id: blankID, title: "Пустая заметка", symbol: "note.text", text: ""),
        NoteTemplate(id: "tasks", title: "Список задач", symbol: "checklist",
                     text: "Задачи\n☐ \n☐ \n☐ \n#дела"),
        NoteTemplate(id: "meeting", title: "Встреча", symbol: "person.2",
                     text: "Встреча\nДата: \nУчастники: \n\nВопросы\n• \n\nРешения\n• \n\nЧто дальше\n☐ \n#встречи"),
        NoteTemplate(id: "idea", title: "Идея", symbol: "lightbulb",
                     text: "Идея\n\nВ чём суть: \nЗачем это нужно: \nПервый шаг: ☐ \n#идеи"),
        NoteTemplate(id: "digest", title: "Конспект", symbol: "book",
                     text: "Конспект\n\nИсточник: \n\nГлавное\n• \n\nПодробнее\n\n\n#конспекты")
    ]

    static func template(_ id: String) -> NoteTemplate? {
        all.first { $0.id == id }
    }

    static func text(for id: String) -> String {
        template(id)?.text ?? ""
    }
}
