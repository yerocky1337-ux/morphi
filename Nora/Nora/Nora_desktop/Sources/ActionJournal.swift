import Foundation

enum JournalLaunch: Codable, Equatable {
    case browser
    case website(URL)
    case file(URL)
    case shortcut(UUID)
    case catalog(String)
}

struct CommandEntry {
    let id: UUID
    let date: Date
    let text: String
    let title: String?
    let launch: JournalLaunch?

    init(date: Date, text: String, title: String? = nil, launch: JournalLaunch? = nil, id: UUID = UUID()) {
        self.id = id
        self.date = date
        self.text = text
        self.title = title
        self.launch = launch
    }

    init?(record: [String: Any]) {
        guard let time = record["t"] as? Double, time.isFinite, let text = record["x"] as? String else { return nil }
        let launch = (record["launch"] as? Data).flatMap { try? JSONDecoder().decode(JournalLaunch.self, from: $0) }
        let id = (record["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
        self.init(date: Date(timeIntervalSince1970: time), text: text, title: record["title"] as? String,
                  launch: launch, id: id)
    }

    var record: [String: Any] {
        var result: [String: Any] = ["id": id.uuidString, "t": date.timeIntervalSince1970, "x": text]
        result["title"] = title
        if let launch { result["launch"] = try? JSONEncoder().encode(launch) }
        return result
    }
}

struct PinnedCommand: Codable, Equatable {
    let id: UUID
    let name: String
    let launch: JournalLaunch
}

enum ActionJournal {
    static let historyLimit = 200

    static func matches(_ text: String, query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    static func pin(_ entry: CommandEntry, named raw: String, in entries: inout [PinnedCommand]) -> String? {
        guard let launch = entry.launch else { return "Это действие нельзя закрепить для повтора." }
        let name = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, name.count <= 80 else { return "Введите название до 80 символов." }
        guard !entries.contains(where: { sameName($0.name, name) }) else { return "Такое название уже занято." }
        entries.insert(PinnedCommand(id: entry.id, name: name, launch: launch), at: 0)
        return nil
    }

    static func repeatName(_ raw: String) -> String? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefix = input.range(of: #"^(?:нора[, ]+)?повтори команду(?:\s+|$)"#,
                                       options: [.regularExpression, .caseInsensitive]) else { return nil }
        let name = input[prefix.upperBound...].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return name
    }

    static func pinned(named name: String, in entries: [PinnedCommand]) -> PinnedCommand? {
        let unpunctuated = name.trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        let unquoted = unpunctuated.trimmingCharacters(in: CharacterSet(charactersIn: "«»\""))
        return entries.first { sameName($0.name, name) }
            ?? entries.first { sameName($0.name, unpunctuated) || sameName($0.name, unquoted) }
    }

    private static func sameName(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
