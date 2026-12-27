import Foundation

/// Названия отдельных жестов easy_sign. Это каталог меток, без модели и описаний движений.
enum GestureLibrary {
    static let source = "ai-forever/easy_sign · CC BY-SA 4.0"
    static let sourceURL = "https://github.com/ai-forever/easy_sign"

    static func parse(_ content: String) -> [String] {
        content.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, Int(parts[0]) != nil else { return nil }
            let label = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty ? nil : label
        }
    }

    static let labels: [String] = {
        guard let url = Bundle.main.url(forResource: "RSL_class_list", withExtension: "txt", subdirectory: "Gestures"),
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(contents)
    }()

    static func search(_ query: String, labels: [String] = labels, limit: Int = 24) -> [String] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, limit > 0 else { return [] }
        return Array(labels.lazy.filter { $0.localizedCaseInsensitiveContains(clean) }.prefix(limit))
    }
}
