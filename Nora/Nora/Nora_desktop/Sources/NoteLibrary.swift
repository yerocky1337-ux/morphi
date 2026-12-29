import Foundation

struct NoteDocument: Codable, Equatable {
    var id = UUID()
    var text: String
    var richText: Data?
    var folder: String?
    var pinned = false
    var modified = Date()
    var deleted: Date?
    var dailyKey: String?
    var inbox: Bool?
    var title: String {
        let first = text.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespaces) ?? ""
        return first.isEmpty ? "Новая заметка" : String(first.prefix(120))
    }
    var tags: [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).filter { $0.hasPrefix("#") && $0.count > 1 }.map(String.init)
    }
}

/// A virtual folder is a saved query. It never rewrites the rich text or moves an original.
struct SmartNoteFolder: Codable, Equatable, Hashable {
    let id: UUID
    let condition: String
    init?(_ raw: String) {
        let condition = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...72).contains(condition.count), !condition.contains(where: \.isNewline),
              !condition.hasPrefix("#") || (condition.count > 1 && !condition.contains(where: \.isWhitespace)) else { return nil }
        self.id = UUID()
        self.condition = condition
    }
    func matches(_ document: NoteDocument) -> Bool {
        guard document.deleted == nil else { return false }
        if condition.hasPrefix("#") {
            return document.tags.contains {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:…()[]«»")).localizedCaseInsensitiveCompare(condition) == .orderedSame
            }
        }
        return document.text.localizedCaseInsensitiveContains(condition)
    }
}

struct NoteLibrary: Codable {
    static var storageURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Nora/notes-library.json")
    }
    var documents: [NoteDocument] = []
    var folders: [String] = []
    private(set) var smart: [SmartNoteFolder]?

    mutating func addSmart(_ rule: SmartNoteFolder) -> Bool {
        var rules = smart ?? []
        guard rules.count < 50, !rules.contains(where: {
            $0.condition.localizedCaseInsensitiveCompare(rule.condition) == .orderedSame
        }) else { return false }
        rules.append(rule)
        smart = rules
        return true
    }

    mutating func removeSmart(_ id: UUID) { smart?.removeAll { $0.id == id } }

    mutating func setInbox(_ id: UUID, _ value: Bool) -> Bool {
        guard let i = documents.firstIndex(where: { $0.id == id && $0.deleted == nil }) else { return false }
        documents[i].inbox = value ? true : nil
        return true
    }
    var active: [NoteDocument] { documents.filter { $0.deleted == nil } }

    /// One identity per local calendar date, independent of the note's title and folder.
    mutating func dailyNote(at date: Date, calendar: Calendar = .current, template: Bool) -> (id: UUID, changed: Bool) {
        var dayCalendar = Calendar(identifier: .gregorian)
        dayCalendar.timeZone = calendar.timeZone
        let day = dayCalendar.dateComponents([.year, .month, .day], from: date)
        let key = String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
        if let existing = documents.first(where: { $0.dailyKey == key }) {
            if existing.deleted != nil {
                restore(existing.id)
                return (existing.id, true)
            }
            return (existing.id, false)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.calendar = dayCalendar
        formatter.timeZone = dayCalendar.timeZone
        formatter.dateFormat = "d MMMM yyyy"
        let heading = "Заметка дня · " + formatter.string(from: date)
        let body = template ? "\n\nГлавное на сегодня\n☐ \n\nЧто запомнить\n• " : "\n"
        let note = NoteDocument(text: heading + body, modified: date, dailyKey: key)
        documents.insert(note, at: 0)
        return (note.id, true)
    }

    mutating func replaceTexts(_ texts: [String]) {
        var available = active
        let replaced = texts.map { text -> NoteDocument in
            if let index = available.firstIndex(where: { $0.text == text }) { return available.remove(at: index) }
            return NoteDocument(text: text)
        }
        documents = replaced + documents.filter { $0.deleted != nil }
    }
    mutating func trash(_ id: UUID) {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[index].deleted = Date()
    }
    mutating func restore(_ id: UUID, at index: Int? = nil) {
        guard let original = documents.firstIndex(where: { $0.id == id }) else { return }
        var document = documents.remove(at: original)
        document.deleted = nil
        documents.insert(document, at: min(max(0, index ?? 0), documents.count))
    }
    mutating func removeFolder(_ name: String) {
        folders.removeAll { $0 == name }
        for index in documents.indices where documents[index].folder == name { documents[index].folder = nil }
    }
    func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PrivateSecretsFile.replace(JSONEncoder().encode(self), at: url)
    }
    static func read(from url: URL) throws -> NoteLibrary {
        try JSONDecoder().decode(NoteLibrary.self, from: Data(contentsOf: url))
    }
}


enum DailyNoteCommand {
    static func parse(_ raw: String) -> Bool? {
        let words = raw.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .split(separator: " ").map(String.init)
        let text = (words.first == "нора" ? words.dropFirst() : words[...]).joined(separator: " ")
        let suffix = " по шаблону"
        let template = text.hasSuffix(suffix)
        let phrase = template ? String(text.dropLast(suffix.count)) : text
        switch phrase {
        case "заметка дня", "заметка на сегодня", "открой заметку дня", "создай заметку дня",
             "открой заметку на сегодня", "создай заметку на сегодня":
            return template
        default: return nil
        }
    }
}
