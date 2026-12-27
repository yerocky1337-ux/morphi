import Foundation

/// Чистое формирование Markdown без AppKit: его проверяет отдельный набор.
enum ExportMarkdown {
    struct Message {
        let said: String
        let reply: String
        let date: Date
        let steps: [String]
        let attachments: [URL]
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM yyyy, HH:mm"
        return formatter.string(from: date)
    }

    static func chat(title: String, messages: [Message], links: [URL: String] = [:]) -> String {
        var text = "# \(title.isEmpty ? "Разговор" : title)\n\n"
        text += "Экспорт из Nora · \(stamp(Date()))\n"
        for message in messages {
            text += "\n## \(stamp(message.date))\n\n"
            text += "**Вы:** \(message.said)\n\n"
            text += "**Нора:** \(message.reply)\n"
            if !message.steps.isEmpty {
                text += "\nШаги:\n" + message.steps.map { "- \($0)" }.joined(separator: "\n") + "\n"
            }
            if !message.attachments.isEmpty {
                text += "\nВложения:\n" + message.attachments.map { url in
                    let name = url.lastPathComponent
                    return links[url].map { "- [\(name)](\($0))" } ?? "- \(name)"
                }.joined(separator: "\n") + "\n"
            }
        }
        return text
    }

    static func note(title: String, date: Date, text: String,
                     folder: String?, tags: [String]) -> String {
        var output = "# \(title)\n\n"
        output += "*\(stamp(date))*"
        if let folder, !folder.isEmpty { output += " · Папка: \(folder)" }
        if !tags.isEmpty { output += " · " + tags.joined(separator: " ") }
        output += "\n\n" + text + "\n"
        return output
    }
}
