import Foundation
#if !TEXT_TEMPLATES_TEST
import AppKit
#endif

/// Пользовательский текстовый шаблон с подстановками даты, времени и буфера обмена.
struct TextTemplate: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var body: String
    var details: String

    init(id: UUID = UUID(), name: String, body: String, details: String = "") {
        self.id = id
        self.name = name
        self.body = body
        self.details = details
    }
}

/// Однопроходный рендерер текстовых шаблонов без выполнения кода и без рекурсивной подстановки.
enum TextTemplateRenderer {
    static let knownPlaceholders: [String] = [
        "{дата}",
        "{дата:длинная}",
        "{время}",
        "{буфер}",
    ]

    /// Подставляет известные плейсхолдеры за один проход слева направо.
    /// Содержимое `clipboard` вставляется буквально и повторно не парсится.
    /// Неизвестные плейсхолдеры сохраняются без изменений.
    static func render(
        _ body: String,
        clipboard: String? = nil,
        date: Date = Date(),
        timeZone: TimeZone = .current
    ) -> String {
        var result = ""
        result.reserveCapacity(body.count)

        var lazyShortDate: String?
        var lazyLongDate: String?
        var lazyTime: String?

        func shortDate() -> String {
            if let cached = lazyShortDate { return cached }
            let value = formatDate(date, format: "dd.MM.yyyy", localeID: "en_US_POSIX", timeZone: timeZone)
            lazyShortDate = value
            return value
        }

        func longDate() -> String {
            if let cached = lazyLongDate { return cached }
            let value = formatDate(date, format: "d MMMM yyyy", localeID: "ru_RU", timeZone: timeZone)
            lazyLongDate = value
            return value
        }

        func timeString() -> String {
            if let cached = lazyTime { return cached }
            let value = formatDate(date, format: "HH:mm", localeID: "en_US_POSIX", timeZone: timeZone)
            lazyTime = value
            return value
        }

        scanPlaceholders(in: body) { segment in
            switch segment {
            case .literal(let slice):
                result.append(contentsOf: slice)
            case .placeholder(let token):
                switch token {
                case "{дата}":
                    result.append(shortDate())
                case "{дата:длинная}":
                    result.append(longDate())
                case "{время}":
                    result.append(timeString())
                case "{буфер}":
                    result.append(clipboard ?? "")
                default:
                    result.append(contentsOf: token)
                }
            }
        }

        return result
    }

    /// Возвращает список неизвестных плейсхолдеров в порядке первого появления.
    static func unknownPlaceholders(in body: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        let known = Set(knownPlaceholders)

        scanPlaceholders(in: body) { segment in
            guard case .placeholder(let token) = segment else { return }
            let value = String(token)
            guard !known.contains(value), seen.insert(value).inserted else { return }
            result.append(value)
        }

        return result
    }

    private enum Segment {
        case literal(Substring)
        case placeholder(Substring)
    }

    private static func scanPlaceholders(in text: String, visit: (Segment) -> Void) {
        var cursor = text.startIndex
        while cursor < text.endIndex {
            guard let openIndex = text[cursor...].firstIndex(of: "{") else {
                visit(.literal(text[cursor...]))
                break
            }

            if openIndex > cursor {
                visit(.literal(text[cursor..<openIndex]))
            }

            let afterOpen = text.index(after: openIndex)
            guard afterOpen < text.endIndex,
                  let closeIndex = text[afterOpen...].firstIndex(of: "}") else {
                visit(.literal(text[openIndex...]))
                break
            }

            let inner = text[afterOpen..<closeIndex]
            if let nestedOpen = inner.firstIndex(of: "{") {
                visit(.literal(text[openIndex..<nestedOpen]))
                cursor = nestedOpen
                continue
            }

            if inner.contains("\n") || inner.contains("\r") {
                visit(.literal(text[openIndex..<afterOpen]))
                cursor = afterOpen
                continue
            }

            let tokenEnd = text.index(after: closeIndex)
            visit(.placeholder(text[openIndex..<tokenEnd]))
            cursor = tokenEnd
        }
    }

    private static func formatDate(
        _ date: Date,
        format: String,
        localeID: String,
        timeZone: TimeZone
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: localeID)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

/// Локальное хранилище текстовых шаблонов (0600, Application Support/Nora/text-templates.json).
final class TextTemplateStore {
    static var defaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Nora", isDirectory: true)
            .appendingPathComponent("text-templates.json", isDirectory: false)
    }

    let fileURL: URL
    private(set) var templates: [TextTemplate] = []

    init(fileURL: URL = TextTemplateStore.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    func load() {
        do {
            let data = try Data(contentsOf: fileURL)
            templates = try JSONDecoder().decode([TextTemplate].self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            templates = []
        } catch {
            templates = []
        }
    }

    @discardableResult
    func add(_ template: TextTemplate) throws -> TextTemplate {
        templates.append(template)
        try save()
        return template
    }

    @discardableResult
    func update(_ template: TextTemplate) throws -> Bool {
        guard let index = templates.firstIndex(where: { $0.id == template.id }) else {
            return false
        }
        templates[index] = template
        try save()
        return true
    }

    @discardableResult
    func remove(id: UUID) throws -> Bool {
        guard let index = templates.firstIndex(where: { $0.id == id }) else {
            return false
        }
        templates.remove(at: index)
        try save()
        return true
    }

    func search(_ query: String) -> [TextTemplate] {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return templates }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return templates.filter { template in
            template.name.range(of: normalized, options: options) != nil
                || template.details.range(of: normalized, options: options) != nil
        }
    }

    func find(named name: String) -> TextTemplate? {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        if let exact = templates.first(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == normalized
        }) {
            return exact
        }
        return templates.first {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .compare(normalized, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(templates)
        try PrivateSecretsFile.replace(data, at: fileURL)
    }
}

#if !TEXT_TEMPLATES_TEST
extension TextTemplateStore {
    @MainActor static let shared = TextTemplateStore()

    /// Рендерит шаблон с текущим текстом из буфера обмена, копирует результат в NSPasteboard
    /// и возвращает статусное сообщение.
    @MainActor
    @discardableResult
    func insert(_ template: TextTemplate) -> String {
        guard !AppLock.shared.isLocked else {
            return "Нора заблокирована"
        }
        let clipboard = NSPasteboard.general.string(forType: .string)
        let rendered = TextTemplateRenderer.render(template.body, clipboard: clipboard)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rendered, forType: .string)
        return "Шаблон «\(template.name)» скопирован в буфер обмена"
    }
}
#endif
